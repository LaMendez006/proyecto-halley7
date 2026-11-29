package halley.modelo;

/**
 * Foto fija de la evidencia en un momento dado. Es lo que Java le envía a
 * Prolog en cada pregunta.
 *
 * <p><b>Por qué es inmutable:</b> mientras una consulta está en curso pueden
 * llegar lecturas nuevas de Julia o correcciones. Si la consulta trabajara
 * sobre una lista que cambia, dos investigadores que preguntan lo mismo al
 * mismo tiempo podrían recibir respuestas distintas. Con un snapshot
 * inmutable, cada consulta usa su foto y nada la altera (C4).
 *
 * <p>Los eventos se guardan ya convertidos a texto JSON ({@code eventosJson}).
 * Un String de Java no se puede modificar, así que el snapshot es inmutable
 * de verdad, y además se envía a Prolog tal cual, sin volver a armarlo:
 * el mismo snapshot produce siempre exactamente los mismos bytes.
 *
 * @param version     último eslabón de la cadena incluido (cadena.seq)
 * @param vista       "original" o "corregida"
 * @param cantidad    número de eventos
 * @param eventosJson arreglo JSON con los eventos, en orden de llegada
 */
public record Snapshot(long version, String vista, int cantidad, String eventosJson) {

    /** Vistas permitidas: la evidencia tal cual, o con las correcciones aplicadas. */
    public static final String ORIGINAL = "original";
    public static final String CORREGIDA = "corregida";

    /**
     * Comprueba que la vista sea una de las dos permitidas.
     *
     * @return la vista, si es válida
     * @throws IllegalArgumentException si no lo es (el servidor responde 400)
     */
    public static String validarVista(String vista) {
        if (ORIGINAL.equals(vista) || CORREGIDA.equals(vista)) {
            return vista;
        }
        throw new IllegalArgumentException("vista debe ser 'original' o 'corregida', no '" + vista + "'");
    }
}