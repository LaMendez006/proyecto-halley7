package halley.alertas;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.node.ArrayNode;
import com.fasterxml.jackson.databind.node.ObjectNode;
import halley.consultas.ResultadoConsulta;
import halley.consultas.ServicioConsultas;
import halley.modelo.Snapshot;
import halley.persistencia.Almacen;
import halley.persistencia.AlmacenException;
import halley.razonador.Razonador;
import halley.razonador.RazonadorException;
import halley.razonador.RespuestaRazonador;

import java.time.Duration;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeSet;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;

/**
 * Avisa a cada investigador cuando llega evidencia que CAMBIA la respuesta
 * a una de sus preguntas (C3 y criterio 2).
 *
 * <p>Cómo funciona:
 * <ol>
 *   <li>Cada pregunta respondida queda "vigilada" para su investigador
 *       (las últimas {@value #MAX_POR_INVESTIGADOR}).</li>
 *   <li>Cuando entra evidencia nueva o una corrección, el vigilante vuelve a
 *       hacer las preguntas vigiladas de los investigadores que tienen la
 *       página abierta, sobre el snapshot nuevo.</li>
 *   <li>Si cambió el resultado o la evidencia citada, guarda la nueva
 *       consulta (queda en la cadena, reconstruible) y le envía una alerta
 *       SOLO a ese investigador.</li>
 * </ol>
 *
 * <p><b>Concurrencia (C4):</b> la revisión corre en UN hilo propio, aparte
 * de los hilos HTTP: recibir lecturas de Julia nunca espera a Prolog. Si
 * llegan muchas lecturas seguidas (el simulador a x600), se juntan en una
 * sola revisión: se espera {@code espera} y se revisa una vez.
 */
public final class Vigilante {

    /** Cuántas preguntas se vigilan por investigador (las más recientes). */
    static final int MAX_POR_INVESTIGADOR = 10;

    private static final ObjectMapper JSON = new ObjectMapper();

    /** Una pregunta vigilada y lo último que se le respondió. */
    private static final class Vigilada {
        final String vista;
        final JsonNode pregunta;
        String consultaId;
        String resultado;
        Set<String> evidencia;

        Vigilada(String vista, JsonNode pregunta, String consultaId, RespuestaRazonador r) {
            this.vista = vista;
            this.pregunta = pregunta;
            actualizar(consultaId, r);
        }

        void actualizar(String id, RespuestaRazonador r) {
            consultaId = id;
            resultado = r.resultado();
            evidencia = new TreeSet<>(r.evidencia());
        }
    }

    private final Almacen almacen;
    private final Razonador razonador;
    private final ServicioConsultas consultas;
    private final Duration espera;

    /** investigador -> sus preguntas vigiladas (clave: vista + pregunta). */
    private final Map<String, Map<String, Vigilada>> vigiladas = new ConcurrentHashMap<>();
    /** investigador -> páginas abiertas que reciben sus alertas. */
    private final Map<String, List<Oyente>> oyentes = new ConcurrentHashMap<>();

    private final ScheduledExecutorService hilo = Executors.newSingleThreadScheduledExecutor(r -> {
        Thread t = new Thread(r, "vigilante");
        t.setDaemon(true);
        return t;
    });
    private final AtomicBoolean programada = new AtomicBoolean(false);

    public Vigilante(Almacen almacen, Razonador razonador, ServicioConsultas consultas, Duration espera) {
        this.almacen = almacen;
        this.razonador = razonador;
        this.consultas = consultas;
        this.espera = espera;
        // Latido cada 15 s: detecta páginas cerradas y mantiene viva la conexión.
        hilo.scheduleAtFixedRate(this::latido, 15, 15, TimeUnit.SECONDS);
    }

    /** Recuerda una pregunta recién respondida para vigilarla. */
    public void recordar(String investigador, String vista, JsonNode pregunta, ResultadoConsulta r) {
        Map<String, Vigilada> mias = vigiladas.computeIfAbsent(investigador,
                k -> Collections.synchronizedMap(new LinkedHashMap<>(16, 0.75f, false) {
                    @Override
                    protected boolean removeEldestEntry(Map.Entry<String, Vigilada> e) {
                        return size() > MAX_POR_INVESTIGADOR;
                    }
                }));
        String clave = vista + " " + pregunta;
        mias.remove(clave);   // al volver a preguntar, pasa a ser la más reciente
        mias.put(clave, new Vigilada(vista, pregunta, r.consultaId(), r.respuesta()));
    }

    /** Registra una página abierta y le confirma la conexión. */
    public void suscribir(String investigador, Oyente oyente) {
        oyentes.computeIfAbsent(investigador, k -> new CopyOnWriteArrayList<>()).add(oyente);
        ObjectNode hola = JSON.createObjectNode();
        hola.put("investigador", investigador);
        hola.put("preguntas_vigiladas", vigiladas.getOrDefault(investigador, Map.of()).size());
        if (!oyente.enviar("conectado", hola.toString())) {
            oyentes.get(investigador).remove(oyente);
        }
    }

    /**
     * Avisa que entró evidencia o una corrección. No bloquea: programa una
     * revisión; las que lleguen mientras tanto se juntan en esa misma.
     */
    public void evidenciaNueva() {
        if (programada.compareAndSet(false, true)) {
            hilo.schedule(() -> {
                programada.set(false);
                revisar();
            }, espera.toMillis(), TimeUnit.MILLISECONDS);
        }
    }

    /** Vuelve a hacer las preguntas vigiladas de quien tenga la página abierta. */
    void revisar() {
        for (Map.Entry<String, List<Oyente>> e : oyentes.entrySet()) {
            String investigador = e.getKey();
            if (e.getValue().isEmpty()) {
                continue;
            }
            List<Vigilada> lista;
            Map<String, Vigilada> mias = vigiladas.getOrDefault(investigador, Map.of());
            synchronized (mias) {
                lista = new ArrayList<>(mias.values());
            }
            for (Vigilada v : lista) {
                try {
                    revisarUna(investigador, v);
                } catch (AlmacenException | RazonadorException | RuntimeException ex) {
                    // Prolog o la base no están: se reintenta con la próxima evidencia.
                    System.err.println("Vigilante: no se pudo revisar una pregunta de " + investigador + ": " + ex.getMessage());
                }
            }
        }
    }

    private void revisarUna(String investigador, Vigilada v) throws AlmacenException, RazonadorException {
        Snapshot snap = almacen.snapshot(v.vista);
        RespuestaRazonador ahora = razonador.preguntar(v.pregunta, snap);
        if (ahora.resultado().equals(v.resultado) && new TreeSet<>(ahora.evidencia()).equals(v.evidencia)) {
            return;   // nada cambió para esta pregunta
        }

        // Cambió: se guarda como consulta nueva (en la cadena, reconstruible) y se avisa.
        ResultadoConsulta nueva = consultas.consultar(investigador, v.vista, v.pregunta);
        RespuestaRazonador r = nueva.respuesta();

        ObjectNode alerta = JSON.createObjectNode();
        alerta.put("investigador", investigador);
        alerta.set("pregunta", v.pregunta);
        alerta.put("consulta_anterior", v.consultaId);
        alerta.put("consulta_nueva", nueva.consultaId());
        alerta.put("snapshot_version", nueva.snapshotVersion());
        ObjectNode antes = alerta.putObject("antes");
        antes.put("resultado", v.resultado);
        ArrayNode evAntes = antes.putArray("evidencia");
        v.evidencia.forEach(evAntes::add);
        ObjectNode despues = alerta.putObject("ahora");
        despues.put("resultado", r.resultado());
        despues.put("razon", r.razon());
        ArrayNode evAhora = despues.putArray("evidencia");
        r.evidencia().forEach(evAhora::add);
        ArrayNode nuevas = alerta.putArray("evidencia_nueva");
        for (String id : new TreeSet<>(r.evidencia())) {
            if (!v.evidencia.contains(id)) {
                nuevas.add(id);
            }
        }

        v.actualizar(nueva.consultaId(), r);
        enviarA(investigador, "alerta", alerta.toString());
    }

    private void enviarA(String investigador, String evento, String json) {
        List<Oyente> lista = oyentes.getOrDefault(investigador, List.of());
        lista.removeIf(o -> !o.enviar(evento, json));
    }

    /** Un comentario SSE vacío para cada página: si falla, la página se cerró. */
    private void latido() {
        oyentes.values().forEach(lista -> lista.removeIf(o -> !o.enviar(null, null)));
    }

    /** Cuántas páginas abiertas tiene un investigador (para las pruebas). */
    int oyentesDe(String investigador) {
        return oyentes.getOrDefault(investigador, List.of()).size();
    }

    public void detener() {
        hilo.shutdownNow();
    }
}
