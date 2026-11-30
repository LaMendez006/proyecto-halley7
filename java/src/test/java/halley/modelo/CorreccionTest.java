package halley.modelo;

import com.fasterxml.jackson.databind.ObjectMapper;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

/** Pruebas de la lectura y validación de una corrección. */
class CorreccionTest {

    private static final ObjectMapper JSON = new ObjectMapper();

    private static Correccion leer(String json) throws Exception {
        return Correccion.desdeJson(JSON.readTree(json));
    }

    @Test
    void leeUnaCorreccionDeHora() throws Exception {
        Correccion c = leer("""
                {"evidencia_id":"tarj-000004","campo":"ts_utc","valor_nuevo":"2041-06-14T01:17:33Z",
                 "motivo":"reloj del lector P4 adelantado 3 minutos","autor":"agencia-chile"}
                """);
        assertEquals("tarj-000004", c.evidenciaId());
        assertEquals("ts_utc", c.campo());
        assertEquals("2041-06-14T01:17:33Z", c.valorNuevo());
        assertEquals("agencia-chile", c.autor());
    }

    @Test
    void rechazaUnCampoQueNoSePuedeCorregir() {
        IllegalArgumentException ex = assertThrows(IllegalArgumentException.class, () -> leer("""
                {"evidencia_id":"x","campo":"crudo","valor_nuevo":"otro texto","motivo":"m","autor":"a"}
                """));
        assertTrue(ex.getMessage().startsWith("campo no corregible"));
    }

    @Test
    void rechazaUnaHoraMalEscrita() {
        assertThrows(IllegalArgumentException.class, () -> leer("""
                {"evidencia_id":"x","campo":"ts_utc","valor_nuevo":"01.17","motivo":"m","autor":"a"}
                """));
    }

    @Test
    void rechazaUnEstadoInventado() {
        assertThrows(IllegalArgumentException.class, () -> leer("""
                {"evidencia_id":"x","campo":"estado","valor_nuevo":"falso","motivo":"m","autor":"a"}
                """));
    }

    @Test
    void elMotivoYElAutorSonObligatorios() {
        IllegalArgumentException ex = assertThrows(IllegalArgumentException.class, () -> leer("""
                {"evidencia_id":"x","campo":"estado","valor_nuevo":"corrupto","autor":"a"}
                """));
        assertEquals("falta 'motivo'", ex.getMessage());
        assertThrows(IllegalArgumentException.class, () -> leer("""
                {"evidencia_id":"x","campo":"estado","valor_nuevo":"corrupto","motivo":"m"}
                """));
    }
}
