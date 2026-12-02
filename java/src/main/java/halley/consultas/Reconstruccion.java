package halley.consultas;

import halley.modelo.ConsultaGuardada;

/**
 * Resultado de volver a hacer una consulta pasada sobre el MISMO snapshot.
 *
 * @param consulta        la consulta guardada (con la respuesta de entonces)
 * @param reconstruidaJson la respuesta que da Prolog hoy, sobre ese snapshot
 * @param identica        true si las dos respuestas son el mismo JSON
 *                        (mismos campos y valores; el orden de las llaves no importa)
 */
public record Reconstruccion(ConsultaGuardada consulta, String reconstruidaJson, boolean identica) {
}
