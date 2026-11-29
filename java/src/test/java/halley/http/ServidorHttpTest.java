package halley.http;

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
 * Pruebas del servidor HTTP: se levanta un servidor real en un puerto libre
 * (puerto 0) y se le hacen peticiones con el cliente HTTP del JDK.
 */
class ServidorHttpTest {

    private ServidorHttp servidor;
    private final HttpClient cliente = HttpClient.newHttpClient();

    @BeforeEach
    void arrancar() throws Exception {
        servidor = new ServidorHttp(0, 2);   // puerto 0: el sistema elige uno libre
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
        HttpResponse<String> r = cliente.send(
                HttpRequest.newBuilder(url("/ping")).POST(HttpRequest.BodyPublishers.noBody()).build(),
                HttpResponse.BodyHandlers.ofString());

        assertEquals(405, r.statusCode());
    }
}
