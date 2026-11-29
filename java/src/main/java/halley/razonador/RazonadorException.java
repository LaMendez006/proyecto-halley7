package halley.razonador;

/**
 * No se pudo obtener una respuesta válida del razonador.
 *
 * <p>{@code reintentable} distingue dos casos, para que el servidor le
 * responda al investigador con el código HTTP correcto:
 * <ul>
 *   <li>true: Prolog no estaba disponible o tardó demasiado. Puede
 *       funcionar más tarde (HTTP 503).</li>
 *   <li>false: la pregunta o la respuesta tienen un problema que reintentar
 *       no arregla (HTTP 502: Prolog respondió algo que Java no acepta).</li>
 * </ul>
 */
public class RazonadorException extends Exception {

    private static final long serialVersionUID = 1L;

    private final boolean reintentable;

    public RazonadorException(String mensaje, boolean reintentable, Throwable causa) {
        super(mensaje, causa);
        this.reintentable = reintentable;
    }

    public boolean esReintentable() {
        return reintentable;
    }
}