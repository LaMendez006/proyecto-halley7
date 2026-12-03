package halley.http;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import halley.modelo.ConsultaGuardada;
import halley.modelo.Lote;
import halley.modelo.RegistroConsulta;
import halley.modelo.ResultadoLote;
import halley.modelo.Snapshot;
import halley.persistencia.Almacen;
import halley.razonador.RespuestaRazonador;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.util.List;
import java.util.Optional;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * GET /consultas, /consultas/{id} y /consultas/{id}/reconstruir, con un
 * almacén y un razonador falsos (sin base ni Prolog).
 */
class ConsultasHttpTest {

    private static final ObjectMapper JSON = new ObjectMapper();

    /** La respuesta que dio Prolog "entonces" (las llaves en otro orden, como las deja JSONB). */
    private static final ConsultaGuardada GUARDADA = new ConsultaGuardada("cons-1", "ana",
            "{\"pregunta\":\"quien_pudo_usar_tarjeta\",\"tarjeta\":\"LP-04\",\"hora\":\"01:39:47\"}",
            42, "corregida", "2026-11-30T12:00:00Z",
            "{\"razon\":\"r\",\"evidencia\":[\"tarj-000009\"],\"resultado\":\"posible\",\"snapshot_version\":42}");

    /** Almacén falso con UNA consulta guardada. */
    static final class AlmacenFalso implements Almacen {
        long versionPedida = -1;

        @Override
        public ResultadoLote guardar(Lote lote) {
            return new ResultadoLote(0, 0, 0, 1);
        }

        @Override
        public Snapshot snapshot(String vista) {
            return snapshot(99, vista);
        }

        @Override
        public Snapshot snapshot(long version, String vista) {
            versionPedida = version;
            return new Snapshot(version, vista, 0, "[]");
        }

        @Override
        public long guardarConsulta(RegistroConsulta registro) {
            return 1;
        }

        @Override
        public List<ConsultaGuardada> consultas() {
            return List.of(GUARDADA);
        }

        @Override
        public Optional<ConsultaGuardada> consulta(String id) {
            return id.equals(GUARDADA.id()) ? Optional.of(GUARDADA) : Optional.empty();
        }
    }

    private ServidorHttp servidor;
    private AlmacenFalso almacen;
    /** Lo que responde el razonador falso hoy (las pruebas lo cambian). */
    private volatile String respuestaDeHoy =
            "{\"resultado\":\"posible\",\"razon\":\"r\",\"evidencia\":[\"tarj-000009\"],\"snapshot_version\":42}";
    private final HttpClient cliente = HttpClient.newHttpClient();

    @BeforeEach
    void arrancar() throws Exception {
        almacen = new AlmacenFalso();
        servidor = new ServidorHttp(0, 2, almacen, (JsonNode pregunta, Snapshot s) -> {
            try {
                JsonNode r = JSON.readTree(respuestaDeHoy);
                return new RespuestaRazonador(r.get("resultado").asText(), r.get("razon").asText(),
                        List.of("tarj-000009"), respuestaDeHoy);
            } catch (Exception e) {
                throw new IllegalStateException(e);
            }
        });
        servidor.iniciar();
    }

    @AfterEach
    void detener() {
        servidor.detener();
    }

    private HttpResponse<String> get(String ruta) throws Exception {
        return cliente.send(HttpRequest.newBuilder(URI.create("http://localhost:" + servidor.puerto() + ruta)).GET().build(),
                HttpResponse.BodyHandlers.ofString());
    }

    @Test
    void listaLasConsultasConSuRespuesta() throws Exception {
        HttpResponse<String> r = get("/consultas");
        assertEquals(200, r.statusCode());
        JsonNode d = JSON.readTree(r.body());
        assertEquals(1, d.get("cantidad").asInt());
        JsonNode c = d.get("consultas").get(0);
        assertEquals("cons-1", c.get("id").asText());
        assertEquals("LP-04", c.get("pregunta").get("tarjeta").asText(), "la pregunta va como objeto");
        assertEquals("posible", c.get("respuesta").get("resultado").asText(), "como la lee el informe de Julia");
    }

    @Test
    void leeUnaConsultaOResponde404() throws Exception {
        assertEquals(200, get("/consultas/cons-1").statusCode());
        assertEquals(404, get("/consultas/cons-nada").statusCode());
    }

    @Test
    void reconstruyeSobreElMismoSnapshotYDiceQueEsIdentica() throws Exception {
        HttpResponse<String> r = get("/consultas/cons-1/reconstruir");
        assertEquals(200, r.statusCode());
        JsonNode d = JSON.readTree(r.body());
        assertTrue(d.get("identica").asBoolean(), "mismo JSON aunque las llaves estén en otro orden");
        assertEquals(42, almacen.versionPedida, "se usó el snapshot guardado, no el vigente (99)");
    }

    @Test
    void siLaRespuestaDeHoyEsDistintaLoDice() throws Exception {
        respuestaDeHoy = "{\"resultado\":\"imposible\",\"razon\":\"otra\",\"evidencia\":[\"tarj-000009\"],\"snapshot_version\":42}";
        JsonNode d = JSON.readTree(get("/consultas/cons-1/reconstruir").body());
        assertFalse(d.get("identica").asBoolean());
        assertEquals("posible", d.get("guardada").get("resultado").asText());
        assertEquals("imposible", d.get("reconstruida").get("resultado").asText());
    }

    @Test
    void reconstruirUnaConsultaQueNoExisteDa404() throws Exception {
        assertEquals(404, get("/consultas/cons-nada/reconstruir").statusCode());
    }
}
