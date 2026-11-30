package halley.modelo;

/**
 * Lo que quedó guardado de una corrección.
 *
 * @param correccionId id de la corrección ("corr-...")
 * @param evidenciaId  registro corregido
 * @param version      número de versión de esta corrección para ese registro (1, 2, 3...)
 * @param seq          eslabón de la cadena que le tocó
 */
public record ResultadoCorreccion(String correccionId, String evidenciaId, int version, long seq) {
}
