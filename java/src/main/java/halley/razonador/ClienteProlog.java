package halley.razonador;

import com.fasterxml.jackson.core.JsonProcessingException;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.node.ObjectNode;
import halley.modelo.Snapshot;

import java.io.IOException;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.time.Duration;
import java.util.ArrayList;
import java.util.List;
import java.util.Set;

/**
 * Cliente HTTP del servidor Prolog: {@code POST /preguntar}.
 * Sigue el contrato acordado con el Integrante 3 (docs/contrato_prolog.md).
 *
 * <p><b>Qué envía:</b> la pregunta tal como la escribió el investigador, más
 * {@code vista}, {@code snapshot_version} y {@code evidencia} (todos los
 * eventos del snapshot). Java no traduce alias ni horas: eso lo hace Prolog.
 *
 * <p><b>Reintentos:</b>
 * <ul>
 *   <li>Prolog no responde (conexión rechazada o tiempo agotado) o responde
 *       503: se reintenta con espera creciente (0,5 s, 1 s, 2 s...).</li>
 *   <li>Responde 400 o 500: NO se reintenta. Repetir la misma petición daría
 *       el mismo error; se informa sin inventar una respuesta.</li>
 * </ul>
 *
 * <p><b>Validación de la respuesta:</b> antes de aceptarla se comprueba que
 * el resultado sea uno de los tres permitidos, que Prolog haya usado la
 * evidencia de la PETICIÓN (no la de ejemplo) y que hable del mismo
 * snapshot. Si no, se rechaza: guardar una respuesta basada en otra
 * evidencia rompería la trazabilidad.
 *
 * <p>Es seguro entre hilos: HttpClient y ObjectMapper se pueden compartir,
 * y la clase no tiene estado que cambie.
 */
public final class ClienteProlog implements Razonador {

    /** Los únicos resultados válidos (los mismos del CHECK de la tabla respuestas). */
    private static final Set<String> RESULTADOS = Set.of("posible", "imposible", "no_se_puede_saber");

    private static final ObjectMapper JSON = new ObjectMapper();

    private final URI url;
    private final int intentos;
    private final Duration esperaInicial;
    private final Duration tiempoMaximo;
    private final HttpClient http;

    /**
     * @param url           dirección de /preguntar
     * @param intentos      cuántas veces probar en total (mínimo 1)
     * @param esperaInicial espera antes del 2.º intento; se duplica en cada uno
     * @param tiempoMaximo  cuánto esperar cada respuesta. Prolog corta a los
     *                      10 s, así que aquí se usa un poco más.
     */
    public ClienteProlog(URI url, int intentos, Duration esperaInicial, Duration tiempoMaximo) {
        this.url = url;
        this.intentos = Math.max(1, intentos);
        this.esperaInicial = esperaInicial;
        this.tiempoMaximo = tiempoMaximo;
        this.http = HttpClient.newBuilder().connectTimeout(Duration.ofSeconds(3)).build();
    }

    /**
     * Cliente con la configuración de config/halley.env:
     * puerto HALLEY_PROLOG_PORT (8082 por defecto), 4 intentos, espera
     * inicial de medio segundo y 15 s por respuesta.
     */
    public static ClienteProlog desdeEntorno() {
        String puerto = System.getenv("HALLEY_PROLOG_PORT");
        if (puerto == null || puerto.isBlank()) {
            puerto = "8082";
        }
        return new ClienteProlog(URI.create("http://localhost:" + puerto.trim() + "/preguntar"),
                4, Duration.ofMillis(500), Duration.ofSeconds(15));
    }

    @Override
    public RespuestaRazonador preguntar(JsonNode pregunta, Snapshot snapshot) throws RazonadorException {
        String cuerpo = armarPeticion(pregunta, snapshot);
        HttpRequest peticion = HttpRequest.newBuilder(url)
                .timeout(tiempoMaximo)
                .header("Content-Type", "application/json")
                .POST(HttpRequest.BodyPublishers.ofString(cuerpo))
                .build();

        Duration espera = esperaInicial;
        String ultimoError = "";
        for (int intento = 1; intento <= intentos; intento++) {
            try {
                HttpResponse<String> r = http.send(peticion, HttpResponse.BodyHandlers.ofString());
                int codigo = r.statusCode();
                if (codigo == 200) {
                    return leerRespuesta(r.body(), snapshot);
                }
                if (codigo != 503) {
                    // 400, 500 u otro: reintentar no lo arregla.
                    throw new RazonadorException("Prolog respondió " + codigo + ": " + r.body(), false, null);
                }
                ultimoError = "Prolog respondió 503: " + r.body();
            } catch (IOException e) {
                // Conexión rechazada, tiempo agotado...: Prolog no está disponible.
                // Algunas excepciones de conexión no traen mensaje: se usa su tipo.
                String detalle = e.getMessage() != null ? e.getMessage() : "sin conexión (" + e.getClass().getSimpleName() + ")";
                ultimoError = "Prolog no disponible: " + detalle;
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
                throw new RazonadorException("Consulta a Prolog interrumpida", true, e);
            }

            if (intento < intentos) {
                dormir(espera);
                espera = espera.multipliedBy(2);   // espera creciente
            }
        }
        throw new RazonadorException(ultimoError + " (tras " + intentos + " intentos)", true, null);
    }

    /**
     * La petición del contrato: la pregunta del investigador más vista,
     * snapshot_version y evidencia. Si el investigador mandó esos campos por
     * su cuenta, se reemplazan: la evidencia la decide Java, no quien pregunta.
     */
    static String armarPeticion(JsonNode pregunta, Snapshot snapshot) throws RazonadorException {
        if (pregunta == null || !pregunta.isObject()) {
            throw new RazonadorException("La pregunta debe ser un objeto JSON", false, null);
        }
        try {
            ObjectNode p = ((ObjectNode) pregunta).deepCopy();
            p.put("vista", snapshot.vista());
            p.put("snapshot_version", snapshot.version());
            p.set("evidencia", JSON.readTree(snapshot.eventosJson()));
            return JSON.writeValueAsString(p);
        } catch (JsonProcessingException e) {
            throw new RazonadorException("No se pudo armar la petición a Prolog: " + e.getOriginalMessage(), false, e);
        }
    }

    /** Valida la respuesta 200 de Prolog y la convierte en RespuestaRazonador. */
    static RespuestaRazonador leerRespuesta(String cuerpo, Snapshot snapshot) throws RazonadorException {
        JsonNode r;
        try {
            r = JSON.readTree(cuerpo);
        } catch (JsonProcessingException e) {
            throw new RazonadorException("Prolog respondió algo que no es JSON", false, e);
        }

        String resultado = r.path("resultado").asText("");
        if (!RESULTADOS.contains(resultado)) {
            throw new RazonadorException("Resultado no válido de Prolog: '" + resultado + "'", false, null);
        }
        String origen = r.path("origen_evidencia").asText("");
        if (!"peticion".equals(origen)) {
            throw new RazonadorException(
                    "Prolog no respondió con la evidencia enviada (origen_evidencia='" + origen + "')", false, null);
        }
        if (r.has("snapshot_version") && r.get("snapshot_version").asLong() != snapshot.version()) {
            throw new RazonadorException("Prolog respondió sobre otro snapshot: "
                    + r.get("snapshot_version").asLong() + " en vez de " + snapshot.version(), false, null);
        }

        List<String> ids = new ArrayList<>();
        for (JsonNode id : r.path("evidencia")) {
            ids.add(id.asText());
        }
        return new RespuestaRazonador(resultado, r.path("razon").asText(""), ids, cuerpo);
    }

    private static void dormir(Duration d) throws RazonadorException {
        try {
            Thread.sleep(d.toMillis());
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new RazonadorException("Consulta a Prolog interrumpida", true, e);
        }
    }
}