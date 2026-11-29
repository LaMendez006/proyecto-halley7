package halley.modelo;

import java.util.List;

/**
 * Un problema detectado en las fuentes (duplicado, corrupto, contradicción...),
 * tal como llega por HTTP, listo para la tabla {@code problemas}.
 *
 * @param evidencia ids de los eventos que lo sustentan (pueden ser varios:
 *                  una contradicción cita energía, radio y bitácora)
 */
public record ProblemaEntrada(
        String id,
        String fuente,
        Integer linea,
        String tipo,
        String descripcion,
        String crudo,
        String severidad,
        List<String> evidencia) {

    /** Copia la lista para que nadie pueda modificarla desde afuera. */
    public ProblemaEntrada {
        evidencia = List.copyOf(evidencia);
    }
}