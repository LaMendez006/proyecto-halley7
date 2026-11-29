package halley;

/**
 * Configuración del servidor, leída de variables de entorno.
 *
 * <p>run.sh carga config/halley.env y exporta sus variables antes de
 * arrancar Java, así que aquí basta con leer System.getenv(). Si una
 * variable no existe se usa un valor por defecto razonable, para poder
 * arrancar también desde el IDE sin configurar nada.
 *
 * <p>Es un {@code record}: una clase inmutable cuyos campos se fijan al
 * crearla y no cambian. Eso importa porque varios hilos la leen a la vez.
 *
 * @param puertoHttp puerto donde escucha el servidor (por defecto 8080)
 * @param hilos      cantidad de hilos que atienden peticiones en paralelo
 */
public record Configuracion(int puertoHttp, int hilos) {

    /** Construye la configuración a partir de las variables de entorno. */
    public static Configuracion desdeEntorno() {
        return new Configuracion(
                entero("HALLEY_JAVA_PORT", 8080),
                entero("HALLEY_JAVA_HILOS", 16));
    }

    /**
     * Lee una variable de entorno como entero.
     * Si falta o no es un número, devuelve el valor por defecto y lo avisa
     * (en vez de fallar en silencio con un valor raro).
     */
    private static int entero(String nombre, int porDefecto) {
        String valor = System.getenv(nombre);
        if (valor == null || valor.isBlank()) {
            return porDefecto;
        }
        try {
            return Integer.parseInt(valor.trim());
        } catch (NumberFormatException e) {
            System.err.printf("Aviso: %s='%s' no es un número; uso %d%n", nombre, valor, porDefecto);
            return porDefecto;
        }
    }
}