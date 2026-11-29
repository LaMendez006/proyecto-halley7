package halley.custodia;

import com.fasterxml.jackson.databind.ObjectMapper;
import halley.modelo.Lote;
import halley.persistencia.AlmacenPostgres;
import halley.persistencia.BaseDatos;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.Test;

import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.Statement;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.junit.jupiter.api.Assumptions.assumeTrue;

/**
 * Pruebas del verificador CONTRA LA BASE DE PRUEBAS (solo con HALLEY_TEST_DB=1).
 *
 * <p>La prueba de manipulación necesita además la clave del administrador
 * (HALLEY_DB_ADMIN_PASSWORD): actúa como un atacante con todos los
 * privilegios, que apaga el trigger, altera una fila y luego la restaura.
 */
class VerificadorCadenaTest {

    private static final ObjectMapper JSON = new ObjectMapper();
    private static BaseDatos bd;
    private static AlmacenPostgres almacen;

    @BeforeAll
    static void preparar() {
        assumeTrue("1".equals(System.getenv("HALLEY_TEST_DB")), "HALLEY_TEST_DB=1 no está definida");
        bd = BaseDatos.desdeEntorno();
        almacen = new AlmacenPostgres(bd);
    }

    private static String guardarEvento() throws Exception {
        String id = "t-" + UUID.randomUUID().toString().substring(0, 8);
        almacen.guardar(Lote.desdeJson(JSON.readTree("""
                {"eventos":[{"id":"%s","fuente":"tarjetas","tipo":"acceso_tarjeta","tarjeta":"LP-04",
                  "puerta":"P7","modulo":"ALM","ts_utc":"2041-06-14T01:39:47Z","estado":"sospechoso",
                  "crudo":"2041-06-14T01:39:47,LP-04,P7,GEN,ALM,OK"}]}
                """.formatted(id))));
        return id;
    }

    private static String entorno(String nombre, String porDefecto) {
        String v = System.getenv(nombre);
        return (v == null || v.isBlank()) ? porDefecto : v;
    }

    @Test
    void laCadenaGuardadaEsIntegra() throws Exception {
        guardarEvento();
        try (Connection conn = bd.conectar()) {
            ResultadoVerificacion r = VerificadorCadena.verificar(conn);
            assertTrue(r.ok(), () -> "la cadena debería estar íntegra: " + r);
            assertTrue(r.revisados() > 0);
        }
    }

    /**
     * La prueba de la sustentación: un SUPERUSUARIO apaga el trigger, cambia
     * la hora en el texto crudo de una fila, y el verificador debe señalar
     * el eslabón exacto. Luego se restaura y la cadena vuelve a cuadrar.
     */
    @Test
    void detectaUnaManipulacionEnElEslabonExacto() throws Exception {
        String claveAdmin = System.getenv("HALLEY_DB_ADMIN_PASSWORD");
        assumeTrue(claveAdmin != null && !claveAdmin.isBlank(), "sin clave de administrador");

        String id = guardarEvento();
        long seqEsperado;
        try (Connection conn = bd.conectar();
             PreparedStatement ps = conn.prepareStatement(
                     "SELECT seq FROM cadena WHERE tabla = 'evidencia' AND registro_id = ?")) {
            ps.setString(1, id);
            try (ResultSet rs = ps.executeQuery()) {
                rs.next();
                seqEsperado = rs.getLong(1);
            }
        }

        String url = "jdbc:postgresql://" + entorno("HALLEY_DB_HOST", "localhost") + ":"
                + entorno("HALLEY_DB_PORT", "5432") + "/" + entorno("HALLEY_DB_NAME", "halley7");
        try (Connection admin = DriverManager.getConnection(url, entorno("HALLEY_DB_ADMIN_USER", "postgres"), claveAdmin);
             Statement st = admin.createStatement()) {
            try {
                st.execute("ALTER TABLE evidencia DISABLE TRIGGER evidencia_solo_anexo");
                st.executeUpdate("UPDATE evidencia SET crudo = replace(crudo, '01:39:47', '01:29:47') WHERE id = '" + id + "'");

                try (Connection conn = bd.conectar()) {
                    ResultadoVerificacion r = VerificadorCadena.verificar(conn);
                    assertFalse(r.ok());
                    assertEquals(seqEsperado, r.seqRoto());
                    assertEquals(id, r.registroId());
                }
            } finally {
                st.executeUpdate("UPDATE evidencia SET crudo = replace(crudo, '01:29:47', '01:39:47') WHERE id = '" + id + "'");
                st.execute("ALTER TABLE evidencia ENABLE TRIGGER evidencia_solo_anexo");
            }
        }
        try (Connection conn = bd.conectar()) {
            assertTrue(VerificadorCadena.verificar(conn).ok(), "restaurado el dato, la cadena vuelve a cuadrar");
        }
    }
}