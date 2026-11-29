package halley.razonador;

import com.fasterxml.jackson.databind.JsonNode;
import halley.modelo.Snapshot;

/**
 * Quien responde las preguntas de los investigadores.
 *
 * <p>Es una INTERFAZ: el resto de Java no sabe que detrás hay un servidor
 * Prolog. Así las consultas se pueden probar con un razonador falso, y la
 * lógica de las respuestas queda entera en Prolog (Java no decide nada:
 * solo envía la pregunta con su snapshot y guarda lo que Prolog responde).
 */
public interface Razonador {

    /**
     * Hace una pregunta sobre un snapshot de la evidencia.
     *
     * @param pregunta la pregunta tal como la escribió el investigador
     *                 (por ejemplo {"pregunta":"quien_pudo_estar","modulo":"ALM",...})
     * @param snapshot la evidencia congelada sobre la que se responde
     * @throws RazonadorException si no se obtuvo una respuesta válida
     */
    RespuestaRazonador preguntar(JsonNode pregunta, Snapshot snapshot) throws RazonadorException;
}