package halley.modelo;

import java.util.List;

/**
 * Todo lo que se guarda de una consulta: la pregunta, el snapshot que se usó
 * y lo que respondió Prolog. Con esto, la tabla consultas y la tabla
 * respuestas permiten reconstruir la respuesta exactamente (criterio 10).
 *
 * @param consultaId      id de la consulta ("cons-...")
 * @param respuestaId     id de la respuesta ("resp-...")
 * @param investigador    quién preguntó
 * @param preguntaJson    la pregunta tal como la escribió el investigador
 * @param snapshotVersion eslabón de la cadena hasta donde llegaba la evidencia usada
 * @param vista           "original" o "corregida"
 * @param resultado       "posible", "imposible" o "no_se_puede_saber"
 * @param razon           explicación de Prolog
 * @param evidencia       ids de la evidencia que cita la respuesta
 * @param contenidoJson   la respuesta completa de Prolog
 */
public record RegistroConsulta(
        String consultaId,
        String respuestaId,
        String investigador,
        String preguntaJson,
        long snapshotVersion,
        String vista,
        String resultado,
        String razon,
        List<String> evidencia,
        String contenidoJson) {

    public RegistroConsulta {
        evidencia = List.copyOf(evidencia);
    }
}