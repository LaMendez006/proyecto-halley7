package halley.consultas;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import halley.modelo.Correccion;
import halley.modelo.Lote;
import halley.persistencia.AlmacenPostgres;
import halley.persistencia.BaseDatos;
import halley.razonador.Razonador;
import halley.razonador.RespuestaRazonador;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.Test;

import java.util.List;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.junit.jupiter.api.Assumptions.assumeTrue;

/**
 * Reconstrucción CONTRA LA BASE DE PRUEBAS (solo con HALLEY_TEST_DB=1):
 * después de la consulta llegan lecturas nuevas Y una corrección, y aun así
 * la respuesta pasada se reconstruye idéntica (criterio 10).
 */
class ReconstruccionPostgresTest {

    private static final ObjectMapper JSON = new ObjectMapper();
    private static AlmacenPostgres almacen;

    /** Responde con la cantidad de eventos y la hora del último: cambia si cambia el snapshot. */
    private static final Razonador DETERMINISTA = (pregunta, s) -> {
        try {
            JsonNode ev = JSON.readTree(s.eventosJson());
            JsonNode ultimo = ev.get(ev.size() - 1);
            String json = "{\"resultado\":\"no_se_puede_saber\",\"evidencia\":[\"" + ultimo.get("id").asText()
                    + "\"],\"razon\":\"" + ev.size() + " eventos, ultimo a las " + ultimo.get("ts_utc").asText()
                    + "\",\"snapshot_version\":" + s.version() + ",\"origen_evidencia\":\"peticion\"}";
            return new RespuestaRazonador("no_se_puede_saber", "r", List.of(ultimo.get("id").asText()), json);
        } catch (Exception e) {
            throw new IllegalStateException(e);
        }
    };

    @BeforeAll
    static void preparar() {
        assumeTrue("1".equals(System.getenv("HALLEY_TEST_DB")), "HALLEY_TEST_DB=1 no está definida");
        almacen = new AlmacenPostgres(BaseDatos.desdeEntorno());
    }

    private static String guardar(String ts) throws Exception {
        String id = "t-" + UUID.randomUUID().toString().substring(0, 8);
        almacen.guardar(Lote.desdeJson(JSON.readTree("""
                {"eventos":[{"id":"%s","fuente":"vivo","origen":"vivo","tipo":"lectura_temperatura",
                  "ts_utc":"%s","estado":"valido","datos":{"celsius":-7.0},"crudo":"x"}]}
                """.formatted(id, ts))));
        return id;
    }

    @Test
    void unaRespuestaPasadaSeReconstruyeIdenticaAunqueDespuesLleguenDatosYCorrecciones() throws Exception {
        String id = guardar("2041-06-14T02:15:00Z");
        ServicioConsultas servicio = new ServicioConsultas(almacen, DETERMINISTA);
        ResultadoConsulta r = servicio.consultar("ana", "corregida",
                JSON.readTree("{\"pregunta\":\"quien_pudo_estar\",\"modulo\":\"ALM\"}"));

        guardar("2041-06-14T03:10:00Z");                                   // llega una lectura nueva
        almacen.corregir(new Correccion(id, "ts_utc", "2041-06-14T02:16:00Z", "reloj desfasado", "agencia"));

        Reconstruccion rec = servicio.reconstruir(r.consultaId());
        assertTrue(rec.identica(), "guardada: " + rec.consulta().respuestaJson() + "\nhoy: " + rec.reconstruidaJson());
        assertEquals(r.snapshotVersion(), rec.consulta().snapshotVersion());
    }
}
