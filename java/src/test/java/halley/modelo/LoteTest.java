package halley.modelo;

import com.fasterxml.jackson.databind.ObjectMapper;
import org.junit.jupiter.api.Test;

import java.time.Instant;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

/** Pruebas de la lectura y validación del JSON que llega a POST /evidencia. */
class LoteTest {

    private static final ObjectMapper JSON = new ObjectMapper();

    private static Lote leer(String json) throws Exception {
        return Lote.desdeJson(JSON.readTree(json));
    }

    @Test
    void leeUnEventoCompleto() throws Exception {
        Lote l = leer("""
                {"eventos":[{"id":"tarj-000004","fuente":"tarjetas","linea":5,
                  "tipo":"acceso_tarjeta","persona_id":"valcarcel","tarjeta":"IV-07",
                  "modulo":"GEN","puerta":"P4","ts_utc":"2041-06-14T01:20:33Z",
                  "estado":"valido","datos":{"resultado":"OK"},
                  "crudo":"2041-06-14T01:20:33,IV-07,P4,LAB-B,GEN,OK"}]}
                """);
        EventoEntrada e = l.eventos().get(0);
        assertEquals("tarj-000004", e.id());
        assertEquals("archivo", e.origen());          // valor por defecto
        assertEquals("exacta", e.tsPrecision());      // deducido: hay hora
        assertEquals(Instant.parse("2041-06-14T01:20:33Z"), e.tsUtc());
        assertEquals(5, e.linea());
        assertTrue(l.problemas().isEmpty());
    }

    @Test
    void sinHoraLaPrecisionEsDesconocidaYDatosVacio() throws Exception {
        Lote l = leer("""
                {"eventos":[{"id":"tarj-000007","fuente":"tarjetas","tipo":"acceso_tarjeta",
                  "estado":"corrupto","crudo":"2041-06-14T0#:4?:1?,AK-0?,P2,DO"}]}
                """);
        EventoEntrada e = l.eventos().get(0);
        assertNull(e.tsUtc());
        assertEquals("desconocida", e.tsPrecision());
        assertEquals("{}", e.datos().toString());
    }

    @Test
    void leeUnProblemaConSuEvidencia() throws Exception {
        Lote l = leer("""
                {"problemas":[{"id":"prob-0001","fuente":"energia","tipo":"contradiccion",
                  "descripcion":"Hora del corte distinta","severidad":"alta",
                  "evidencia":["ener-000002","radi-000004","bita-000003"]}]}
                """);
        assertEquals(3, l.problemas().get(0).evidencia().size());
    }

    @Test
    void faltaUnCampoObligatorioYDiceDonde() {
        IllegalArgumentException ex = assertThrows(IllegalArgumentException.class, () -> leer("""
                {"eventos":[{"id":"a","fuente":"radio","tipo":"mensaje_radio","estado":"valido","crudo":"x"},
                            {"id":"b","fuente":"radio","tipo":"mensaje_radio","estado":"valido"}]}
                """));
        assertEquals("eventos[1]: falta 'crudo'", ex.getMessage());
    }

    @Test
    void horaQueNoEsUtcIsoSeRechaza() {
        assertThrows(IllegalArgumentException.class, () -> leer("""
                {"eventos":[{"id":"a","fuente":"presencia","tipo":"conteo_personas",
                  "ts_utc":"01.30","estado":"valido","crudo":"01.30;COM;1"}]}
                """));
    }

    @Test
    void loteVacioSeRechaza() {
        assertThrows(IllegalArgumentException.class, () -> leer("{\"eventos\":[]}"));
    }
}