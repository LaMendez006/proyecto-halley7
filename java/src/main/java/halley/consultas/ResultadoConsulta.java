package halley.consultas;

import halley.razonador.RespuestaRazonador;

/**
 * Lo que se le devuelve al investigador después de preguntar.
 *
 * @param consultaId      id con el que quedó guardada la consulta
 * @param snapshotVersion eslabón de la cadena hasta donde llegaba la evidencia usada
 * @param vista           "original" o "corregida"
 * @param respuesta       lo que respondió Prolog
 */
public record ResultadoConsulta(String consultaId, long snapshotVersion, String vista, RespuestaRazonador respuesta) {
}