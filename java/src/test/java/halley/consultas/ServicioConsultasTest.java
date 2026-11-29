package halley.consultas;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import halley.modelo.Lote;
import halley.modelo.RegistroConsulta;
import halley.modelo.ResultadoLote;
import halley.modelo.Snapshot;
import halley.persistencia.Almacen;
import halley.razonador.Razonador;
import halley.razonador.RazonadorException;
import halley.razonador.RespuestaRazonador;
import org.junit.jupiter.api.Test;

import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Set;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;
import java.util.concurrent.atomic.AtomicLong;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * Pruebas del servicio de consultas con un almacén y un razonador FALSOS
 * (en memoria), sin base de datos ni Prolog.
 */
class ServicioConsultasTest {

    private static final ObjectMapper JSON = new ObjectMapper();

    /** Almacén falso: la versión del snapshot sube cada vez que "llega evidencia". */
    static final class AlmacenFalso implements Almacen {
        final AtomicLong version = new AtomicLong(10);
        final List<RegistroConsulta> guardadas = Collections.synchronizedList(new ArrayList<>());

        @Override
        public ResultadoLote guardar(Lote lote) {
            return new ResultadoLote(0, 0, 0, version.incrementAndGet());
        }

        @Override
        public Snapshot snapshot(String vista) {
            return snapshot(version.get(), vista);
        }

        @Override
        public Snapshot snapshot(long v, String vista) {
            return new Snapshot(v, vista, 1, "[{\"id\":\"ev-" + v + "\"}]");
        }

        @Override
        public long guardarConsulta(RegistroConsulta registro) {
            guardadas.add(registro);
            return version.get() + 2;
        }
    }

    /** Razonador falso y determinista: la respuesta depende solo del snapshot. */
    static final class RazonadorFalso implements Razonador {
        @Override
        public RespuestaRazonador preguntar(JsonNode pregunta, Snapshot s) {
            String id = "ev-" + s.version();
            String json = "{\"resultado\":\"posible\",\"evidencia\":[\"" + id + "\"],\"snapshot_version\":"
                    + s.version() + ",\"origen_evidencia\":\"peticion\"}";
            return new RespuestaRazonador("posible", "snapshot " + s.version(), List.of(id), json);
        }
    }

    private final AlmacenFalso almacen = new AlmacenFalso();
    private final ServicioConsultas servicio = new ServicioConsultas(almacen, new RazonadorFalso());

    private static JsonNode pregunta() throws Exception {
        return JSON.readTree("{\"pregunta\":\"quien_pudo_estar\",\"modulo\":\"ALM\",\"desde\":\"01:50\",\"hasta\":\"02:00\"}");
    }

    @Test
    void preguntaYGuardaConElSnapshotUsado() throws Exception {
        ResultadoConsulta r = servicio.consultar("ana", "corregida", pregunta());

        assertEquals(10, r.snapshotVersion());
        assertEquals("posible", r.respuesta().resultado());
        assertTrue(r.consultaId().startsWith("cons-"));

        RegistroConsulta g = almacen.guardadas.get(0);
        assertEquals(r.consultaId(), g.consultaId());
        assertEquals("resp-" + r.consultaId().substring(5), g.respuestaId());
        assertEquals("ana", g.investigador());
        assertEquals(10, g.snapshotVersion());
        assertEquals("corregida", g.vista());
        assertEquals(List.of("ev-10"), g.evidencia());
        assertTrue(g.preguntaJson().contains("quien_pudo_estar"));
    }

    @Test
    void siPrologFallaNoSeGuardaNada() throws Exception {
        ServicioConsultas conFallo = new ServicioConsultas(almacen, (p, s) -> {
            throw new RazonadorException("Prolog no disponible", true, null);
        });
        assertThrows(RazonadorException.class, () -> conFallo.consultar("ana", "corregida", pregunta()));
        assertTrue(almacen.guardadas.isEmpty());
    }

    @Test
    void validaLaEntrada() {
        assertThrows(IllegalArgumentException.class, () -> servicio.consultar(" ", "corregida", pregunta()));
        assertThrows(IllegalArgumentException.class, () -> servicio.consultar("ana", "todas", pregunta()));
        assertThrows(IllegalArgumentException.class,
                () -> servicio.consultar("ana", "corregida", JSON.readTree("[1,2]")));
    }

    /**
     * 20 investigadores preguntan lo mismo a la vez mientras llega evidencia.
     * Cada respuesta debe corresponder exactamente a SU snapshot: las que
     * tienen la misma versión son idénticas.
     */
    @Test
    void veinteConsultasSimultaneasSonConsistentesConSuSnapshot() throws Exception {
        ExecutorService hilos = Executors.newFixedThreadPool(20);
        CountDownLatch salida = new CountDownLatch(1);
        List<Future<ResultadoConsulta>> futuros = new ArrayList<>();
        for (int i = 0; i < 20; i++) {
            String quien = "investigador-" + i;
            futuros.add(hilos.submit(() -> {
                salida.await();   // todos arrancan juntos
                return servicio.consultar(quien, "corregida", pregunta());
            }));
        }
        salida.countDown();
        almacen.guardar(null);   // llega evidencia nueva mientras tanto

        Set<String> ids = ConcurrentHashMap.newKeySet();
        for (Future<ResultadoConsulta> f : futuros) {
            ResultadoConsulta r = f.get();
            assertEquals("ev-" + r.snapshotVersion(), r.respuesta().evidencia().get(0),
                    "la respuesta habla del snapshot con el que se hizo la consulta");
            ids.add(r.consultaId());
        }
        hilos.shutdown();
        assertEquals(20, ids.size(), "cada consulta tiene su propio id");
        assertEquals(20, almacen.guardadas.size());
    }
}