package halley.razonador;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.sun.net.httpserver.HttpServer;
import halley.modelo.Snapshot;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

import java.io.IOException;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.URI;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
import java.util.ArrayDeque;
import java.util.Deque;
import java.util.List;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * Pruebas del cliente de Prolog contra un PROLOG FALSO: un servidor HTTP
 * pequeño, dentro de la prueba, que responde lo que se le programe.
 * Así se prueban los reintentos y los errores sin tener Prolog corriendo.
 */
class ClientePrologTest {

    private static final ObjectMapper JSON = new ObjectMapper();

    /** Snapshot de prueba con un evento. */
    private static final Snapshot SNAP = new Snapshot(42, "corregida", 1,
            "[{\"id\":\"tarj-000009\",\"tarjeta\":\"LP-04\",\"estado\":\"sospechoso\"}]");

    /** Respuesta válida, como la del ejemplo del contrato. */
    private static final String RESPUESTA_OK = """
            {"pregunta":"quien_pudo_usar_tarjeta","resultado":"posible",
             "evidencia":["bita-000002","tarj-000009"],
             "razon":"pudieron usarla: [petrov]","detalle":[],
             "snapshot_version":42,"origen_evidencia":"peticion"}
            """;

    private HttpServer prologFalso;
    /** Respuestas programadas: cada petición saca la siguiente (código y cuerpo). */
    private final Deque<Object[]> respuestas = new ArrayDeque<>();
    private final AtomicInteger peticiones = new AtomicInteger();
    private final AtomicReference<String> ultimoCuerpo = new AtomicReference<>();

    @BeforeEach
    void arrancar() throws IOException {
        prologFalso = HttpServer.create(new InetSocketAddress(0), 0);
        prologFalso.createContext("/preguntar", ex -> {
            peticiones.incrementAndGet();
            ultimoCuerpo.set(new String(ex.getRequestBody().readAllBytes(), StandardCharsets.UTF_8));
            Object[] r = respuestas.isEmpty() ? new Object[] {200, RESPUESTA_OK} : respuestas.poll();
            byte[] b = ((String) r[1]).getBytes(StandardCharsets.UTF_8);
            ex.sendResponseHeaders((Integer) r[0], b.length);
            try (OutputStream out = ex.getResponseBody()) {
                out.write(b);
            }
        });
        prologFalso.start();
    }

    @AfterEach
    void detener() {
        prologFalso.stop(0);
    }

    /** Cliente apuntando al Prolog falso, con esperas cortas para que la prueba sea rápida. */
    private ClienteProlog cliente(int intentos) {
        URI url = URI.create("http://localhost:" + prologFalso.getAddress().getPort() + "/preguntar");
        return new ClienteProlog(url, intentos, Duration.ofMillis(10), Duration.ofSeconds(5));
    }

    private static JsonNode pregunta(String json) throws Exception {
        return JSON.readTree(json);
    }

    @Test
    void enviaLaPreguntaConSnapshotYLeeLaRespuesta() throws Exception {
        RespuestaRazonador r = cliente(3).preguntar(
                pregunta("{\"pregunta\":\"quien_pudo_usar_tarjeta\",\"tarjeta\":\"LP-04\",\"hora\":\"01:39:47\"}"), SNAP);

        assertEquals("posible", r.resultado());
        assertEquals(List.of("bita-000002", "tarj-000009"), r.evidencia());
        assertEquals("pudieron usarla: [petrov]", r.razon());

        // Lo que recibió Prolog: la pregunta tal cual, más vista, snapshot y evidencia.
        JsonNode enviado = JSON.readTree(ultimoCuerpo.get());
        assertEquals("quien_pudo_usar_tarjeta", enviado.get("pregunta").asText());
        assertEquals("01:39:47", enviado.get("hora").asText());
        assertEquals("corregida", enviado.get("vista").asText());
        assertEquals(42, enviado.get("snapshot_version").asLong());
        assertEquals("tarj-000009", enviado.get("evidencia").get(0).get("id").asText());
    }

    @Test
    void laEvidenciaLaPoneJavaAunqueElInvestigadorMandeOtra() throws Exception {
        cliente(1).preguntar(pregunta("{\"pregunta\":\"donde_pudo_estar\",\"persona\":\"Irene\","
                + "\"hora\":\"02:20\",\"evidencia\":[],\"snapshot_version\":1}"), SNAP);

        JsonNode enviado = JSON.readTree(ultimoCuerpo.get());
        assertEquals(42, enviado.get("snapshot_version").asLong());
        assertEquals(1, enviado.get("evidencia").size());
    }

    @Test
    void reintentaSiPrologResponde503() throws Exception {
        respuestas.add(new Object[] {503, "{\"error\":\"ocupado\"}"});
        respuestas.add(new Object[] {503, "{\"error\":\"ocupado\"}"});

        RespuestaRazonador r = cliente(3).preguntar(pregunta("{\"pregunta\":\"quien_pudo_estar\"}"), SNAP);
        assertEquals("posible", r.resultado());
        assertEquals(3, peticiones.get(), "dos 503 y luego la respuesta buena");
    }

    @Test
    void noReintentaSiPrologResponde400() throws Exception {
        respuestas.add(new Object[] {400, "{\"error\":\"el cuerpo no es JSON\"}"});

        RazonadorException ex = assertThrows(RazonadorException.class,
                () -> cliente(3).preguntar(pregunta("{\"pregunta\":\"x\"}"), SNAP));
        assertFalse(ex.esReintentable());
        assertEquals(1, peticiones.get(), "un 400 no se reintenta");
    }

    @Test
    void siPrologEstaCaidoFallaComoReintentableTrasTodosLosIntentos() throws Exception {
        prologFalso.stop(0);   // nadie escucha en ese puerto

        RazonadorException ex = assertThrows(RazonadorException.class,
                () -> cliente(2).preguntar(pregunta("{\"pregunta\":\"x\"}"), SNAP));
        assertTrue(ex.esReintentable());
        assertTrue(ex.getMessage().contains("tras 2 intentos"));
    }

    @Test
    void rechazaUnaRespuestaHechaConLaEvidenciaDeEjemplo() throws Exception {
        respuestas.add(new Object[] {200, RESPUESTA_OK.replace("\"peticion\"", "\"ejemplo\"")});

        RazonadorException ex = assertThrows(RazonadorException.class,
                () -> cliente(1).preguntar(pregunta("{\"pregunta\":\"x\"}"), SNAP));
        assertFalse(ex.esReintentable());
    }

    @Test
    void rechazaUnResultadoQueNoEsDeLosTres() throws Exception {
        respuestas.add(new Object[] {200, RESPUESTA_OK.replace("\"posible\"", "\"tal_vez\"")});

        assertThrows(RazonadorException.class,
                () -> cliente(1).preguntar(pregunta("{\"pregunta\":\"x\"}"), SNAP));
    }

    @Test
    void rechazaUnaRespuestaSobreOtroSnapshot() throws Exception {
        respuestas.add(new Object[] {200, RESPUESTA_OK.replace("\"snapshot_version\":42", "\"snapshot_version\":41")});

        assertThrows(RazonadorException.class,
                () -> cliente(1).preguntar(pregunta("{\"pregunta\":\"x\"}"), SNAP));
    }
}