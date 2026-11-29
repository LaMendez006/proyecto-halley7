package halley.http;

import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpServer;

import java.io.IOException;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;

/**
 * Servidor HTTP central de Halley-7.
 *
 * <p>Usa {@code com.sun.net.httpserver}, que viene incluido en el JDK: no
 * hace falta ninguna librería externa. Cada ruta ("contexto") se asocia a
 * un manejador; por ahora solo existe {@code GET /ping}. En los siguientes
 * commits se agregan /evidencia, /integridad, /correcciones, etc.
 *
 * <p><b>Concurrencia (C4):</b> las peticiones las atiende un pool fijo de
 * hilos. Así varios investigadores pueden consultar al mismo tiempo sin
 * que uno espere a otro, y el número de hilos está acotado (el servidor
 * no se ahoga creando un hilo por petición).
 */
public final class ServidorHttp {

    private final HttpServer servidor;
    private final ExecutorService hilos;

    /**
     * Crea el servidor (todavía no lo arranca).
     *
     * @param puerto puerto TCP; con 0 el sistema elige uno libre (útil en pruebas)
     * @param cantidadHilos tamaño del pool de hilos
     */
    public ServidorHttp(int puerto, int cantidadHilos) throws IOException {
        // El 0 del segundo argumento deja el tamaño de la cola de
        // conexiones pendientes en el valor por defecto del sistema.
        this.servidor = HttpServer.create(new InetSocketAddress(puerto), 0);
        this.hilos = Executors.newFixedThreadPool(cantidadHilos);
        this.servidor.setExecutor(hilos);

        // Rutas disponibles.
        servidor.createContext("/ping", this::ping);
    }

    /** Empieza a aceptar peticiones. */
    public void iniciar() {
        servidor.start();
    }

    /**
     * Detiene el servidor de forma ordenada: espera hasta 2 segundos a que
     * terminen las peticiones en curso y luego apaga el pool de hilos.
     */
    public void detener() {
        servidor.stop(2);
        hilos.shutdown();
        try {
            if (!hilos.awaitTermination(5, TimeUnit.SECONDS)) {
                hilos.shutdownNow();
            }
        } catch (InterruptedException e) {
            hilos.shutdownNow();
            Thread.currentThread().interrupt();   // conservar la señal de interrupción
        }
    }

    /** Puerto real en el que escucha (importa cuando se creó con puerto 0). */
    public int puerto() {
        return servidor.getAddress().getPort();
    }

    // ------------------------------------------------------------------
    // Manejadores
    // ------------------------------------------------------------------

    /**
     * GET /ping -> {"servicio":"java","ok":true}
     * Lo usan run.sh (para saber cuándo Java ya arrancó) y el programa
     * Haskell de prueba de comunicación.
     */
    private void ping(HttpExchange ex) throws IOException {
        if (!"GET".equals(ex.getRequestMethod())) {
            responderJson(ex, 405, "{\"error\":\"metodo no permitido\"}");
            return;
        }
        responderJson(ex, 200, "{\"servicio\":\"java\",\"ok\":true}");
    }

    // ------------------------------------------------------------------
    // Utilidades
    // ------------------------------------------------------------------

    /**
     * Envía una respuesta JSON con el código HTTP indicado.
     * Es estático y no toca estado compartido, así que es seguro llamarlo
     * desde varios hilos a la vez.
     */
    static void responderJson(HttpExchange ex, int codigo, String json) throws IOException {
        byte[] cuerpo = json.getBytes(StandardCharsets.UTF_8);
        ex.getResponseHeaders().set("Content-Type", "application/json; charset=utf-8");
        ex.sendResponseHeaders(codigo, cuerpo.length);
        // try-with-resources cierra el flujo aunque ocurra un error;
        // cerrar el flujo es lo que da por terminada la respuesta.
        try (OutputStream out = ex.getResponseBody()) {
            out.write(cuerpo);
        }
    }
}