package halley.razonador;

import java.util.List;

/**
 * Lo que respondió Prolog, ya validado.
 *
 * @param resultado     "posible", "imposible" o "no_se_puede_saber"
 * @param razon         explicación en texto
 * @param evidencia     ids de la evidencia que sostiene la respuesta
 * @param contenidoJson el JSON completo de Prolog, tal cual llegó. Se guarda
 *                      entero en la tabla respuestas para poder compararlo
 *                      después con una reconstrucción (criterio 10).
 */
public record RespuestaRazonador(String resultado, String razon, List<String> evidencia, String contenidoJson) {

    /** Copia la lista para que nadie pueda modificarla desde afuera. */
    public RespuestaRazonador {
        evidencia = List.copyOf(evidencia);
    }
}