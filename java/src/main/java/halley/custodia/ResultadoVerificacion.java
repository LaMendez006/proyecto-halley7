package halley.custodia;

/**
 * Resultado de verificar la cadena de hashes.
 *
 * @param ok          true si toda la cadena es íntegra
 * @param revisados   cuántos eslabones se recalcularon
 * @param ultimoHash  hash del último eslabón (la "huella" de toda la
 *                    evidencia). Si se anota en el informe o en la
 *                    bitácora, después se puede demostrar que nada cambió.
 * @param seqRoto     seq del primer eslabón con problema (null si ok)
 * @param tabla       tabla del registro afectado (null si ok)
 * @param registroId  id del registro afectado (null si ok)
 * @param motivo      explicación del problema (null si ok)
 */
public record ResultadoVerificacion(
        boolean ok, long revisados, String ultimoHash,
        Long seqRoto, String tabla, String registroId, String motivo) {

    static ResultadoVerificacion integra(long revisados, String ultimoHash) {
        return new ResultadoVerificacion(true, revisados, ultimoHash, null, null, null, null);
    }

    static ResultadoVerificacion rota(long revisados, String ultimoHash, Long seq,
                                      String tabla, String registroId, String motivo) {
        return new ResultadoVerificacion(false, revisados, ultimoHash, seq, tabla, registroId, motivo);
    }
}