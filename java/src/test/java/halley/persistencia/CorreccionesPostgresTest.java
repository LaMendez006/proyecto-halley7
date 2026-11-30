package halley.persistencia;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import halley.modelo.Correccion;
import halley.modelo.Lote;
import halley.modelo.ResultadoCorreccion;
import halley.modelo.Snapshot;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.Test;

import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.junit.jupiter.api.Assumptions.assumeTrue;

/**
 * Correcciones CONTRA LA BASE DE PRUEBAS (solo con HALLEY_TEST_DB=1).
 *
 * <p>Comprueban lo que pide el criterio 9: la evidencia original no cambia,
 * la corrección queda como versión aparte, se puede pedir la vista original
 * o la corregida, y la cadena sigue íntegra.
 */
class CorreccionesPostgresTest {

    private static final ObjectMapper JSON = new ObjectMapper();
    private static AlmacenPostgres almacen;

    @BeforeAll
    static void preparar() {
        assumeTrue("1".equals(System.getenv("HALLEY_TEST_DB")), "HALLEY_TEST_DB=1 no está definida");
        almacen = new AlmacenPostgres(BaseDatos.desdeEntorno());
    }

    /** Guarda una lectura de tarjeta de prueba y devuelve su id. */
    private static String guardarTarjeta() throws Exception {
        String id = "t-" + UUID.randomUUID().toString().substring(0, 8);
        almacen.guardar(Lote.desdeJson(JSON.readTree("""
                {"eventos":[{"id":"%s","fuente":"tarjetas","tipo":"acceso_tarjeta","tarjeta":"IV-07",
                  "puerta":"P4","modulo":"GEN","ts_utc":"2041-06-14T01:20:33Z","estado":"valido",
                  "crudo":"2041-06-14T01:20:33,IV-07,P4,LAB-B,GEN,OK"}]}
                """.formatted(id))));
        return id;
    }

    /** Busca un evento por id dentro de un snapshot. */
    private static JsonNode evento(Snapshot s, String id) throws Exception {
        for (JsonNode e : JSON.readTree(s.eventosJson())) {
            if (id.equals(e.get("id").asText())) {
                return e;
            }
        }
        throw new AssertionError("el evento " + id + " no está en el snapshot");
    }

    @Test
    void laCorreccionSeAplicaEnLaVistaCorregidaYLaOriginalNoCambia() throws Exception {
        String id = guardarTarjeta();
        Snapshot antes = almacen.snapshot("corregida");

        ResultadoCorreccion r = almacen.corregir(new Correccion(id, "ts_utc", "2041-06-14T01:17:33Z",
                "reloj del lector P4 adelantado 3 minutos", "agencia-chile"));
        assertEquals(1, r.version());

        JsonNode original = evento(almacen.snapshot("original"), id);
        JsonNode corregida = evento(almacen.snapshot("corregida"), id);
        assertEquals("2041-06-14T01:20:33Z", original.get("ts_utc").asText(), "la original no cambia");
        assertEquals("2041-06-14T01:17:33Z", corregida.get("ts_utc").asText(), "la corregida aplica la corrección");
        assertTrue(corregida.get("corregido").asBoolean());

        // El snapshot de ANTES de la corrección sigue igual: se puede reconstruir el pasado.
        assertEquals("2041-06-14T01:20:33Z",
                evento(almacen.snapshot(antes.version(), "corregida"), id).get("ts_utc").asText());

        assertTrue(almacen.verificar().ok(), "la corrección entró a la cadena sin romperla");
    }

    @Test
    void dosCorreccionesDelMismoRegistroSonVersiones1Y2YValeLaUltima() throws Exception {
        String id = guardarTarjeta();
        assertEquals(1, almacen.corregir(new Correccion(id, "estado", "sospechoso", "primera revisión", "agencia-a")).version());
        assertEquals(2, almacen.corregir(new Correccion(id, "estado", "corrupto", "segunda revisión", "agencia-b")).version());

        assertEquals("corrupto", evento(almacen.snapshot("corregida"), id).get("estado").asText());
        assertEquals("valido", evento(almacen.snapshot("original"), id).get("estado").asText());
    }

    @Test
    void noSeCorrigeUnRegistroQueNoExiste() {
        AlmacenException ex = assertThrows(AlmacenException.class, () -> almacen.corregir(
                new Correccion("no-existe-" + UUID.randomUUID(), "estado", "corrupto", "m", "a")));
        assertTrue(ex.esDatoInvalido());
    }

    @Test
    void noSeCorrigeHaciaUnaPersonaQueNoExiste() throws Exception {
        String id = guardarTarjeta();
        AlmacenException ex = assertThrows(AlmacenException.class, () -> almacen.corregir(
                new Correccion(id, "persona_id", "nadie", "m", "a")));
        assertTrue(ex.esDatoInvalido());
        assertTrue(ex.getMessage().contains("'nadie' no existe como persona_id"));
    }
}
