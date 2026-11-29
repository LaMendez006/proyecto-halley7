package halley.http;

import com.fasterxml.jackson.core.JsonProcessingException;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.node.ObjectNode;
import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpServer;
import halley.modelo.Lote;
import halley.modelo.ResultadoLote;
import halley.modelo.Snapshot;
import halley.persistencia.Almacen;
import halley.persistencia.AlmacenException;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.URI;
import java.net.URLDecoder;
import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;

/**
 * Servidor HTTP central de Halley-7.
 *
 * <p>Usa {@code com.sun.net.httpserver}, que viene incluido en el JDK: no
 * hace falta ninguna librería externa. Cada ruta ("contexto") se asocia a
 * un manejador:
 * <ul>
 *   <li>{@code GET /ping}: comprobar que el servidor está vivo.</li>
 *   <li>{@code POST /evidencia}: recibir eventos y problemas (Haskell, Julia).</li>
 *   <li>{@code GET /evidencia?vista=...&snapshot=...}: leer un snapshot
 *       (Prolog como respaldo, el informe de Julia).</li>
 * </ul>
 *
 * <p><b>Concurrencia (C4):</b> las peticiones las atiende un pool fijo de
 * hilos. Así varios investigadores pueden consultar al mismo tiempo sin
 * que uno espere a otro, y el número de hilos está acotado (el servidor
 * no se ahoga creando un hilo por petición).
 */
public final class ServidorHttp {

    /** Tamaño máximo aceptado para el cuerpo de una petición (10 MB). */
    private static final int MAX_CUERPO = 10 * 1024 * 1024;

    /** Lector/escritor JSON. Se comparte entre hilos: es seguro una vez configurado. */
    private static final ObjectMapper JSON = new ObjectMapper();

    private final HttpServer servidor;
    private final ExecutorService hilos;
    private final Almacen almacen;

    /**
     * Crea el servidor (todavía no lo arranca).
     *
     * @param puerto puerto TCP; con 0 el sistema elige uno libre (útil en pruebas)
     * @param cantidadHilos tamaño del pool de hilos
     * @param almacen dónde se guarda la evidencia (PostgreSQL en producción,
     *                uno falso en memoria en las pruebas)
     */
    public ServidorHttp(int puerto, int cantidadHilos, Almacen almacen) throws IOException {
        this.almacen = almacen;
        // El 0 del segundo argumento deja el tamaño de la cola de
        // conexiones pendientes en el valor por defecto del sistema.
        this.servidor = HttpServer.create(new InetSocketAddress(puerto), 0);
        this.hilos = Executors.newFixedThreadPool(cantidadHilos);
        this.servidor.setExecutor(hilos);

        // Rutas disponibles.
        servidor.createContext("/ping", this::ping);
        servidor.createContext("/evidencia", this::evidencia);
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
            responderError(ex, 405, "metodo no permitido; use GET");
            return;
        }
        responderJson(ex, 200, "{\"servicio\":\"java\",\"ok\":true}");
    }

    /**
     * /evidencia atiende dos métodos: POST para recibir y GET para leer.
     * Cualquier otro método responde 405.
     */
    private void evidencia(HttpExchange ex) throws IOException {
        switch (ex.getRequestMethod()) {
            case "POST" -> recibirEvidencia(ex);
            case "GET" -> leerEvidencia(ex);
            default -> responderError(ex, 405, "metodo no permitido; use GET o POST");
        }
    }

    /**
     * GET /evidencia?vista=original|corregida&snapshot=N
     * <ul>
     *   <li>{@code vista}: por defecto "corregida".</li>
     *   <li>{@code snapshot}: opcional. Sin él, el snapshot vigente; con él,
     *       la evidencia tal como estaba en ese eslabón de la cadena.</li>
     * </ul>
     * Responde {"snapshot_version":N,"vista":"...","cantidad":n,"evidencia":[...]}.
     */
    private void leerEvidencia(HttpExchange ex) throws IOException {
        Map<String, String> p = parametros(ex.getRequestURI());
        String vista = p.getOrDefault("vista", Snapshot.CORREGIDA);
        try {
            Snapshot.validarVista(vista);
            Snapshot snap = p.containsKey("snapshot")
                    ? almacen.snapshot(Long.parseLong(p.get("snapshot")), vista)
                    : almacen.snapshot(vista);

            ObjectNode cuerpo = JSON.createObjectNode();
            cuerpo.put("snapshot_version", snap.version());
            cuerpo.put("vista", snap.vista());
            cuerpo.put("cantidad", snap.cantidad());
            cuerpo.set("evidencia", JSON.readTree(snap.eventosJson()));
            responderJson(ex, 200, cuerpo.toString());
        } catch (NumberFormatException e) {
            responderError(ex, 400, "snapshot debe ser un número entero");
        } catch (IllegalArgumentException e) {
            responderError(ex, 400, e.getMessage());
        } catch (AlmacenException e) {
            responderError(ex, 503, e.getMessage());
        }
    }

    /**
     * POST /evidencia: recibe un lote {"eventos":[...], "problemas":[...]}
     * y lo guarda con su cadena de hashes. Respuestas:
     * <ul>
     *   <li>200: guardado. Trae cuántos registros eran nuevos y cuántos ya
     *       existían (un reintento no duplica nada).</li>
     *   <li>400: el JSON está mal o la base rechazó un dato. No sirve
     *       reintentar igual; hay que corregir el envío.</li>
     *   <li>503: la base no está disponible. El cliente debe reintentar.</li>
     * </ul>
     * Julia solo marca una lectura como confirmada si recibe 200.
     */
    private void recibirEvidencia(HttpExchange ex) throws IOException {
        // 1. Leer y convertir el JSON (errores de forma -> 400).
        Lote lote;
        try {
            lote = Lote.desdeJson(leerJson(ex));
        } catch (IllegalArgumentException | JsonProcessingException e) {
            responderError(ex, 400, e.getMessage());
            return;
        }

        // 2. Guardar (dato rechazado -> 400; base caída -> 503).
        try {
            ResultadoLote r = almacen.guardar(lote);
            ObjectNode cuerpo = JSON.createObjectNode();
            cuerpo.put("ok", true);
            cuerpo.put("eventos_nuevos", r.eventosNuevos());
            cuerpo.put("problemas_nuevos", r.problemasNuevos());
            cuerpo.put("ya_existian", r.yaExistian());
            cuerpo.put("ultimo_seq", r.ultimoSeqCadena());
            responderJson(ex, 200, cuerpo.toString());
        } catch (AlmacenException e) {
            // El detalle completo va al log del servidor; al cliente, el mensaje.
            System.err.println("POST /evidencia: " + e.getMessage());
            responderError(ex, e.esDatoInvalido() ? 400 : 503, e.getMessage());
        }
    }

    // ------------------------------------------------------------------
    // Utilidades
    // ------------------------------------------------------------------

    /**
     * Lee el cuerpo de la petición como JSON, con un límite de tamaño para
     * que un envío gigante no agote la memoria del servidor.
     */
    private static JsonNode leerJson(HttpExchange ex) throws IOException {
        try (InputStream in = ex.getRequestBody()) {
            byte[] datos = in.readNBytes(MAX_CUERPO + 1);
            if (datos.length > MAX_CUERPO) {
                throw new IllegalArgumentException("el cuerpo supera " + MAX_CUERPO + " bytes");
            }
            if (datos.length == 0) {
                throw new IllegalArgumentException("el cuerpo está vacío");
            }
            return JSON.readTree(datos);
        }
    }

    /**
     * Lee los parámetros de la URL (?vista=original&snapshot=3) en un mapa.
     * Si un parámetro se repite, vale el primero.
     */
    static Map<String, String> parametros(URI uri) {
        Map<String, String> mapa = new HashMap<>();
        String consulta = uri.getRawQuery();
        if (consulta == null || consulta.isEmpty()) {
            return mapa;
        }
        for (String par : consulta.split("&")) {
            int igual = par.indexOf('=');
            String clave = igual < 0 ? par : par.substring(0, igual);
            String valor = igual < 0 ? "" : par.substring(igual + 1);
            mapa.putIfAbsent(URLDecoder.decode(clave, StandardCharsets.UTF_8),
                             URLDecoder.decode(valor, StandardCharsets.UTF_8));
        }
        return mapa;
    }

    /**
     * Responde {"ok":false,"error":"..."}. Se arma con Jackson (y no
     * pegando textos) para que comillas o tildes del mensaje queden bien escapadas.
     */
    static void responderError(HttpExchange ex, int codigo, String mensaje) throws IOException {
        ObjectNode cuerpo = JSON.createObjectNode();
        cuerpo.put("ok", false);
        cuerpo.put("error", mensaje);
        responderJson(ex, codigo, cuerpo.toString());
    }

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