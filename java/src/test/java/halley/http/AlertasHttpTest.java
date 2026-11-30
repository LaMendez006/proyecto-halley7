package halley.http;

import com.fasterxml.jackson.databind.JsonNode;
import halley.modelo.Lote;
import halley.modelo.RegistroConsulta;
import halley.modelo.ResultadoLote;
import halley.modelo.Snapshot;
import halley.persistencia.Almacen;
import halley.razonador.Razonador;
import halley.razonador.RespuestaRazonador;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.util.List;
import java.util.concurrent.BlockingQueue;
import java.util.concurrent.LinkedBlockingQueue;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicLong;
import java.util.stream.Stream;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * Prueba de punta a punta de las alertas por HTTP: un investigador pregunta,
 * abre GET /alertas (SSE), llega evidencia por POST /evidencia y le llega la
 * alerta. Con almacén y razonador falsos (sin base ni Prolog).
 */
class AlertasHttpTest {

    /** Almacén falso: cada lote sube la versión del snapshot. */
    static final class AlmacenFalso implements Almacen {
        final AtomicLong version = new AtomicLong(1);

        @Override
        public ResultadoLote guardar(Lote lote) {
            return new ResultadoLote(lote.eventos().size(), 0, 0, version.incrementAndGet());
        }

        @Override
        public Snapshot snapshot(String vista) {
            return snapshot(version.get(), vista);
        }

        @Override
        public Snapshot snapshot(long v, String vista) {
            return new Snapshot(v, vista, 0, "[]");
        }

        @Override
        public long guardarConsulta(RegistroConsulta registro) {
            return version.get();
        }
    }

    /** Antes de la versión 2 no se sabe; desde la 2, la lectura nueva lo hace posible. */
    static final Razonador RAZONADOR = (JsonNode pregunta, Snapshot s) -> s.version() < 2
            ? new RespuestaRazonador("no_se_puede_saber", "sin datos", List.of(),
                "{\"resultado\":\"no_se_puede_saber\",\"evidencia\":[],\"origen_evidencia\":\"peticion\"}")
            : new RespuestaRazonador("posible", "uso en P7", List.of("vivo-tarj-1"),
                "{\"resultado\":\"posible\",\"evidencia\":[\"vivo-tarj-1\"],\"origen_evidencia\":\"peticion\"}");

    private ServidorHttp servidor;
    private final HttpClient cliente = HttpClient.newHttpClient();

    @BeforeEach
    void arrancar() throws Exception {
        servidor = new ServidorHttp(0, 4, new AlmacenFalso(), RAZONADOR);
        servidor.iniciar();
    }

    @AfterEach
    void detener() {
        servidor.detener();
    }

    private URI url(String ruta) {
        return URI.create("http://localhost:" + servidor.puerto() + ruta);
    }

    private int post(String ruta, String cuerpo) throws Exception {
        return cliente.send(HttpRequest.newBuilder(url(ruta)).POST(HttpRequest.BodyPublishers.ofString(cuerpo)).build(),
                HttpResponse.BodyHandlers.ofString()).statusCode();
    }

    /** Abre el canal SSE y deja cada línea recibida en una cola. */
    private BlockingQueue<String> escuchar(String investigador) {
        BlockingQueue<String> lineas = new LinkedBlockingQueue<>();
        cliente.sendAsync(HttpRequest.newBuilder(url("/alertas?investigador=" + investigador)).GET().build(),
                        HttpResponse.BodyHandlers.ofLines())
                .thenAccept(r -> {
                    try (Stream<String> s = r.body()) {
                        s.forEach(lineas::add);
                    }
                });
        return lineas;
    }

    /** Espera la línea "data:" del evento indicado (o null si no llega a tiempo). */
    private static String esperarEvento(BlockingQueue<String> lineas, String evento, int segundos) throws Exception {
        long limite = System.currentTimeMillis() + segundos * 1000L;
        boolean visto = false;
        while (System.currentTimeMillis() < limite) {
            String l = lineas.poll(200, TimeUnit.MILLISECONDS);
            if (l == null) continue;
            if (l.equals("event: " + evento)) visto = true;
            else if (visto && l.startsWith("data: ")) return l.substring(6);
        }
        return null;
    }

    @Test
    void elInvestigadorRecibeLaAlertaCuandoLlegaEvidenciaQueCambiaSuRespuesta() throws Exception {
        assertEquals(200, post("/consultas", """
                {"investigador":"ana","pregunta":{"pregunta":"quien_pudo_usar_tarjeta","tarjeta":"LP-04","hora":"02:50"}}
                """));
        BlockingQueue<String> ana = escuchar("ana");
        BlockingQueue<String> luis = escuchar("luis");
        assertNotNull(esperarEvento(ana, "conectado", 5));
        assertNotNull(esperarEvento(luis, "conectado", 5));

        assertEquals(200, post("/evidencia", """
                {"eventos":[{"id":"vivo-tarj-1","fuente":"vivo","origen":"vivo","tipo":"acceso_tarjeta",
                  "tarjeta":"LP-04","puerta":"P7","ts_utc":"2041-06-14T02:50:00Z","estado":"valido","crudo":"x"}]}
                """));

        String alerta = esperarEvento(ana, "alerta", 5);
        assertNotNull(alerta, "a ana le llega la alerta");
        assertTrue(alerta.contains("\"antes\":{\"resultado\":\"no_se_puede_saber\""));
        assertTrue(alerta.contains("\"evidencia_nueva\":[\"vivo-tarj-1\"]"));
        assertEquals(null, esperarEvento(luis, "alerta", 1), "a luis no, porque no hizo esa pregunta");
    }

    @Test
    void sinInvestigadorDa400() throws Exception {
        assertEquals(400, cliente.send(HttpRequest.newBuilder(url("/alertas")).GET().build(),
                HttpResponse.BodyHandlers.ofString()).statusCode());
    }
}
