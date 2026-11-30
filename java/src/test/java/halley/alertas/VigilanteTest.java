package halley.alertas;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import halley.consultas.ResultadoConsulta;
import halley.consultas.ServicioConsultas;
import halley.modelo.Lote;
import halley.modelo.RegistroConsulta;
import halley.modelo.ResultadoLote;
import halley.modelo.Snapshot;
import halley.persistencia.Almacen;
import halley.razonador.Razonador;
import halley.razonador.RespuestaRazonador;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.Test;

import java.time.Duration;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicLong;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * Pruebas del vigilante con un almacén y un razonador FALSOS: la "evidencia"
 * es un contador, y el razonador responde "posible" cuando el contador llega
 * a 2 (como si llegara la lectura que lo demuestra).
 */
class VigilanteTest {

    private static final ObjectMapper JSON = new ObjectMapper();

    /** Almacén falso: la versión del snapshot es la cantidad de lotes recibidos. */
    static final class AlmacenFalso implements Almacen {
        final AtomicLong version = new AtomicLong(1);
        final List<RegistroConsulta> guardadas = Collections.synchronizedList(new ArrayList<>());

        @Override
        public ResultadoLote guardar(Lote lote) {
            return new ResultadoLote(1, 0, 0, version.incrementAndGet());
        }

        @Override
        public Snapshot snapshot(String vista) {
            return snapshot(version.get(), vista);
        }

        @Override
        public Snapshot snapshot(long v, String vista) {
            return new Snapshot(v, vista, (int) v, "[]");
        }

        @Override
        public long guardarConsulta(RegistroConsulta registro) {
            guardadas.add(registro);
            return version.get();
        }
    }

    /** Razonador falso: "no se puede saber" hasta la versión 2; desde ahí, "posible" con evidencia ev-2. */
    static final class RazonadorFalso implements Razonador {
        final AtomicInteger llamadas = new AtomicInteger();

        @Override
        public RespuestaRazonador preguntar(JsonNode pregunta, Snapshot s) {
            llamadas.incrementAndGet();
            if (s.version() < 2) {
                return new RespuestaRazonador("no_se_puede_saber", "sin datos", List.of(), "{\"resultado\":\"no_se_puede_saber\"}");
            }
            return new RespuestaRazonador("posible", "llegó ev-2", List.of("ev-2"), "{\"resultado\":\"posible\"}");
        }
    }

    /** Oyente que guarda lo que recibe. */
    static final class Buzon implements Oyente {
        final List<String> eventos = Collections.synchronizedList(new ArrayList<>());
        volatile boolean abierto = true;

        @Override
        public boolean enviar(String evento, String json) {
            if (!abierto) {
                return false;
            }
            if (evento != null) {
                eventos.add(evento + " " + json);
            }
            return true;
        }

        List<String> alertas() {
            synchronized (eventos) {
                return eventos.stream().filter(e -> e.startsWith("alerta ")).toList();
            }
        }
    }

    private final AlmacenFalso almacen = new AlmacenFalso();
    private final RazonadorFalso razonador = new RazonadorFalso();
    private final ServicioConsultas consultas = new ServicioConsultas(almacen, razonador);
    private final Vigilante vigilante = new Vigilante(almacen, razonador, consultas, Duration.ZERO);

    @AfterEach
    void detener() {
        vigilante.detener();
    }

    private ResultadoConsulta preguntar(String investigador) throws Exception {
        JsonNode p = JSON.readTree("{\"pregunta\":\"quien_pudo_usar_tarjeta\",\"tarjeta\":\"LP-04\",\"hora\":\"02:50\"}");
        ResultadoConsulta r = consultas.consultar(investigador, "corregida", p);
        vigilante.recordar(investigador, "corregida", p, r);
        return r;
    }

    @Test
    void avisaAlInvestigadorCuandoLaNuevaEvidenciaCambiaSuRespuesta() throws Exception {
        ResultadoConsulta primera = preguntar("ana");
        Buzon ana = new Buzon();
        vigilante.suscribir("ana", ana);

        almacen.guardar(null);          // llega la lectura: snapshot 2
        vigilante.revisar();

        List<String> alertas = ana.alertas();
        assertEquals(1, alertas.size());
        JsonNode a = JSON.readTree(alertas.get(0).substring("alerta ".length()));
        assertEquals("no_se_puede_saber", a.get("antes").get("resultado").asText());
        assertEquals("posible", a.get("ahora").get("resultado").asText());
        assertEquals("ev-2", a.get("evidencia_nueva").get(0).asText());
        assertEquals(primera.consultaId(), a.get("consulta_anterior").asText());
        assertEquals(2, almacen.guardadas.size(), "la respuesta nueva quedó guardada como consulta");
    }

    @Test
    void soloAvisaAlInvestigadorCorrecto() throws Exception {
        preguntar("ana");
        Buzon ana = new Buzon();
        Buzon luis = new Buzon();
        vigilante.suscribir("ana", ana);
        vigilante.suscribir("luis", luis);   // luis tiene la página abierta pero no preguntó eso

        almacen.guardar(null);
        vigilante.revisar();

        assertEquals(1, ana.alertas().size());
        assertTrue(luis.alertas().isEmpty());
    }

    @Test
    void siNadaCambiaNoAvisaNiGuardaNada() throws Exception {
        almacen.guardar(null);               // ya en snapshot 2: la respuesta es "posible"
        preguntar("ana");
        Buzon ana = new Buzon();
        vigilante.suscribir("ana", ana);

        almacen.guardar(null);               // snapshot 3: sigue "posible" con ev-2
        vigilante.revisar();

        assertTrue(ana.alertas().isEmpty());
        assertEquals(1, almacen.guardadas.size());
    }

    @Test
    void sinPaginaAbiertaNoSePreguntaAProlog() throws Exception {
        preguntar("ana");
        int antes = razonador.llamadas.get();

        almacen.guardar(null);
        vigilante.revisar();

        assertEquals(antes, razonador.llamadas.get(), "nadie escucha: no se gasta una consulta a Prolog");
    }

    @Test
    void unaPaginaCerradaSeQuitaDeLaLista() throws Exception {
        preguntar("ana");
        Buzon ana = new Buzon();
        vigilante.suscribir("ana", ana);
        ana.abierto = false;                 // el investigador cerró la pestaña

        almacen.guardar(null);
        vigilante.revisar();

        assertEquals(0, vigilante.oyentesDe("ana"));
    }

    @Test
    void muchasLecturasSeguidasSeJuntanEnPocasRevisiones() throws Exception {
        Vigilante lento = new Vigilante(almacen, razonador, consultas, Duration.ofMillis(300));
        try {
            JsonNode p = JSON.readTree("{\"pregunta\":\"x\"}");
            lento.recordar("ana", "corregida", p, consultas.consultar("ana", "corregida", p));
            lento.suscribir("ana", new Buzon());
            int antes = razonador.llamadas.get();

            for (int i = 0; i < 50; i++) {   // 50 lecturas en ráfaga, como el simulador a x600
                almacen.guardar(null);
                lento.evidenciaNueva();
            }
            Thread.sleep(800);

            int revisiones = razonador.llamadas.get() - antes;
            assertTrue(revisiones >= 1 && revisiones <= 3, "50 lecturas, solo " + revisiones + " revisiones");
        } finally {
            lento.detener();
        }
    }
}
