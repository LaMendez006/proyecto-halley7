package halley.consultas;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import halley.modelo.Lote;
import halley.modelo.Snapshot;
import halley.persistencia.AlmacenPostgres;
import halley.persistencia.BaseDatos;
import halley.razonador.Razonador;
import halley.razonador.RespuestaRazonador;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.Test;

import java.util.ArrayList;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assumptions.assumeTrue;

/**
 * Consultas contra la BASE REAL (como AlmacenPostgresTest, solo corre con
 * HALLEY_TEST_DB=1 y debe apuntar a la base de pruebas).
 *
 * <p>Usa un razonador falso pero determinista: su respuesta depende solo de
 * la evidencia del snapshot (cuántos eventos y cuál es el último). Así se
 * puede comprobar que la consulta usó exactamente su snapshot.
 */
class ConsultasPostgresTest {

    private static final ObjectMapper JSON = new ObjectMapper();
    private static AlmacenPostgres almacen;

    /** Responde con el número de eventos y el id del último: cambia si cambia el snapshot. */
    private static final Razonador DETERMINISTA = (pregunta, s) -> {
        try {
            JsonNode eventos = JSON.readTree(s.eventosJson());
            String ultimo = eventos.get(eventos.size() - 1).get("id").asText();
            String json = "{\"resultado\":\"no_se_puede_saber\",\"evidencia\":[\"" + ultimo + "\"],"
                    + "\"razon\":\"" + eventos.size() + " eventos\",\"snapshot_version\":" + s.version()
                    + ",\"origen_evidencia\":\"peticion\"}";
            return new RespuestaRazonador("no_se_puede_saber", eventos.size() + " eventos", List.of(ultimo), json);
        } catch (Exception e) {
            throw new IllegalStateException(e);
        }
    };

    @BeforeAll
    static void preparar() {
        assumeTrue("1".equals(System.getenv("HALLEY_TEST_DB")), "HALLEY_TEST_DB=1 no está definida");
        almacen = new AlmacenPostgres(BaseDatos.desdeEntorno());
    }

    private static void guardarEvento() throws Exception {
        almacen.guardar(Lote.desdeJson(JSON.readTree("""
                {"eventos":[{"id":"t-%s","fuente":"vivo","origen":"vivo","tipo":"lectura_temperatura",
                  "ts_utc":"2041-06-14T02:15:00Z","estado":"valido","datos":{"celsius":-7.0},"crudo":"x"}]}
                """.formatted(UUID.randomUUID().toString().substring(0, 8)))));
    }

    /**
     * 20 consultas simultáneas mientras entra evidencia nueva. Para cada una
     * se reconstruye la respuesta con snapshot(version, vista): debe dar
     * exactamente el mismo JSON (C4 y criterio 10).
     */
    @Test
    void consultasSimultaneasSeReconstruyenIdenticas() throws Exception {
        guardarEvento();   // que haya al menos un evento
        ServicioConsultas servicio = new ServicioConsultas(almacen, DETERMINISTA);
        JsonNode pregunta = JSON.readTree("{\"pregunta\":\"quien_pudo_estar\",\"modulo\":\"ALM\"}");

        ExecutorService hilos = Executors.newFixedThreadPool(20);
        CountDownLatch salida = new CountDownLatch(1);
        List<Future<ResultadoConsulta>> futuros = new ArrayList<>();
        for (int i = 0; i < 20; i++) {
            String quien = "inv-" + i;
            futuros.add(hilos.submit(() -> {
                salida.await();
                return servicio.consultar(quien, "corregida", pregunta);
            }));
        }
        salida.countDown();
        guardarEvento();   // evidencia nueva en medio de las consultas
        guardarEvento();

        for (Future<ResultadoConsulta> f : futuros) {
            ResultadoConsulta r = f.get();
            Snapshot mismo = almacen.snapshot(r.snapshotVersion(), r.vista());
            assertEquals(r.respuesta().contenidoJson(), DETERMINISTA.preguntar(pregunta, mismo).contenidoJson(),
                    "la respuesta de " + r.consultaId() + " se reconstruye idéntica desde su snapshot");
        }
        hilos.shutdown();
    }
}