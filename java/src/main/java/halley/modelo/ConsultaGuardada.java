package halley.modelo;

/**
 * Una consulta tal como quedó en la base, con su respuesta. Es lo que se
 * necesita para mostrarla (GET /consultas, informe de Julia) y para
 * reconstruirla (GET /consultas/{id}/reconstruir, criterio 10).
 *
 * @param id              id de la consulta ("cons-...")
 * @param investigador    quién preguntó
 * @param preguntaJson    la pregunta, en JSON
 * @param snapshotVersion eslabón de la cadena hasta donde llegaba la evidencia usada
 * @param vista           "original" o "corregida"
 * @param creadoEn        cuándo se hizo (ISO 8601 UTC)
 * @param respuestaJson   la respuesta completa de Prolog, tal como se guardó
 */
public record ConsultaGuardada(
        String id,
        String investigador,
        String preguntaJson,
        long snapshotVersion,
        String vista,
        String creadoEn,
        String respuestaJson) {
}
