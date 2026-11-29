package halley.persistencia;

import halley.custodia.LectorCanonico;
import halley.custodia.Sha256;
import halley.modelo.EventoEntrada;
import halley.modelo.Lote;
import halley.modelo.ProblemaEntrada;
import halley.modelo.ResultadoLote;

import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.Types;
import java.time.OffsetDateTime;
import java.time.ZoneOffset;

/**
 * Almacén de evidencia en PostgreSQL con cadena de hashes.
 *
 * <p>Por cada registro nuevo hace, dentro de UNA transacción:
 * <ol>
 *   <li>INSERT en su tabla (evidencia o problemas).</li>
 *   <li>Lee la fila recién guardada y arma su contenido canónico.</li>
 *   <li>Calcula hash = SHA-256(hash_anterior + contenido).</li>
 *   <li>INSERT del eslabón en la tabla cadena.</li>
 * </ol>
 *
 * <p><b>Concurrencia:</b> si dos lotes llegaran a la vez, los dos podrían
 * leer el mismo "último hash" y la cadena se bifurcaría. Para evitarlo, cada
 * transacción toma primero un candado asesor de PostgreSQL
 * ({@code pg_advisory_xact_lock}). Solo una transacción a la vez puede
 * tenerlo; las demás esperan. Se suelta solo al terminar la transacción
 * (COMMIT o ROLLBACK). No se usa SELECT ... FOR UPDATE porque exige permiso
 * de UPDATE, que el rol de la aplicación no tiene a propósito.
 */
public final class AlmacenPostgres implements Almacen {

    /**
     * Número del candado asesor de la cadena. Es un número cualquiera, pero
     * debe ser el mismo en todo el sistema.
     */
    static final long CANDADO_CADENA = 7_2041_0614L;

    /** Código SQLSTATE de la clase 23: violación de restricción (CHECK, FK, NOT NULL...). */
    private static final String CLASE_RESTRICCION = "23";

    private final BaseDatos bd;

    public AlmacenPostgres(BaseDatos bd) {
        this.bd = bd;
    }

    @Override
    public ResultadoLote guardar(Lote lote) throws AlmacenException {
        try (Connection conn = bd.conectar()) {
            conn.setAutoCommit(false);   // empieza la transacción
            try {
                ResultadoLote r = guardarEnTransaccion(conn, lote);
                conn.commit();
                return r;
            } catch (SQLException e) {
                conn.rollback();         // nada del lote queda guardado
                throw e;
            }
        } catch (SQLException e) {
            String estado = e.getSQLState();
            boolean datoInvalido = estado != null
                    && (estado.startsWith(CLASE_RESTRICCION) || estado.startsWith("22"));  // 22: dato mal formado
            throw new AlmacenException(
                    datoInvalido ? "Dato rechazado por la base: " + e.getMessage()
                                 : "Base de datos no disponible: " + e.getMessage(),
                    datoInvalido, e);
        }
    }

    private ResultadoLote guardarEnTransaccion(Connection conn, Lote lote) throws SQLException {
        tomarCandado(conn);

        int eventosNuevos = 0;
        int problemasNuevos = 0;
        int yaExistian = 0;
        long ultimoSeq = 0;

        // Primero los eventos: los problemas los citan con llave foránea,
        // así que deben existir antes.
        for (EventoEntrada e : lote.eventos()) {
            if (insertarEvento(conn, e)) {
                ultimoSeq = encadenar(conn, "evidencia", e.id());
                eventosNuevos++;
            } else {
                yaExistian++;
            }
        }
        for (ProblemaEntrada p : lote.problemas()) {
            if (insertarProblema(conn, p)) {
                ultimoSeq = encadenar(conn, "problemas", p.id());
                problemasNuevos++;
            } else {
                yaExistian++;
            }
        }
        if (ultimoSeq == 0) {
            ultimoSeq = ultimoEslabon(conn).seq();   // nada nuevo: se informa el último existente
        }
        return new ResultadoLote(eventosNuevos, problemasNuevos, yaExistian, ultimoSeq);
    }

    private static void tomarCandado(Connection conn) throws SQLException {
        try (PreparedStatement ps = conn.prepareStatement("SELECT pg_advisory_xact_lock(?)")) {
            ps.setLong(1, CANDADO_CADENA);
            ps.execute();
        }
    }

    // ------------------------------------------------------------------
    // Inserciones
    // ------------------------------------------------------------------

    /**
     * Inserta un evento. Devuelve false si ya existía uno con ese id.
     *
     * <p>ON CONFLICT (id) DO NOTHING hace la inserción IDEMPOTENTE: si Julia
     * reintenta una lectura que sí había llegado, no se duplica. RETURNING
     * devuelve una fila solo si de verdad se insertó.
     */
    private static boolean insertarEvento(Connection conn, EventoEntrada e) throws SQLException {
        String sql = """
                INSERT INTO evidencia (id, fuente_id, origen, linea, tipo, persona_texto, persona_id,
                                       tarjeta_codigo, modulo_id, puerta_id, ts_utc, ts_precision,
                                       ts_margen_min, ts_original, estado, datos, crudo)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?::jsonb, ?)
                ON CONFLICT (id) DO NOTHING
                RETURNING id
                """;
        try (PreparedStatement ps = conn.prepareStatement(sql)) {
            int c = 1;
            ps.setString(c++, e.id());
            ps.setString(c++, e.fuente());
            ps.setString(c++, e.origen());
            setEntero(ps, c++, e.linea());
            ps.setString(c++, e.tipo());
            ps.setString(c++, e.personaTexto());
            ps.setString(c++, e.personaId());
            ps.setString(c++, e.tarjeta());
            ps.setString(c++, e.modulo());
            ps.setString(c++, e.puerta());
            // El driver JDBC no acepta Instant directamente; OffsetDateTime en UTC sí.
            ps.setObject(c++, e.tsUtc() == null ? null : OffsetDateTime.ofInstant(e.tsUtc(), ZoneOffset.UTC),
                    Types.TIMESTAMP_WITH_TIMEZONE);
            ps.setString(c++, e.tsPrecision());
            ps.setInt(c++, e.tsMargenMin());
            ps.setString(c++, e.tsOriginal());
            ps.setString(c++, e.estado());
            ps.setString(c++, e.datos().toString());   // texto JSON; el ::jsonb del SQL lo convierte
            ps.setString(c, e.crudo());
            try (ResultSet rs = ps.executeQuery()) {
                return rs.next();
            }
        }
    }

    /** Inserta un problema y sus vínculos con la evidencia. False si ya existía. */
    private static boolean insertarProblema(Connection conn, ProblemaEntrada p) throws SQLException {
        String sql = """
                INSERT INTO problemas (id, fuente_id, linea, tipo, descripcion, crudo, severidad)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT (id) DO NOTHING
                RETURNING id
                """;
        try (PreparedStatement ps = conn.prepareStatement(sql)) {
            ps.setString(1, p.id());
            ps.setString(2, p.fuente());
            setEntero(ps, 3, p.linea());
            ps.setString(4, p.tipo());
            ps.setString(5, p.descripcion());
            ps.setString(6, p.crudo());
            ps.setString(7, p.severidad());
            try (ResultSet rs = ps.executeQuery()) {
                if (!rs.next()) {
                    return false;
                }
            }
        }
        // Los vínculos van ANTES de encadenar, porque forman parte del
        // contenido canónico del problema (llave "_evidencia").
        try (PreparedStatement ps = conn.prepareStatement(
                "INSERT INTO problema_evidencia (problema_id, evidencia_id) VALUES (?, ?) ON CONFLICT DO NOTHING")) {
            for (String evId : p.evidencia()) {
                ps.setString(1, p.id());
                ps.setString(2, evId);
                ps.addBatch();   // se acumulan y se envían juntos
            }
            ps.executeBatch();
        }
        return true;
    }

    private static void setEntero(PreparedStatement ps, int pos, Integer valor) throws SQLException {
        if (valor == null) ps.setNull(pos, Types.INTEGER); else ps.setInt(pos, valor);
    }

    // ------------------------------------------------------------------
    // Cadena de hashes
    // ------------------------------------------------------------------

    /** Último eslabón de la cadena (o el génesis si está vacía). */
    private record Eslabon(long seq, String hash) { }

    private static Eslabon ultimoEslabon(Connection conn) throws SQLException {
        try (PreparedStatement ps = conn.prepareStatement(
                "SELECT seq, hash FROM cadena ORDER BY seq DESC LIMIT 1");
             ResultSet rs = ps.executeQuery()) {
            return rs.next() ? new Eslabon(rs.getLong(1), rs.getString(2)) : new Eslabon(0, Sha256.GENESIS);
        }
    }

    /**
     * Agrega el eslabón del registro recién insertado y devuelve su seq.
     * Debe llamarse con el candado tomado y dentro de la misma transacción
     * que el INSERT del registro.
     */
    private static long encadenar(Connection conn, String tabla, String id) throws SQLException {
        String anterior = ultimoEslabon(conn).hash();
        String contenido = LectorCanonico.leer(conn, tabla, id)
                .orElseThrow(() -> new SQLException("No se encontró el registro recién insertado: " + id));
        String hash = Sha256.eslabon(anterior, contenido);

        try (PreparedStatement ps = conn.prepareStatement(
                "INSERT INTO cadena (tabla, registro_id, hash_anterior, hash) VALUES (?, ?, ?, ?) RETURNING seq")) {
            ps.setString(1, tabla);
            ps.setString(2, id);
            ps.setString(3, anterior);
            ps.setString(4, hash);
            try (ResultSet rs = ps.executeQuery()) {
                rs.next();
                return rs.getLong(1);
            }
        }
    }
}