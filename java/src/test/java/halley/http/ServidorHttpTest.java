package halley.http;

import halley.modelo.ResultadoCorreccion;
import halley.modelo.Correccion;
import com.fasterxml.jackson.databind.JsonNode;
import halley.custodia.ResultadoVerificacion;
import halley.modelo.Lote;
import halley.modelo.RegistroConsulta;
import halley.modelo.ResultadoLote;
import halley.modelo.Snapshot;
import halley.persistencia.Almacen;
import halley.persistencia.AlmacenException;
import halley.razonador.Razonador;
import halley.razonador.RazonadorException;
import halley.razonador.RespuestaRazonador;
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
 * <p>No usan PostgreSQL ni Prolog: el servidor recibe un ALMACÉN FALSO y un
 * RAZONADOR FALSO, que se pueden programar para fallar. Esto es posible
 * porque el servidor depende de las interfaces Almacen y Razonador.
 */
class ServidorHttpTest {

    /** Almacén falso: recuerda los lotes y las consultas, y puede simular errores. */
    static final class AlmacenFalso implements Almacen {
        final List<Lote> recibidos = Collections.synchronizedList(new ArrayList<>());
        final List<RegistroConsulta> consultas = Collections.synchronizedList(new ArrayList<>());
        AlmacenException fallo;   // si no es null, guardar(), snapshot() y verificar() lo lanzan
        ResultadoVerificacion verificacion =
                new ResultadoVerificacion(true, 3, "ab".repeat(32), null, null, null, null);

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

        /** Recuerda las consultas guardadas para poder revisarlas en las pruebas. */
        @Override
        public long guardarConsulta(RegistroConsulta registro) throws AlmacenException {
            consultas.add(registro);
            return 43;
        }

        @Override
        public ResultadoVerificacion verificar() throws AlmacenException {
            if (fallo != null) {
                throw fallo;
            }
            return verificacion;
        }
        
        final List<Correccion> correcciones = Collections.synchronizedList(new ArrayList<>());

        @Override
        public ResultadoCorreccion corregir(Correccion c) throws AlmacenException {
            if (fallo != null) {
                throw fallo;
            }
            correcciones.add(c);
            return new ResultadoCorreccion("corr-" + correcciones.size(), c.evidenciaId(), correcciones.size(), 44);
        }
    }

    /** Razonador falso: responde siempre lo mismo, o falla si se le programa. */
    static final class RazonadorFalso implements Razonador {
        RazonadorException fallo;

        @Override
        public RespuestaRazonador preguntar(JsonNode pregunta, Snapshot s) throws RazonadorException {
            if (fallo != null) {
                throw fallo;
            }
            String json = "{\"resultado\":\"posible\",\"evidencia\":[\"radi-000004\"],\"razon\":\"r\","
                    + "\"snapshot_version\":" + s.version() + ",\"origen_evidencia\":\"peticion\"}";
            return new RespuestaRazonador("posible", "r", List.of("radi-000004"), json);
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
    private RazonadorFalso razonador;
    private final HttpClient cliente = HttpClient.newHttpClient();

    @BeforeEach
    void arrancar() throws Exception {
        almacen = new AlmacenFalso();
        razonador = new RazonadorFalso();
        servidor = new ServidorHttp(0, 2, almacen, razonador);   // puerto 0: el sistema elige uno libre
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

    private HttpResponse<String> get(String ruta) throws Exception {
        return cliente.send(HttpRequest.newBuilder(url(ruta)).GET().build(), HttpResponse.BodyHandlers.ofString());
    }

    // ------------------------------------------------------------------
    // GET /ping
    // ------------------------------------------------------------------

    @Test
    void pingRespondeOkEnJson() throws Exception {
        HttpResponse<String> r = get("/ping");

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
    void evidenciaRechazaPut() throws Exception {
        HttpResponse<String> r = cliente.send(
                HttpRequest.newBuilder(url("/evidencia")).PUT(HttpRequest.BodyPublishers.noBody()).build(),
                HttpResponse.BodyHandlers.ofString());
        assertEquals(405, r.statusCode());
    }

    // ------------------------------------------------------------------
    // GET /evidencia
    // ------------------------------------------------------------------

    @Test
    void getEvidenciaDevuelveElSnapshotVigenteCorregidoPorDefecto() throws Exception {
        HttpResponse<String> r = get("/evidencia");
        assertEquals(200, r.statusCode());
        assertEquals("{\"snapshot_version\":7,\"vista\":\"corregida\",\"cantidad\":1,"
                + "\"evidencia\":[{\"id\":\"radi-000004\"}]}", r.body());
    }

    @Test
    void getEvidenciaConSnapshotPasadoYVistaOriginal() throws Exception {
        HttpResponse<String> r = get("/evidencia?vista=original&snapshot=3");
        assertEquals(200, r.statusCode());
        assertTrue(r.body().startsWith("{\"snapshot_version\":3,\"vista\":\"original\""));
    }

    @Test
    void getEvidenciaConVistaInvalidaDa400() throws Exception {
        assertEquals(400, get("/evidencia?vista=todas").statusCode());
    }

    @Test
    void getEvidenciaConSnapshotNoNumericoDa400() throws Exception {
        assertEquals(400, get("/evidencia?snapshot=abc").statusCode());
    }

    @Test
    void getEvidenciaConBaseCaidaDa503() throws Exception {
        almacen.fallo = new AlmacenException("Base de datos no disponible", false, null);
        assertEquals(503, get("/evidencia").statusCode());
    }

    // ------------------------------------------------------------------
    // POST /consultas
    // ------------------------------------------------------------------

    private static final String CONSULTA = """
            {"investigador":"ana",
             "pregunta":{"pregunta":"quien_pudo_usar_tarjeta","tarjeta":"LP-04","hora":"01:39:47"}}
            """;

    @Test
    void consultaDevuelveLaRespuestaDePrologYLaGuarda() throws Exception {
        HttpResponse<String> r = post("/consultas", CONSULTA);

        assertEquals(200, r.statusCode());
        assertTrue(r.body().startsWith("{\"consulta_id\":\"cons-"));
        assertTrue(r.body().contains("\"investigador\":\"ana\",\"snapshot_version\":7,\"vista\":\"corregida\""));
        assertTrue(r.body().contains("\"respuesta\":{\"resultado\":\"posible\""));
        assertEquals(1, almacen.consultas.size());
        assertEquals(7, almacen.consultas.get(0).snapshotVersion());
    }

    @Test
    void consultaSinInvestigadorDa400() throws Exception {
        assertEquals(400, post("/consultas", "{\"pregunta\":{\"pregunta\":\"x\"}}").statusCode());
        assertTrue(almacen.consultas.isEmpty());
    }

    @Test
    void consultaConPrologCaidoDa503YNoGuarda() throws Exception {
        razonador.fallo = new RazonadorException("Prolog no disponible", true, null);
        assertEquals(503, post("/consultas", CONSULTA).statusCode());
        assertTrue(almacen.consultas.isEmpty());
    }

    @Test
    void consultaConRespuestaInvalidaDePrologDa502() throws Exception {
        razonador.fallo = new RazonadorException("Resultado no válido", false, null);
        assertEquals(502, post("/consultas", CONSULTA).statusCode());
    }

    @Test
    void consultasRechazaPut() throws Exception {
        HttpResponse<String> r = cliente.send(
                HttpRequest.newBuilder(url("/consultas")).PUT(HttpRequest.BodyPublishers.noBody()).build(),
                HttpResponse.BodyHandlers.ofString());
        assertEquals(405, r.statusCode());
    }

    // ------------------------------------------------------------------
    // GET /integridad
    // ------------------------------------------------------------------

    @Test
    void integridadOk() throws Exception {
        HttpResponse<String> r = get("/integridad");
        assertEquals(200, r.statusCode());
        assertEquals("{\"ok\":true,\"eslabones_revisados\":3,\"ultimo_hash_valido\":\"" + "ab".repeat(32) + "\"}",
                r.body());
    }

    @Test
    void integridadRotaIndicaElRegistro() throws Exception {
        almacen.verificacion = new ResultadoVerificacion(false, 1, "cd".repeat(32), 2L,
                "evidencia", "tarj-000005", "el contenido del registro cambió");
        HttpResponse<String> r = get("/integridad");
        assertEquals(200, r.statusCode());
        assertTrue(r.body().contains("\"ok\":false"));
        assertTrue(r.body().contains("\"roto\":{\"seq\":2,\"tabla\":\"evidencia\",\"registro_id\":\"tarj-000005\""));
    }

    @Test
    void integridadConBaseCaidaDa503() throws Exception {
        almacen.fallo = new AlmacenException("Base de datos no disponible", false, null);
        assertEquals(503, get("/integridad").statusCode());
    }
    
    // ------------------------------------------------------------------
    // POST /correcciones
    // ------------------------------------------------------------------

    private static final String CORRECCION = """
            {"evidencia_id":"tarj-000004","campo":"ts_utc","valor_nuevo":"2041-06-14T01:17:33Z",
             "motivo":"reloj del lector P4 adelantado 3 minutos","autor":"agencia-chile"}
            """;

    @Test
    void correccionValidaSeGuardaComoVersion() throws Exception {
        HttpResponse<String> r = post("/correcciones", CORRECCION);
        assertEquals(200, r.statusCode());
        assertEquals("{\"ok\":true,\"correccion_id\":\"corr-1\",\"evidencia_id\":\"tarj-000004\",\"version\":1,\"ultimo_seq\":44}",
                r.body());
        assertEquals("ts_utc", almacen.correcciones.get(0).campo());
    }

    @Test
    void correccionDeUnCampoNoCorregibleDa400() throws Exception {
        HttpResponse<String> r = post("/correcciones",
                "{\"evidencia_id\":\"x\",\"campo\":\"crudo\",\"valor_nuevo\":\"y\",\"motivo\":\"m\",\"autor\":\"a\"}");
        assertEquals(400, r.statusCode());
        assertTrue(almacen.correcciones.isEmpty());
    }

    @Test
    void correccionDeUnRegistroInexistenteDa400() throws Exception {
        almacen.fallo = new AlmacenException("Dato rechazado por la base: no existe", true, null);
        assertEquals(400, post("/correcciones", CORRECCION).statusCode());
    }

    @Test
    void correccionConBaseCaidaDa503() throws Exception {
        almacen.fallo = new AlmacenException("Base de datos no disponible", false, null);
        assertEquals(503, post("/correcciones", CORRECCION).statusCode());
    }
}