package halley.persistencia;

/**
 * Error al guardar o leer evidencia.
 *
 * <p>Distingue dos casos, porque el servidor responde distinto a cada uno:
 * <ul>
 *   <li>{@code datoInvalido = true}: la culpa es de lo que se envió (por
 *       ejemplo, un tipo de evento que no existe). HTTP 400; reintentar
 *       igual no sirve.</li>
 *   <li>{@code datoInvalido = false}: la base no estaba disponible o falló.
 *       HTTP 503; el cliente (Julia, Haskell) debe reintentar más tarde.</li>
 * </ul>
 */
public class AlmacenException extends Exception {

    private static final long serialVersionUID = 1L;

    private final boolean datoInvalido;

    public AlmacenException(String mensaje, boolean datoInvalido, Throwable causa) {
        super(mensaje, causa);
        this.datoInvalido = datoInvalido;
    }

    public boolean esDatoInvalido() {
        return datoInvalido;
    }
}