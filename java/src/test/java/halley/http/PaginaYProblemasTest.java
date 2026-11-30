package halley.http;

import halley.modelo.Lote;
import halley.modelo.RegistroConsulta;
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

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * Pruebas de la página web (GET /) y de GET /problemas, con un almacén
 * falso pequeño propio de esta clase (sin base de datos ni Prolog).
 */
class PaginaYProblemasTest {

    /** Almacén falso: solo sabe listar problemas, o fallar si se le programa. */
    static final class AlmacenFalso implements Almacen {
        AlmacenException fallo;

        @Override
        public ResultadoLote guardar(Lote lote) {
            return new ResultadoLote(0, 0, 0, 1);
        }

        @Override
        public Snapshot snapshot(String vista) {
            return snapshot(1, vista);
        }

        @Override
        public Snapshot snapshot(long version, String vista) {
            return new Snapshot(version, vista, 0, "[]");
        }

        @Override
        public long guardarConsulta(RegistroConsulta registro) {
            return 1;
        }

        @Override
        public String problemasJson() throws AlmacenException {
            if (fallo != null) {
                throw fallo;
            }
            return "[{\"id\":\"prob-tarjetas-006\",\"tipo\":\"duplicado\",\"evidencia\":[\"tarj-000005\"]}]";
        }
    }

    private ServidorHttp servidor;
    private AlmacenFalso almacen;
    private final HttpClient cliente = HttpClient.newHttpClient();

    @BeforeEach
    void arrancar() throws Exception {
        almacen = new AlmacenFalso();
        servidor = new ServidorHttp(0, 2, almacen, (pregunta, s) -> {
            throw new IllegalStateException("estas pruebas no preguntan a Prolog");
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
    void laRaizDevuelveLaPaginaHtml() throws Exception {
        HttpResponse<String> r = get("/");
        assertEquals(200, r.statusCode());
        assertTrue(r.headers().firstValue("Content-Type").orElse("").startsWith("text/html"));
        assertTrue(r.body().contains("<title>Halley-7"), "la página viene dentro del jar");
    }

    @Test
    void unaRutaQueNoExisteDa404() throws Exception {
        assertEquals(404, get("/no-existe").statusCode());
    }

    @Test
    void problemasDevuelveLaListaConSuCantidad() throws Exception {
        HttpResponse<String> r = get("/problemas");
        assertEquals(200, r.statusCode());
        assertEquals("{\"cantidad\":1,\"problemas\":[{\"id\":\"prob-tarjetas-006\",\"tipo\":\"duplicado\","
                + "\"evidencia\":[\"tarj-000005\"]}]}", r.body());
    }

    @Test
    void problemasConBaseCaidaDa503() throws Exception {
        almacen.fallo = new AlmacenException("Base de datos no disponible", false, null);
        assertEquals(503, get("/problemas").statusCode());
    }
}
