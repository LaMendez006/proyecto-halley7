package halley.custodia;

import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.SQLException;
import java.util.List;
import java.util.Optional;

/**
 * Comprueba que nadie alteró la evidencia guardada.
 *
 * <p>Hace dos revisiones:
 * <ol>
 *   <li><b>Recorrer la cadena</b> en orden de seq. Para cada eslabón:
 *     <ul>
 *       <li>su hash_anterior debe ser el hash del eslabón previo (o el génesis
 *           si es el primero). Si alguien borró o reordenó eslabones, falla aquí;</li>
 *       <li>se relee el registro original, se arma su contenido canónico y se
 *           recalcula el hash. Si alguien cambió una fila, falla aquí;</li>
 *       <li>si el registro ya no existe, también es una alteración.</li>
 *     </ul>
 *   </li>
 *   <li><b>Registros sin eslabón</b>: toda fila de una tabla solo-anexo debe
 *       tener su eslabón. Una fila metida directo por SQL, sin pasar por
 *       Java, no lo tiene y se detecta aquí.</li>
 * </ol>
 * Devuelve el PRIMER problema encontrado, con su seq exacto.
 *
 * <p><b>Consistencia:</b> todo se lee dentro de una transacción REPEATABLE
 * READ de solo lectura: PostgreSQL le muestra al verificador una foto fija
 * de la base, aunque mientras tanto sigan llegando lecturas de Julia.
 *
 * <p><b>Límite conocido:</b> si alguien borra (como superusuario y con los
 * triggers desactivados) los ÚLTIMOS eslabones junto con sus registros, la
 * cadena que queda sigue siendo coherente. Por eso conviene anotar
 * {@code ultimoHash} fuera del sistema (en el informe del caso): con eso,
 * un recorte también se descubre.
 */
public final class VerificadorCadena {

    /** Tablas cuyos registros deben tener eslabón (las mismas de LectorCanonico). */
    private static final List<String> TABLAS =
            List.of("evidencia", "problemas", "correcciones", "consultas", "respuestas");

    private VerificadorCadena() {
        // Clase utilitaria: no se instancia.
    }

    /**
     * Verifica la cadena usando la conexión dada. Deja la conexión como la
     * encontró (cierra su propia transacción de lectura).
     */
    public static ResultadoVerificacion verificar(Connection conn) throws SQLException {
        boolean autoCommitPrevio = conn.getAutoCommit();
        int aislamientoPrevio = conn.getTransactionIsolation();
        conn.setAutoCommit(false);
        conn.setTransactionIsolation(Connection.TRANSACTION_REPEATABLE_READ);
        conn.setReadOnly(true);
        try {
            return revisar(conn);
        } finally {
            conn.rollback();   // solo se leyó: no hay nada que confirmar
            conn.setReadOnly(false);
            conn.setTransactionIsolation(aislamientoPrevio);
            conn.setAutoCommit(autoCommitPrevio);
        }
    }

    private static ResultadoVerificacion revisar(Connection conn) throws SQLException {
        String anterior = Sha256.GENESIS;
        long revisados = 0;

        // ---- 1. Recorrer la cadena ------------------------------------------
        try (PreparedStatement ps = conn.prepareStatement(
                "SELECT seq, tabla, registro_id, hash_anterior, hash FROM cadena ORDER BY seq");
             ResultSet rs = ps.executeQuery()) {
            while (rs.next()) {
                long seq = rs.getLong("seq");
                String tabla = rs.getString("tabla");
                String id = rs.getString("registro_id");
                String hashAnterior = rs.getString("hash_anterior");
                String hash = rs.getString("hash");

                if (!hashAnterior.equals(anterior)) {
                    return ResultadoVerificacion.rota(revisados, anterior, seq, tabla, id,
                            "hash_anterior no coincide con el eslabón previo: falta, sobra o se movió un eslabón");
                }

                Optional<String> contenido = LectorCanonico.leer(conn, tabla, id);
                if (contenido.isEmpty()) {
                    return ResultadoVerificacion.rota(revisados, anterior, seq, tabla, id,
                            "el registro de este eslabón ya no existe en la tabla");
                }

                String recalculado = Sha256.eslabon(hashAnterior, contenido.get());
                if (!recalculado.equals(hash)) {
                    return ResultadoVerificacion.rota(revisados, anterior, seq, tabla, id,
                            "el contenido del registro cambió: el hash recalculado no coincide con el guardado");
                }

                anterior = hash;
                revisados++;
            }
        }

        // ---- 2. Registros que no están en la cadena ---------------------------
        for (String tabla : TABLAS) {
            // El nombre de tabla sale de la lista fija de arriba, no del usuario.
            String sql = "SELECT t.id FROM " + tabla + " t "
                    + "WHERE NOT EXISTS (SELECT 1 FROM cadena c WHERE c.tabla = ? AND c.registro_id = t.id) "
                    + "ORDER BY t.seq LIMIT 1";
            try (PreparedStatement ps = conn.prepareStatement(sql)) {
                ps.setString(1, tabla);
                try (ResultSet rs = ps.executeQuery()) {
                    if (rs.next()) {
                        return ResultadoVerificacion.rota(revisados, anterior, null, tabla, rs.getString(1),
                                "registro sin eslabón en la cadena: entró sin pasar por la custodia");
                    }
                }
            }
        }

        return ResultadoVerificacion.integra(revisados, anterior);
    }
}