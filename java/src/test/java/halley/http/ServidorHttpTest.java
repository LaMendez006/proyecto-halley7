package halley.http;

import halley.modelo.Lote;
import halley.modelo.ResultadoLote;
import halley.modelo.Snapshot;
import halley.persistencia.Almacen;
import halley.persistencia.AlmacenException;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * Pruebas del servidor HTTP: se levanta un servidor real en un puerto libre
 * (puerto 0) y se le hacen peticiones con el cliente HTTP del JDK.
 *
 * <p>No usan PostgreSQL: el servidor recibe un ALMACÉN FALSO que guarda en
 * una lista y que se puede programar para fallar. Esto es posible porque
 * el servidor depende de la interfaz Almacen, no de AlmacenPostgres.
 */
class ServidorHttpTest {

    /** Almacén falso: recuerda los lotes y puede simular errores. */
    static final class AlmacenFalso implements Almacen {
        final List<Lote> recibidos = Collections.synchronizedList(new ArrayList<>());
        AlmacenException fallo;   // si no es null, guardar() lo lanza

        @Override
        public ResultadoLote guardar(Lote lote) throws AlmacenException {
            if (fallo != null) {
                throw fallo;
            }
            recibidos.add(lote);
            return new ResultadoLote(lote.eventos().size(), lote.problemas().size(), 0, 42);
        }

        /** Snapshot fijo de un evento, con la vista que se pidió. */
        @Override
        public Snapshot snapshot(String vista) throws AlmacenException {
            return snapshot(7, vista);
        }

        @Override
        public Snapshot snapshot(long version, String vista) throws AlmacenException {
            if (fallo != null) {
                throw fallo;
            }
            return new Snapshot(version, vista, 1, "[{\"id\":\"radi-000004\"}]");
        }
    }

    private static final String EVENTO_OK = """
            {"eventos":[{"id":"radi-000004","fuente":"radio","tipo":"mensaje_radio",
              "persona_id":"petrov","ts_utc":"2041-06-14T01:47:00Z","estado":"valido",
              "datos":{"texto":"Se fue la luz. Otra vez."},
              "crudo":"[01:47] Petrov: Se fue la luz. Otra vez."}]}
            """;

    private ServidorHttp servidor;
    private AlmacenFalso almacen;
    private final HttpClient cliente = HttpClient.newHttpClient();

    @BeforeEach
    void arrancar() throws Exception {
        almacen = new AlmacenFalso();
        servidor = new ServidorHttp(0, 2, almacen);   // puerto 0: el sistema elige uno libre
        servidor.iniciar();
    }

    @AfterEach
    void detener() {
        servidor.detener();
    }

    /** Arma la URL completa de una ruta del servidor de prueba. */
    private URI url(String ruta) {
        return URI.create("http://localhost:" + servidor.puerto() + ruta);
    }

    private HttpResponse<String> post(String ruta, String cuerpo) throws Exception {
        return cliente.send(
                HttpRequest.newBuilder(url(ruta))
                        .header("Content-Type", "application/json")
                        .POST(HttpRequest.BodyPublishers.ofString(cuerpo))
                        .build(),
                HttpResponse.BodyHandlers.ofString());
    }

    // ------------------------------------------------------------------
    // GET /ping
    // ------------------------------------------------------------------

    @Test
    void pingRespondeOkEnJson() throws Exception {
        HttpResponse<String> r = cliente.send(
                HttpRequest.newBuilder(url("/ping")).GET().build(),
                HttpResponse.BodyHandlers.ofString());

        assertEquals(200, r.statusCode());
        assertEquals("{\"servicio\":\"java\",\"ok\":true}", r.body());
        assertTrue(r.headers().firstValue("Content-Type").orElse("").startsWith("application/json"));
    }

    @Test
    void pingRechazaPost() throws Exception {
        assertEquals(405, post("/ping", "").statusCode());
    }

    // ------------------------------------------------------------------
    // POST /evidencia
    // ------------------------------------------------------------------

    @Test
    void evidenciaValidaSeGuardaYRespondeElResumen() throws Exception {
        HttpResponse<String> r = post("/evidencia", EVENTO_OK);

        assertEquals(200, r.statusCode());
        assertEquals("{\"ok\":true,\"eventos_nuevos\":1,\"problemas_nuevos\":0,\"ya_existian\":0,\"ultimo_seq\":42}",
                r.body());
        assertEquals(1, almacen.recibidos.size());
        assertEquals("petrov", almacen.recibidos.get(0).eventos().get(0).personaId());
    }

    @Test
    void jsonMalFormadoDa400() throws Exception {
        HttpResponse<String> r = post("/evidencia", "{esto no es json");
        assertEquals(400, r.statusCode());
        assertTrue(r.body().startsWith("{\"ok\":false,\"error\":"));
        assertTrue(almacen.recibidos.isEmpty());
    }

    @Test
    void faltaUnCampoDa400ConElMotivo() throws Exception {
        HttpResponse<String> r = post("/evidencia",
                "{\"eventos\":[{\"id\":\"x\",\"fuente\":\"radio\",\"tipo\":\"mensaje_radio\",\"estado\":\"valido\"}]}");
        assertEquals(400, r.statusCode());
        assertTrue(r.body().contains("eventos[0]: falta 'crudo'"));
    }

    @Test
    void datoRechazadoPorLaBaseDa400() throws Exception {
        almacen.fallo = new AlmacenException("Dato rechazado por la base: tipo inválido", true, null);
        assertEquals(400, post("/evidencia", EVENTO_OK).statusCode());
    }

    @Test
    void baseCaidaDa503ParaQueElClienteReintente() throws Exception {
        almacen.fallo = new AlmacenException("Base de datos no disponible", false, null);
        assertEquals(503, post("/evidencia", EVENTO_OK).statusCode());
    }

    @Test
    void evidenciaRechazaGet() throws Exception {
        HttpResponse<String> r = cliente.send(
                HttpRequest.newBuilder(url("/evidencia")).GET().build(),
                HttpResponse.BodyHandlers.ofString());
        assertEquals(405, r.statusCode());
    }
}
