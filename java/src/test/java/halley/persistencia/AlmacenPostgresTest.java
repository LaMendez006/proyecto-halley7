package halley.persistencia;

import com.fasterxml.jackson.databind.ObjectMapper;
import halley.custodia.LectorCanonico;
import halley.custodia.Sha256;
import halley.modelo.Lote;
import halley.modelo.RegistroConsulta;
import halley.modelo.ResultadoLote;
import halley.modelo.Snapshot;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.Test;

import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.Statement;
import java.util.List;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.junit.jupiter.api.Assumptions.assumeTrue;

/**
 * Pruebas CONTRA UNA BASE REAL. Solo corren si existe la variable
 * HALLEY_TEST_DB=1; si no, JUnit las omite (no fallan).
 *
 * <p>Usan la base indicada en las variables HALLEY_DB_* y escriben en
 * ella, así que deben apuntar a una base de PRUEBAS, nunca a la real:
 * <pre>
 *   cp config/halley.env config/halley-test.env   # HALLEY_DB_NAME=halley7_test
 *   HALLEY_ENV_FILE=config/halley-test.env ./scripts/setup_db.sh
 *   set -a; source <(tr -d '\r' < config/halley-test.env); set +a
 *   cd java && HALLEY_TEST_DB=1 mvn package
 * </pre>
 * Como las tablas no admiten DELETE, cada ejecución usa ids nuevos
 * (con un sufijo aleatorio) para no chocar con las anteriores.
 */
class AlmacenPostgresTest {

    private static final ObjectMapper JSON = new ObjectMapper();
    private static BaseDatos bd;
    private static AlmacenPostgres almacen;

    @BeforeAll
    static void preparar() {
        assumeTrue("1".equals(System.getenv("HALLEY_TEST_DB")), "HALLEY_TEST_DB=1 no está definida");
        bd = BaseDatos.desdeEntorno();
        almacen = new AlmacenPostgres(bd);
    }

    /** Sufijo aleatorio para que los ids no se repitan entre ejecuciones. */
    private static String sufijo() {
        return UUID.randomUUID().toString().substring(0, 8);
    }

    private static Lote lote(String json) throws Exception {
        return Lote.desdeJson(JSON.readTree(json));
    }

    @Test
    void guardaEventoYProblemaEncadenados() throws Exception {
        String s = sufijo();
        ResultadoLote r = almacen.guardar(lote("""
                {"eventos":[
                   {"id":"t-%1$s-a","fuente":"tarjetas","tipo":"acceso_tarjeta","persona_id":"valcarcel",
                    "tarjeta":"IV-07","modulo":"GEN","puerta":"P4","ts_utc":"2041-06-14T01:20:33Z",
                    "estado":"valido","datos":{"celsius":12.0,"b":1,"a":2},"crudo":"linea a"},
                   {"id":"t-%1$s-b","fuente":"tarjetas","tipo":"acceso_tarjeta","tarjeta":"IV-07",
                    "ts_utc":"2041-06-14T01:20:33Z","estado":"duplicado","crudo":"linea b"}],
                 "problemas":[
                   {"id":"p-%1$s","fuente":"tarjetas","tipo":"duplicado","descripcion":"fila repetida",
                    "severidad":"baja","evidencia":["t-%1$s-b","t-%1$s-a"]}]}
                """.formatted(s)));

        assertEquals(2, r.eventosNuevos());
        assertEquals(1, r.problemasNuevos());
        assertEquals(0, r.yaExistian());

        // El hash guardado en la cadena coincide con el recalculado desde la fila.
        try (Connection conn = bd.conectar();
             PreparedStatement ps = conn.prepareStatement(
                     "SELECT hash_anterior, hash FROM cadena WHERE tabla = 'problemas' AND registro_id = ?")) {
            ps.setString(1, "p-" + s);
            try (ResultSet rs = ps.executeQuery()) {
                assertTrue(rs.next());
                String contenido = LectorCanonico.leer(conn, "problemas", "p-" + s).orElseThrow();
                assertTrue(contenido.contains("\"_evidencia\":[\"t-" + s + "-a\",\"t-" + s + "-b\"]"),
                        "la evidencia citada va ordenada dentro del contenido canónico");
                assertEquals(rs.getString(2), Sha256.eslabon(rs.getString(1), contenido));
            }
        }
    }

    @Test
    void reenviarElMismoLoteNoDuplica() throws Exception {
        String json = """
                {"eventos":[{"id":"t-%s","fuente":"vivo","origen":"vivo","tipo":"lectura_temperatura",
                  "ts_utc":"2041-06-14T02:00:00Z","estado":"valido","datos":{"sensor":"T-ALM","celsius":-6.3},
                  "crudo":"{...}"}]}
                """.formatted(sufijo());
        assertEquals(1, almacen.guardar(lote(json)).eventosNuevos());
        ResultadoLote segunda = almacen.guardar(lote(json));   // como un reintento de Julia
        assertEquals(0, segunda.eventosNuevos());
        assertEquals(1, segunda.yaExistian());
    }

    @Test
    void unDatoInvalidoRechazaTodoElLote() throws Exception {
        String s = sufijo();
        AlmacenException ex = assertThrows(AlmacenException.class, () -> almacen.guardar(lote("""
                {"eventos":[
                   {"id":"t-%1$s-ok","fuente":"radio","tipo":"mensaje_radio","estado":"valido","crudo":"x"},
                   {"id":"t-%1$s-mal","fuente":"radio","tipo":"tipo_que_no_existe","estado":"valido","crudo":"y"}]}
                """.formatted(s))));
        assertTrue(ex.esDatoInvalido());

        // Por la transacción, tampoco quedó guardado el evento bueno.
        try (Connection conn = bd.conectar(); Statement st = conn.createStatement();
             ResultSet rs = st.executeQuery("SELECT count(*) FROM evidencia WHERE id = 't-" + s + "-ok'")) {
            rs.next();
            assertEquals(0, rs.getInt(1));
        }
    }

    @Test
    void elRolDeLaAppNoPuedeModificarEvidencia() throws Exception {
        try (Connection conn = bd.conectar(); Statement st = conn.createStatement()) {
            java.sql.SQLException ex = assertThrows(java.sql.SQLException.class,
                    () -> st.executeUpdate("UPDATE evidencia SET estado = 'corrupto'"));
            assertEquals("42501", ex.getSQLState());   // insufficient_privilege
            assertFalse(conn.isClosed());
        }
    }

    @Test
    void elSnapshotVigenteTraeLoGuardadoEnOrden() throws Exception {
        String s = sufijo();
        ResultadoLote r = almacen.guardar(lote("""
                {"eventos":[
                   {"id":"t-%1$s-1","fuente":"radio","tipo":"mensaje_radio","estado":"valido",
                    "ts_utc":"2041-06-14T01:47:00Z","crudo":"primero"},
                   {"id":"t-%1$s-2","fuente":"radio","tipo":"mensaje_radio","estado":"valido",
                    "ts_utc":"2041-06-14T02:00:00Z","crudo":"segundo"}]}
                """.formatted(s)));

        Snapshot snap = almacen.snapshot("original");
        assertTrue(snap.version() >= r.ultimoSeqCadena());
        int a = snap.eventosJson().indexOf("t-" + s + "-1");
        int b = snap.eventosJson().indexOf("t-" + s + "-2");
        assertTrue(a >= 0 && b > a, "los dos eventos están y en orden de llegada");
        assertTrue(snap.eventosJson().contains("\"ts_utc\":\"2041-06-14T01:47:00Z\""),
                "la hora va en ISO UTC con Z, como pide el contrato con Prolog");
    }

    /**
     * La propiedad clave de C4: un snapshot pasado no cambia aunque llegue
     * evidencia nueva. Dos consultas con la misma versión reciben lo mismo.
     */
    @Test
    void unSnapshotPasadoNoCambiaAunqueLleguenDatosNuevos() throws Exception {
        Snapshot antes = almacen.snapshot("corregida");

        almacen.guardar(lote("""
                {"eventos":[{"id":"t-%s","fuente":"vivo","origen":"vivo","tipo":"lectura_temperatura",
                  "ts_utc":"2041-06-14T02:10:00Z","estado":"valido","datos":{"celsius":-7.4},"crudo":"x"}]}
                """.formatted(sufijo())));

        Snapshot otraVez = almacen.snapshot(antes.version(), "corregida");
        assertEquals(antes.eventosJson(), otraVez.eventosJson());
        assertTrue(almacen.snapshot("corregida").cantidad() > antes.cantidad());
    }

    @Test
    void unaVistaInvalidaSeRechaza() {
        assertThrows(IllegalArgumentException.class, () -> almacen.snapshot("todas"));
    }

    /**
     * La consulta y la respuesta quedan cada una con su eslabón, la
     * respuesta con sus vínculos a la evidencia, y el hash guardado coincide
     * con el recalculado desde la fila (incluye la evidencia citada).
     */
    @Test
    void guardarConsultaEncadenaConsultaYRespuesta() throws Exception {
        String s = sufijo();
        almacen.guardar(lote("""
                {"eventos":[{"id":"t-%s","fuente":"tarjetas","tipo":"acceso_tarjeta","tarjeta":"LP-04",
                  "ts_utc":"2041-06-14T01:39:47Z","estado":"sospechoso","crudo":"x"}]}
                """.formatted(s)));
        Snapshot snap = almacen.snapshot("corregida");

        String contenido = "{\"resultado\":\"posible\",\"evidencia\":[\"t-" + s + "\"],"
                + "\"razon\":\"prueba\",\"snapshot_version\":" + snap.version()
                + ",\"origen_evidencia\":\"peticion\"}";
        long seq = almacen.guardarConsulta(new RegistroConsulta("cons-" + s, "resp-" + s, "ana",
                "{\"pregunta\":\"quien_pudo_usar_tarjeta\",\"tarjeta\":\"LP-04\"}",
                snap.version(), "corregida", "posible", "prueba", List.of("t-" + s, "t-" + s), contenido));
        assertTrue(seq > snap.version(), "los eslabones de la consulta van después del snapshot");

        try (Connection conn = bd.conectar();
             PreparedStatement ps = conn.prepareStatement(
                     "SELECT tabla, registro_id, hash_anterior, hash FROM cadena WHERE registro_id IN (?, ?) ORDER BY seq")) {
            ps.setString(1, "cons-" + s);
            ps.setString(2, "resp-" + s);
            try (ResultSet rs = ps.executeQuery()) {
                assertTrue(rs.next());
                assertEquals("consultas", rs.getString(1));
                assertTrue(rs.next());
                assertEquals("respuestas", rs.getString(1));
                String canonico = LectorCanonico.leer(conn, "respuestas", "resp-" + s).orElseThrow();
                assertTrue(canonico.contains("\"_evidencia\":[\"t-" + s + "\"]"), "el id repetido se guarda una vez");
                assertEquals(rs.getString(4), Sha256.eslabon(rs.getString(3), canonico));
            }
        }
    }

    @Test
    void unaRespuestaQueCitaEvidenciaInexistenteNoSeGuarda() throws Exception {
        String s = sufijo();
        AlmacenException ex = assertThrows(AlmacenException.class, () -> almacen.guardarConsulta(
                new RegistroConsulta("cons-" + s, "resp-" + s, "ana", "{\"pregunta\":\"x\"}", 0, "original",
                        "posible", "r", List.of("no-existe-" + s), "{\"resultado\":\"posible\"}")));
        assertTrue(ex.esDatoInvalido());

        // Por la transacción, tampoco quedó la consulta.
        try (Connection conn = bd.conectar(); Statement st = conn.createStatement();
             ResultSet rs = st.executeQuery("SELECT count(*) FROM consultas WHERE id = 'cons-" + s + "'")) {
            rs.next();
            assertEquals(0, rs.getInt(1));
        }
    }
}