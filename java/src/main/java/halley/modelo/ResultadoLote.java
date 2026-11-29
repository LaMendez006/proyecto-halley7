package halley.modelo;

/**
 * Resumen de lo que pasó al guardar un lote.
 *
 * @param eventosNuevos     eventos insertados ahora
 * @param problemasNuevos   problemas insertados ahora
 * @param yaExistian        registros cuyo id ya estaba guardado y se
 *                          ignoraron (un reintento de Julia o un reenvío
 *                          de Haskell no duplica evidencia)
 * @param ultimoSeqCadena   seq del último eslabón de la cadena tras guardar
 */
public record ResultadoLote(int eventosNuevos, int problemasNuevos, int yaExistian, long ultimoSeqCadena) {
}