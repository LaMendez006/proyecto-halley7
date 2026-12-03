package halley.consultas;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.core.JsonProcessingException;
import com.fasterxml.jackson.databind.ObjectMapper;
import halley.modelo.ConsultaGuardada;
import halley.modelo.RegistroConsulta;
import halley.modelo.Snapshot;
import halley.persistencia.Almacen;
import halley.persistencia.AlmacenException;
import halley.razonador.Razonador;
import halley.razonador.RazonadorException;
import halley.razonador.RespuestaRazonador;

import java.util.UUID;

/**
 * Atiende una pregunta de un investigador, de principio a fin:
 * <ol>
 *   <li>Captura el snapshot VIGENTE de la evidencia (una foto inmutable).</li>
 *   <li>Le pregunta a Prolog enviándole ese snapshot.</li>
 *   <li>Guarda la consulta y la respuesta en la base, con su eslabón en la
 *       cadena y el número del snapshot usado.</li>
 * </ol>
 *
 * <p><b>Concurrencia (C4):</b> cada consulta trabaja sobre su propia foto.
 * Si mientras tanto llega evidencia nueva, esa consulta no la ve; la
 * siguiente sí. Dos investigadores que preguntan lo mismo con el mismo
 * snapshot reciben exactamente la misma respuesta, porque Prolog es
 * determinista y la foto no cambia.
 *
 * <p><b>Trazabilidad (criterio 10):</b> lo guardado (pregunta, vista y
 * snapshot_version) basta para volver a armar el mismo snapshot con
 * {@code Almacen.snapshot(version, vista)} y repetir la pregunta.
 *
 * <p>No tiene estado que cambie: es seguro llamarlo desde varios hilos.
 */
public final class ServicioConsultas {

    private final Almacen almacen;
    private final Razonador razonador;

    public ServicioConsultas(Almacen almacen, Razonador razonador) {
        this.almacen = almacen;
        this.razonador = razonador;
    }

    /**
     * Hace la pregunta y guarda el resultado.
     *
     * @param investigador quién pregunta (obligatorio)
     * @param vista        "original" o "corregida"
     * @param pregunta     la pregunta, como objeto JSON
     * @throws IllegalArgumentException si falta el investigador, la vista no
     *         es válida o la pregunta no es un objeto JSON (el servidor: 400)
     * @throws AlmacenException  si la base falla (503) o rechaza lo que
     *         respondió Prolog, por ejemplo una evidencia que no existe (502)
     * @throws RazonadorException si Prolog no dio una respuesta válida
     */
    public ResultadoConsulta consultar(String investigador, String vista, JsonNode pregunta)
            throws AlmacenException, RazonadorException {
        if (investigador == null || investigador.isBlank()) {
            throw new IllegalArgumentException("falta 'investigador'");
        }
        if (pregunta == null || !pregunta.isObject()) {
            throw new IllegalArgumentException("'pregunta' debe ser un objeto JSON");
        }
        Snapshot.validarVista(vista);

        // 1. La foto: desde aquí, nada de lo que llegue cambia esta consulta.
        Snapshot snapshot = almacen.snapshot(vista);

        // 2. Prolog responde sobre esa foto.
        RespuestaRazonador respuesta = razonador.preguntar(pregunta, snapshot);

        // 3. Se guarda todo, con el mismo sufijo para la consulta y su respuesta.
        String sufijo = UUID.randomUUID().toString().substring(0, 12);
        String consultaId = "cons-" + sufijo;
        almacen.guardarConsulta(new RegistroConsulta(
                consultaId, "resp-" + sufijo, investigador.trim(), pregunta.toString(),
                snapshot.version(), vista,
                respuesta.resultado(), respuesta.razon(), respuesta.evidencia(), respuesta.contenidoJson()));

        return new ResultadoConsulta(consultaId, snapshot.version(), vista, respuesta);
    }

    private static final ObjectMapper JSON = new ObjectMapper();

    /**
     * Reconstruye una respuesta pasada (criterio 10): lee la consulta
     * guardada, arma OTRA VEZ el snapshot con su versión y su vista
     * ({@code Almacen.snapshot(version, vista)}), le hace la misma pregunta
     * a Prolog y compara con la respuesta guardada.
     *
     * <p>No guarda nada: es una comprobación. Como el snapshot pasado es
     * inmutable y Prolog es determinista, la respuesta debe ser idéntica
     * aunque después hayan llegado lecturas o correcciones.
     *
     * @throws IllegalArgumentException si la consulta no existe (el servidor: 404)
     */
    public Reconstruccion reconstruir(String consultaId) throws AlmacenException, RazonadorException {
        ConsultaGuardada c = almacen.consulta(consultaId)
                .orElseThrow(() -> new IllegalArgumentException("no existe la consulta " + consultaId));
        try {
            JsonNode pregunta = JSON.readTree(c.preguntaJson());
            Snapshot snapshot = almacen.snapshot(c.snapshotVersion(), c.vista());
            RespuestaRazonador ahora = razonador.preguntar(pregunta, snapshot);
            // JsonNode.equals compara campos y valores; el orden de las llaves
            // no importa (PostgreSQL las reordena al guardar en JSONB).
            boolean identica = JSON.readTree(c.respuestaJson()).equals(JSON.readTree(ahora.contenidoJson()));
            return new Reconstruccion(c, ahora.contenidoJson(), identica);
        } catch (JsonProcessingException e) {
            throw new IllegalStateException("La consulta guardada no es JSON válido: " + consultaId, e);
        }
    }
}
