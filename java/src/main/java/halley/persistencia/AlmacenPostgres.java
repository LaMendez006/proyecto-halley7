package halley.persistencia;

import com.fasterxml.jackson.core.JsonProcessingException;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.node.ArrayNode;
import com.fasterxml.jackson.databind.node.ObjectNode;
import halley.custodia.Canonico;
import halley.custodia.LectorCanonico;
import halley.custodia.ResultadoVerificacion;
import halley.custodia.Sha256;
import halley.custodia.VerificadorCadena;
import halley.modelo.ConsultaGuardada;
import halley.modelo.Correccion;
import halley.modelo.EventoEntrada;
import halley.modelo.Lote;
import halley.modelo.ProblemaEntrada;
import halley.modelo.RegistroConsulta;
import halley.modelo.ResultadoCorreccion;
import halley.modelo.ResultadoLote;
import halley.modelo.Snapshot;

import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.sql.Types;
import java.time.OffsetDateTime;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;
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

    /** Para convertir los eventos del snapshot a JSON. Seguro entre hilos. */
    private static final ObjectMapper JSON = new ObjectMapper();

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


    /**
     * Convierte un error de la base en AlmacenException, distinguiendo un
     * dato rechazado (clases SQLSTATE 22 y 23: dato mal formado o
     * restricción violada) de una base no disponible (cualquier otro).
     */
    private static AlmacenException convertir(SQLException e) {
        String estado = e.getSQLState();
        boolean datoInvalido = estado != null
                && (estado.startsWith(CLASE_RESTRICCION) || estado.startsWith("22"));
        return new AlmacenException(
                datoInvalido ? "Dato rechazado por la base: " + e.getMessage()
                             : "Base de datos no disponible: " + e.getMessage(),
                datoInvalido, e);
    }

    // ------------------------------------------------------------------
    // Consultas y respuestas
    // ------------------------------------------------------------------

    /**
     * Guarda la consulta y la respuesta en UNA transacción, con el mismo
     * candado de la cadena que usa guardar(): así sus eslabones quedan en
     * orden aunque al mismo tiempo esté llegando evidencia.
     */
    @Override
    public long guardarConsulta(RegistroConsulta c) throws AlmacenException {
        try (Connection conn = bd.conectar()) {
            conn.setAutoCommit(false);
            try {
                tomarCandado(conn);

                try (PreparedStatement ps = conn.prepareStatement("""
                        INSERT INTO consultas (id, investigador_id, pregunta, snapshot_version, vista)
                        VALUES (?, ?, ?::jsonb, ?, ?)
                        """)) {
                    ps.setString(1, c.consultaId());
                    ps.setString(2, c.investigador());
                    ps.setString(3, c.preguntaJson());
                    ps.setLong(4, c.snapshotVersion());
                    ps.setString(5, c.vista());
                    ps.executeUpdate();
                }
                encadenar(conn, "consultas", c.consultaId());

                try (PreparedStatement ps = conn.prepareStatement("""
                        INSERT INTO respuestas (id, consulta_id, resultado, razon, contenido)
                        VALUES (?, ?, ?, ?, ?::jsonb)
                        """)) {
                    ps.setString(1, c.respuestaId());
                    ps.setString(2, c.consultaId());
                    ps.setString(3, c.resultado());
                    ps.setString(4, c.razon());
                    ps.setString(5, c.contenidoJson());
                    ps.executeUpdate();
                }
                // Los vínculos van ANTES de encadenar la respuesta, porque
                // forman parte de su contenido canónico (llave "_evidencia").
                // LinkedHashSet quita ids repetidos sin cambiar el orden.
                try (PreparedStatement ps = conn.prepareStatement(
                        "INSERT INTO respuesta_evidencia (respuesta_id, evidencia_id) VALUES (?, ?)")) {
                    for (String evId : new LinkedHashSet<>(c.evidencia())) {
                        ps.setString(1, c.respuestaId());
                        ps.setString(2, evId);
                        ps.addBatch();
                    }
                    ps.executeBatch();
                }
                long seq = encadenar(conn, "respuestas", c.respuestaId());

                conn.commit();
                return seq;
            } catch (SQLException e) {
                conn.rollback();   // ni la consulta ni la respuesta quedan a medias
                throw e;
            }
        } catch (SQLException e) {
            throw convertir(e);
        }
    }

    // ------------------------------------------------------------------
    // Verificación
    // ------------------------------------------------------------------

    /** Recorre la cadena con VerificadorCadena (ver esa clase). */
    @Override
    public ResultadoVerificacion verificar() throws AlmacenException {
        try (Connection conn = bd.conectar()) {
            return VerificadorCadena.verificar(conn);
        } catch (SQLException e) {
            throw new AlmacenException("Base de datos no disponible: " + e.getMessage(), false, e);
        }
    }

    // ------------------------------------------------------------------
    // Snapshots
    // ------------------------------------------------------------------

    @Override
    public Snapshot snapshot(String vista) throws AlmacenException {
        Snapshot.validarVista(vista);
        try (Connection conn = bd.conectar()) {
            // La versión y la evidencia se leen en UNA transacción REPEATABLE
            // READ: PostgreSQL muestra una foto fija de la base, así que la
            // evidencia leída corresponde exactamente a esa versión.
            conn.setAutoCommit(false);
            conn.setTransactionIsolation(Connection.TRANSACTION_REPEATABLE_READ);
            conn.setReadOnly(true);
            try {
                long version;
                // La versión es el último eslabón de EVIDENCIA (evidencia, problemas o
                // correcciones). Los eslabones de consultas y respuestas no cambian lo
                // que ve Prolog: así dos investigadores que preguntan a la vez
                // reciben la misma versión y la misma respuesta (C4).
                try (PreparedStatement ps = conn.prepareStatement(
                        "SELECT coalesce(max(seq), 0) FROM cadena WHERE tabla IN ('evidencia', 'problemas', 'correcciones')");
                     ResultSet rs = ps.executeQuery()) {
                    rs.next();
                    version = rs.getLong(1);
                }
                return cargarSnapshot(conn, version, vista);
            } finally {
                conn.rollback();   // solo se leyó
            }
        } catch (SQLException e) {
            throw new AlmacenException("Base de datos no disponible: " + e.getMessage(), false, e);
        }
    }

    @Override
    public Snapshot snapshot(long version, String vista) throws AlmacenException {
        Snapshot.validarVista(vista);
        if (version < 0) {
            throw new IllegalArgumentException("snapshot_version no puede ser negativo: " + version);
        }
        try (Connection conn = bd.conectar()) {
            return cargarSnapshot(conn, version, vista);
        } catch (SQLException e) {
            throw new AlmacenException("Base de datos no disponible: " + e.getMessage(), false, e);
        }
    }

    /**
     * Lee la evidencia del snapshot con la función evidencia_snapshot de la
     * base (que ya la devuelve ordenada por seq) y la convierte al formato
     * del contrato con Prolog (docs/contrato_prolog.md, sección 2).
     *
     * <p>¿Por qué {@code seq <= version} basta para que un snapshot pasado no
     * cambie nunca? Porque todas las inserciones toman el candado de la
     * cadena ANTES de obtener su seq y lo sueltan al confirmar: los seq se
     * confirman en orden, y ningún eslabón con un seq menor puede aparecer
     * después.
     */
    private static Snapshot cargarSnapshot(Connection conn, long version, String vista) throws SQLException {
        ArrayNode eventos = JSON.createArrayNode();
        try (PreparedStatement ps = conn.prepareStatement("SELECT * FROM evidencia_snapshot(?, ?)")) {
            ps.setLong(1, version);
            ps.setString(2, vista);
            try (ResultSet rs = ps.executeQuery()) {
                while (rs.next()) {
                    eventos.add(eventoJson(rs));
                }
            }
        }
        try {
            return new Snapshot(version, vista, eventos.size(), JSON.writeValueAsString(eventos));
        } catch (JsonProcessingException e) {
            throw new IllegalStateException("No se pudo escribir el snapshot como JSON", e);
        }
    }

    /**
     * Un evento con los nombres que usa el contrato con Prolog. Los campos
     * se agregan siempre en el mismo orden, para que el JSON sea idéntico
     * cada vez que se arma el mismo snapshot.
     */
    private static ObjectNode eventoJson(ResultSet rs) throws SQLException {
        ObjectNode e = JSON.createObjectNode();
        e.put("id", rs.getString("id"));
        e.put("fuente", rs.getString("fuente_id"));
        e.put("origen", rs.getString("origen"));
        int linea = rs.getInt("linea");
        if (rs.wasNull()) e.putNull("linea"); else e.put("linea", linea);
        e.put("tipo", rs.getString("tipo"));
        e.put("persona_id", rs.getString("persona_id"));
        e.put("persona_texto", rs.getString("persona_texto"));
        e.put("tarjeta", rs.getString("tarjeta_codigo"));
        e.put("modulo", rs.getString("modulo_id"));
        e.put("puerta", rs.getString("puerta_id"));
        OffsetDateTime ts = rs.getObject("ts_utc", OffsetDateTime.class);
        // Instant.toString() da ISO 8601 en UTC con Z: 2041-06-14T01:20:33Z
        e.put("ts_utc", ts == null ? null : ts.toInstant().toString());
        e.put("ts_precision", rs.getString("ts_precision"));
        e.put("ts_margen_min", rs.getInt("ts_margen_min"));
        e.put("ts_original", rs.getString("ts_original"));
        e.put("estado", rs.getString("estado"));
        e.set("datos", Canonico.leerJson(rs.getString("datos")));
        e.put("crudo", rs.getString("crudo"));
        e.put("corregido", rs.getBoolean("corregido"));
        return e;
    }

    // ------------------------------------------------------------------
    // Guardar
    // ------------------------------------------------------------------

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
    // ------------------------------------------------------------------
    // Correcciones
    // ------------------------------------------------------------------

    /**
     * Para los campos que apuntan a una tabla de referencia, en qué tabla
     * debe existir el valor nuevo. La columna valor_nuevo es texto (sirve
     * para cualquier campo), así que la base no puede poner una llave
     * foránea: la comprobación se hace aquí.
     */
    private static final Map<String, String> REFERENCIA = Map.of(
            "persona_id", "SELECT 1 FROM personas WHERE id = ?",
            "tarjeta_codigo", "SELECT 1 FROM tarjetas WHERE codigo = ?",
            "modulo_id", "SELECT 1 FROM modulos WHERE id = ?");

    /**
     * Guarda la corrección en UNA transacción y con el candado de la cadena:
     * <ol>
     *   <li>Comprueba que el valor nuevo exista en su tabla de referencia.</li>
     *   <li>Calcula la versión: la última de ese registro + 1. Con el candado
     *       tomado, dos correcciones simultáneas no pueden sacar el mismo número.</li>
     *   <li>Inserta en correcciones y agrega su eslabón.</li>
     * </ol>
     * Si el registro de evidencia no existe, la llave foránea lo rechaza.
     */
    @Override
    public ResultadoCorreccion corregir(Correccion c) throws AlmacenException {
        try (Connection conn = bd.conectar()) {
            conn.setAutoCommit(false);
            try {
                tomarCandado(conn);

                String consulta = REFERENCIA.get(c.campo());
                if (consulta != null) {
                    try (PreparedStatement ps = conn.prepareStatement(consulta)) {
                        ps.setString(1, c.valorNuevo());
                        try (ResultSet rs = ps.executeQuery()) {
                            if (!rs.next()) {
                                conn.rollback();
                                throw new AlmacenException("Dato rechazado: '" + c.valorNuevo()
                                        + "' no existe como " + c.campo(), true, null);
                            }
                        }
                    }
                }

                int version;
                try (PreparedStatement ps = conn.prepareStatement(
                        "SELECT coalesce(max(version), 0) + 1 FROM correcciones WHERE evidencia_id = ?")) {
                    ps.setString(1, c.evidenciaId());
                    try (ResultSet rs = ps.executeQuery()) {
                        rs.next();
                        version = rs.getInt(1);
                    }
                }

                String id = "corr-" + UUID.randomUUID().toString().substring(0, 12);
                try (PreparedStatement ps = conn.prepareStatement("""
                        INSERT INTO correcciones (id, evidencia_id, version, campo, valor_nuevo, motivo, autor)
                        VALUES (?, ?, ?, ?, ?, ?, ?)
                        """)) {
                    ps.setString(1, id);
                    ps.setString(2, c.evidenciaId());
                    ps.setInt(3, version);
                    ps.setString(4, c.campo());
                    ps.setString(5, c.valorNuevo());
                    ps.setString(6, c.motivo());
                    ps.setString(7, c.autor());
                    ps.executeUpdate();
                }
                long seq = encadenar(conn, "correcciones", id);

                conn.commit();
                return new ResultadoCorreccion(id, c.evidenciaId(), version, seq);
            } catch (SQLException e) {
                conn.rollback();
                throw e;
            }
        } catch (SQLException e) {
            throw convertir(e);
        }
    }


    // ------------------------------------------------------------------
    // Problemas de las fuentes
    // ------------------------------------------------------------------

    /**
     * Lista los problemas con su evidencia. LEFT JOIN porque un problema
     * puede no citar ningún registro (por ejemplo, "la fuente usa ';' como
     * separador" habla del archivo entero, no de una línea).
     */
    @Override
    public String problemasJson() throws AlmacenException {
        String sql = """
                SELECT p.id, p.fuente_id, p.linea, p.tipo, p.descripcion, p.crudo, p.severidad,
                       array_remove(array_agg(pe.evidencia_id ORDER BY pe.evidencia_id), NULL) AS evidencia
                FROM problemas p
                LEFT JOIN problema_evidencia pe ON pe.problema_id = p.id
                GROUP BY p.seq, p.id, p.fuente_id, p.linea, p.tipo, p.descripcion, p.crudo, p.severidad
                ORDER BY p.seq
                """;
        try (Connection conn = bd.conectar();
             PreparedStatement ps = conn.prepareStatement(sql);
             ResultSet rs = ps.executeQuery()) {
            ArrayNode lista = JSON.createArrayNode();
            while (rs.next()) {
                ObjectNode p = lista.addObject();
                p.put("id", rs.getString("id"));
                p.put("fuente", rs.getString("fuente_id"));
                int linea = rs.getInt("linea");
                if (rs.wasNull()) p.putNull("linea"); else p.put("linea", linea);
                p.put("tipo", rs.getString("tipo"));
                p.put("descripcion", rs.getString("descripcion"));
                p.put("crudo", rs.getString("crudo"));
                p.put("severidad", rs.getString("severidad"));
                ArrayNode ev = p.putArray("evidencia");
                for (String id : (String[]) rs.getArray("evidencia").getArray()) {
                    ev.add(id);
                }
            }
            return JSON.writeValueAsString(lista);
        } catch (SQLException e) {
            throw new AlmacenException("Base de datos no disponible: " + e.getMessage(), false, e);
        } catch (JsonProcessingException e) {
            throw new IllegalStateException("No se pudo escribir la lista de problemas", e);
        }
    }


    // ------------------------------------------------------------------
    // Consultas guardadas (lectura)
    // ------------------------------------------------------------------

    private static final String SQL_CONSULTAS = """
            SELECT c.id, c.investigador_id, c.pregunta::text AS pregunta, c.snapshot_version, c.vista,
                   to_char(c.creado_en AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"') AS creado_en,
                   r.contenido::text AS respuesta
            FROM consultas c
            JOIN respuestas r ON r.consulta_id = c.id
            """;

    @Override
    public List<ConsultaGuardada> consultas() throws AlmacenException {
        try (Connection conn = bd.conectar();
             PreparedStatement ps = conn.prepareStatement(SQL_CONSULTAS + " ORDER BY c.seq");
             ResultSet rs = ps.executeQuery()) {
            List<ConsultaGuardada> lista = new ArrayList<>();
            while (rs.next()) {
                lista.add(aConsulta(rs));
            }
            return lista;
        } catch (SQLException e) {
            throw new AlmacenException("Base de datos no disponible: " + e.getMessage(), false, e);
        }
    }

    @Override
    public Optional<ConsultaGuardada> consulta(String id) throws AlmacenException {
        try (Connection conn = bd.conectar();
             PreparedStatement ps = conn.prepareStatement(SQL_CONSULTAS + " WHERE c.id = ?")) {
            ps.setString(1, id);
            try (ResultSet rs = ps.executeQuery()) {
                return rs.next() ? Optional.of(aConsulta(rs)) : Optional.empty();
            }
        } catch (SQLException e) {
            throw new AlmacenException("Base de datos no disponible: " + e.getMessage(), false, e);
        }
    }

    private static ConsultaGuardada aConsulta(ResultSet rs) throws SQLException {
        return new ConsultaGuardada(rs.getString("id"), rs.getString("investigador_id"), rs.getString("pregunta"),
                rs.getLong("snapshot_version"), rs.getString("vista"), rs.getString("creado_en"),
                rs.getString("respuesta"));
    }

}
