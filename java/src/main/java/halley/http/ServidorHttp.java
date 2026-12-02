package halley.http;

import halley.modelo.ResultadoCorreccion;

import com.fasterxml.jackson.core.JsonProcessingException;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.node.ArrayNode;
import com.fasterxml.jackson.databind.node.ObjectNode;
import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpServer;
import halley.consultas.Reconstruccion;
import halley.consultas.ResultadoConsulta;
import halley.alertas.Vigilante;
import halley.consultas.ServicioConsultas;
import halley.custodia.ResultadoVerificacion;
import halley.modelo.ConsultaGuardada;
import halley.modelo.Correccion;
import halley.modelo.Lote;
import halley.modelo.ResultadoLote;
import halley.modelo.Snapshot;
import halley.persistencia.Almacen;
import halley.persistencia.AlmacenException;
import halley.razonador.Razonador;
import halley.razonador.RazonadorException;

import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.URI;
import java.net.URLDecoder;
import java.nio.charset.StandardCharsets;
import java.time.Duration;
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
 *   <li>{@code POST /consultas}: un investigador hace una pregunta; Java
 *       toma el snapshot, le pregunta a Prolog y guarda la respuesta.</li>
 *   <li>{@code GET /integridad}: verificar la cadena de hashes.</li>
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
    private final ServicioConsultas consultas;
    private final Vigilante vigilante;

    /**
     * Crea el servidor (todavía no lo arranca).
     *
     * @param puerto puerto TCP; con 0 el sistema elige uno libre (útil en pruebas)
     * @param cantidadHilos tamaño del pool de hilos
     * @param almacen dónde se guarda la evidencia (PostgreSQL en producción,
     *                uno falso en memoria en las pruebas)
     * @param razonador quien responde las preguntas (Prolog en producción,
     *                  uno falso en las pruebas)
     */
    public ServidorHttp(int puerto, int cantidadHilos, Almacen almacen, Razonador razonador) throws IOException {
        this.almacen = almacen;
        this.consultas = new ServicioConsultas(almacen, razonador);
        this.vigilante = new Vigilante(almacen, razonador, this.consultas, Duration.ofMillis(500));
        // El 0 del segundo argumento deja el tamaño de la cola de
        // conexiones pendientes en el valor por defecto del sistema.
        this.servidor = HttpServer.create(new InetSocketAddress(puerto), 0);
        this.hilos = Executors.newFixedThreadPool(cantidadHilos);
        this.servidor.setExecutor(hilos);

        // Rutas disponibles.
        servidor.createContext("/ping", this::ping);
        servidor.createContext("/evidencia", this::evidencia);
        servidor.createContext("/consultas", this::consultas);
        servidor.createContext("/integridad", this::integridad);
                servidor.createContext("/correcciones", this::correcciones);
                servidor.createContext("/problemas", this::problemas);
                servidor.createContext("/alertas", this::alertas);
                servidor.createContext("/", this::pagina);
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
        vigilante.detener();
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
            if (r.eventosNuevos() + r.problemasNuevos() > 0) {
                vigilante.evidenciaNueva();   // revisa las preguntas vigiladas, sin hacer esperar a quien envió
            }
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

    /**
     * POST /consultas: un investigador hace una pregunta.
     * <pre>
     * {"investigador":"ana", "vista":"corregida",
     *  "pregunta":{"pregunta":"quien_pudo_estar","modulo":"ALM","desde":"01:50","hasta":"02:00"}}
     * </pre>
     * {@code vista} es opcional (por defecto "corregida"). Respuestas:
     * <ul>
     *   <li>200: {"consulta_id":..., "snapshot_version":N, "vista":..., "respuesta":{lo que dijo Prolog}}</li>
     *   <li>400: falta el investigador, la pregunta no es un objeto o la vista no es válida.</li>
     *   <li>502: Prolog respondió algo que Java no acepta (resultado inválido,
     *       evidencia de ejemplo, otro snapshot o evidencia inexistente).</li>
     *   <li>503: Prolog o la base no están disponibles. Se puede reintentar.</li>
     * </ul>
     * Nunca se inventa una respuesta: si algo falla, no se guarda nada.
     *
     * <p>También, para leer lo guardado:
     * <ul>
     *   <li>GET /consultas: todas las consultas con su respuesta (la página y el informe de Julia).</li>
     *   <li>GET /consultas/{id}: una consulta.</li>
     *   <li>GET /consultas/{id}/reconstruir: la vuelve a hacer sobre su mismo snapshot y
     *       dice si la respuesta es idéntica (criterio 10).</li>
     * </ul>
     */
    private void consultas(HttpExchange ex) throws IOException {
        // /consultas, /consultas/{id} o /consultas/{id}/reconstruir
        String[] partes = ex.getRequestURI().getPath().replaceAll("/+$", "").split("/");
        String metodo = ex.getRequestMethod();
        if (partes.length == 2) {
            switch (metodo) {
                case "POST" -> preguntar(ex);
                case "GET" -> listarConsultas(ex);
                default -> responderError(ex, 405, "metodo no permitido; use GET o POST");
            }
        } else if (!"GET".equals(metodo)) {
            responderError(ex, 405, "metodo no permitido; use GET");
        } else if (partes.length == 3) {
            leerConsulta(ex, partes[2]);
        } else if (partes.length == 4 && partes[3].equals("reconstruir")) {
            reconstruir(ex, partes[2]);
        } else {
            responderError(ex, 404, "no existe " + ex.getRequestURI().getPath());
        }
    }

    /** POST /consultas: la pregunta de un investigador (ver el comentario de consultas()). */
    private void preguntar(HttpExchange ex) throws IOException {
        try {
            JsonNode cuerpo = leerJson(ex);
            if (!cuerpo.isObject()) {
                throw new IllegalArgumentException("se esperaba un objeto JSON con 'investigador' y 'pregunta'");
            }
            String investigador = cuerpo.path("investigador").asText("");
            String vista = cuerpo.path("vista").asText(Snapshot.CORREGIDA);
            ResultadoConsulta r = consultas.consultar(investigador, vista, cuerpo.get("pregunta"));
            vigilante.recordar(investigador.trim(), vista, cuerpo.get("pregunta"), r);

            ObjectNode respuesta = JSON.createObjectNode();
            respuesta.put("consulta_id", r.consultaId());
            respuesta.put("investigador", investigador.trim());
            respuesta.put("snapshot_version", r.snapshotVersion());
            respuesta.put("vista", r.vista());
            respuesta.set("respuesta", JSON.readTree(r.respuesta().contenidoJson()));
            responderJson(ex, 200, respuesta.toString());
        } catch (IllegalArgumentException | JsonProcessingException e) {
            responderError(ex, 400, e.getMessage());
        } catch (RazonadorException e) {
            System.err.println("POST /consultas: " + e.getMessage());
            responderError(ex, e.esReintentable() ? 503 : 502, e.getMessage());
        } catch (AlmacenException e) {
            System.err.println("POST /consultas: " + e.getMessage());
            // Dato rechazado = Prolog citó algo que la base no acepta (502);
            // si no, la base no está disponible (503).
            responderError(ex, e.esDatoInvalido() ? 502 : 503, e.getMessage());
        }
    }

    /** GET /consultas -> {"cantidad":n,"consultas":[...]} */
    private void listarConsultas(HttpExchange ex) throws IOException {
        try {
            ArrayNode lista = JSON.createArrayNode();
            for (ConsultaGuardada c : almacen.consultas()) {
                lista.add(aJson(c));
            }
            ObjectNode cuerpo = JSON.createObjectNode();
            cuerpo.put("cantidad", lista.size());
            cuerpo.set("consultas", lista);
            responderJson(ex, 200, cuerpo.toString());
        } catch (AlmacenException e) {
            responderError(ex, 503, e.getMessage());
        }
    }

    /** GET /consultas/{id} */
    private void leerConsulta(HttpExchange ex, String id) throws IOException {
        try {
            var c = almacen.consulta(id);
            if (c.isEmpty()) {
                responderError(ex, 404, "no existe la consulta " + id);
                return;
            }
            responderJson(ex, 200, aJson(c.get()).toString());
        } catch (AlmacenException e) {
            responderError(ex, 503, e.getMessage());
        }
    }

    /**
     * GET /consultas/{id}/reconstruir: vuelve a hacer la pregunta sobre el
     * snapshot guardado y la compara con la respuesta de entonces.
     * Responde {"consulta_id", "snapshot_version", "vista", "identica", "guardada", "reconstruida"}.
     */
    private void reconstruir(HttpExchange ex, String id) throws IOException {
        try {
            Reconstruccion r = consultas.reconstruir(id);
            ObjectNode cuerpo = JSON.createObjectNode();
            cuerpo.put("consulta_id", r.consulta().id());
            cuerpo.put("snapshot_version", r.consulta().snapshotVersion());
            cuerpo.put("vista", r.consulta().vista());
            cuerpo.put("identica", r.identica());
            cuerpo.set("guardada", JSON.readTree(r.consulta().respuestaJson()));
            cuerpo.set("reconstruida", JSON.readTree(r.reconstruidaJson()));
            responderJson(ex, 200, cuerpo.toString());
        } catch (IllegalArgumentException e) {
            responderError(ex, 404, e.getMessage());
        } catch (RazonadorException e) {
            responderError(ex, e.esReintentable() ? 503 : 502, e.getMessage());
        } catch (AlmacenException e) {
            responderError(ex, 503, e.getMessage());
        }
    }

    /** Una consulta guardada como JSON: la pregunta y la respuesta van como objetos. */
    private static ObjectNode aJson(ConsultaGuardada c) throws JsonProcessingException {
        ObjectNode o = JSON.createObjectNode();
        o.put("id", c.id());
        o.put("investigador", c.investigador());
        o.set("pregunta", JSON.readTree(c.preguntaJson()));
        o.put("snapshot_version", c.snapshotVersion());
        o.put("vista", c.vista());
        o.put("creado_en", c.creadoEn());
        o.set("respuesta", JSON.readTree(c.respuestaJson()));
        return o;
    }

    /**
     * POST /correcciones: una agencia corrige un campo de un registro.
     * <pre>
     * {"evidencia_id":"tarj-000004", "campo":"ts_utc", "valor_nuevo":"2041-06-14T01:17:33Z",
     *  "motivo":"reloj del lector P4 adelantado 3 minutos", "autor":"agencia-chile"}
     * </pre>
     * La evidencia original no se toca: la corrección queda como una versión
     * nueva, con su eslabón, y la vista corregida la aplica. Respuestas:
     * <ul>
     *   <li>200: {"ok":true,"correccion_id":...,"evidencia_id":...,"version":n,"ultimo_seq":N}</li>
     *   <li>400: falta un dato, el campo no se puede corregir, el valor no es
     *       válido, o el registro o la referencia no existen.</li>
     *   <li>503: la base no está disponible.</li>
     * </ul>
     */
    private void correcciones(HttpExchange ex) throws IOException {
        if (!"POST".equals(ex.getRequestMethod())) {
            responderError(ex, 405, "metodo no permitido; use POST");
            return;
        }
        try {
            Correccion c = Correccion.desdeJson(leerJson(ex));
            ResultadoCorreccion r = almacen.corregir(c);
            vigilante.evidenciaNueva();

            ObjectNode cuerpo = JSON.createObjectNode();
            cuerpo.put("ok", true);
            cuerpo.put("correccion_id", r.correccionId());
            cuerpo.put("evidencia_id", r.evidenciaId());
            cuerpo.put("version", r.version());
            cuerpo.put("ultimo_seq", r.seq());
            responderJson(ex, 200, cuerpo.toString());
        } catch (IllegalArgumentException | JsonProcessingException e) {
            responderError(ex, 400, e.getMessage());
        } catch (AlmacenException e) {
            System.err.println("POST /correcciones: " + e.getMessage());
            responderError(ex, e.esDatoInvalido() ? 400 : 503, e.getMessage());
        }
    }
    /**
     * GET /integridad: recalcula la cadena de hashes.
     * Responde 200 con {"ok":true,...} si todo cuadra, o 200 con
     * {"ok":false,"roto":{...}} indicando el primer registro alterado.
     * (La verificación SÍ se pudo hacer; lo que falló es la evidencia.)
     * Responde 503 si la base no está disponible.
     */
    private void integridad(HttpExchange ex) throws IOException {
        if (!"GET".equals(ex.getRequestMethod())) {
            responderError(ex, 405, "metodo no permitido; use GET");
            return;
        }
        try {
            responderJson(ex, 200, aJson(almacen.verificar()).toString());
        } catch (AlmacenException e) {
            responderError(ex, 503, e.getMessage());
        }
    }

    /** Convierte el resultado de la verificación al JSON de respuesta. */
    public static ObjectNode aJson(ResultadoVerificacion r) {
        ObjectNode cuerpo = JSON.createObjectNode();
        cuerpo.put("ok", r.ok());
        cuerpo.put("eslabones_revisados", r.revisados());
        cuerpo.put("ultimo_hash_valido", r.ultimoHash());
        if (!r.ok()) {
            ObjectNode roto = cuerpo.putObject("roto");
            roto.put("seq", r.seqRoto());          // null si es un registro sin eslabón
            roto.put("tabla", r.tabla());
            roto.put("registro_id", r.registroId());
            roto.put("motivo", r.motivo());
        }
        return cuerpo;
    }

    /**
     * GET /problemas: los problemas de las fuentes, cada uno con su evidencia.
     * Responde {"cantidad":n,"problemas":[...]}.
     */
    private void problemas(HttpExchange ex) throws IOException {
        if (!"GET".equals(ex.getRequestMethod())) {
            responderError(ex, 405, "metodo no permitido; use GET");
            return;
        }
        try {
            JsonNode lista = JSON.readTree(almacen.problemasJson());
            ObjectNode cuerpo = JSON.createObjectNode();
            cuerpo.put("cantidad", lista.size());
            cuerpo.set("problemas", lista);
            responderJson(ex, 200, cuerpo.toString());
        } catch (AlmacenException e) {
            responderError(ex, 503, e.getMessage());
        }
    }

    /**
     * GET /: la página de los investigadores (src/main/resources/web/index.html,
     * empaquetada dentro de halley.jar). Este contexto atiende también toda
     * ruta que no sea de otro manejador; esas responden 404.
     */
    private void pagina(HttpExchange ex) throws IOException {
        String ruta = ex.getRequestURI().getPath();
        if (!ruta.equals("/") && !ruta.equals("/index.html")) {
            responderError(ex, 404, "no existe " + ruta);
            return;
        }
        if (!"GET".equals(ex.getRequestMethod())) {
            responderError(ex, 405, "metodo no permitido; use GET");
            return;
        }
        try (InputStream in = ServidorHttp.class.getResourceAsStream("/web/index.html")) {
            if (in == null) {
                responderError(ex, 500, "falta web/index.html dentro del jar");
                return;
            }
            byte[] html = in.readAllBytes();
            ex.getResponseHeaders().set("Content-Type", "text/html; charset=utf-8");
            ex.sendResponseHeaders(200, html.length);
            try (OutputStream out = ex.getResponseBody()) {
                out.write(html);
            }
        }
    }

    /**
     * GET /alertas?investigador=ana: canal SSE (Server-Sent Events) con las
     * alertas de ESE investigador. La página lo abre con EventSource y queda
     * escuchando; el servidor le escribe un evento cada vez que la evidencia
     * nueva cambia la respuesta a una de sus preguntas.
     *
     * <p>La conexión queda abierta después de que este método termina: el
     * hilo HTTP se libera y el vigilante escribe en ella cuando hace falta.
     */
    private void alertas(HttpExchange ex) throws IOException {
        if (!"GET".equals(ex.getRequestMethod())) {
            responderError(ex, 405, "metodo no permitido; use GET");
            return;
        }
        String investigador = parametros(ex.getRequestURI()).getOrDefault("investigador", "").trim();
        if (investigador.isEmpty()) {
            responderError(ex, 400, "falta ?investigador=...");
            return;
        }
        ex.getResponseHeaders().set("Content-Type", "text/event-stream; charset=utf-8");
        ex.getResponseHeaders().set("Cache-Control", "no-cache");
        ex.sendResponseHeaders(200, 0);   // 0 = largo desconocido: la respuesta sigue abierta
        OutputStream out = ex.getResponseBody();

        vigilante.suscribir(investigador, (evento, json) -> {
            // Formato SSE: "event: nombre\ndata: json\n\n"; un latido es un comentario ":\n\n".
            String texto = evento == null ? ":\n\n" : "event: " + evento + "\ndata: " + json + "\n\n";
            synchronized (out) {
                try {
                    out.write(texto.getBytes(StandardCharsets.UTF_8));
                    out.flush();
                    return true;
                } catch (IOException e) {
                    ex.close();   // la página se cerró: se libera la conexión
                    return false;
                }
            }
        });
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