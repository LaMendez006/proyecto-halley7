package halley.custodia;

import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.HexFormat;

/**
 * Cálculo de hashes SHA-256 para la cadena de custodia.
 *
 * <p>Usa {@link MessageDigest}, que viene en el JDK (no es una librería
 * externa). Devuelve el hash en hexadecimal en minúsculas, 64 caracteres,
 * que es exactamente el formato que exige la columna {@code cadena.hash}.
 */
public final class Sha256 {

    /**
     * Hash anterior del PRIMER eslabón de la cadena ("génesis"): 64 ceros.
     * Como no hay un registro anterior, se usa este valor fijo y conocido.
     */
    public static final String GENESIS = "0".repeat(64);

    private Sha256() {
        // Clase utilitaria: no se instancia.
    }

    /**
     * SHA-256 de un texto, codificado en UTF-8, como hexadecimal.
     * Fijar UTF-8 es importante: si cada equipo usara la codificación por
     * defecto de su sistema (Windows suele usar otra), los hashes de un
     * texto con tildes ("Valcárcel") no coincidirían.
     */
    public static String hex(String texto) {
        try {
            // Se pide una instancia nueva en cada llamada: MessageDigest NO
            // es seguro entre hilos, y así cada hilo tiene la suya.
            MessageDigest md = MessageDigest.getInstance("SHA-256");
            byte[] resumen = md.digest(texto.getBytes(StandardCharsets.UTF_8));
            return HexFormat.of().formatHex(resumen);   // minúsculas por defecto
        } catch (NoSuchAlgorithmException e) {
            // Todo JDK está obligado a traer SHA-256, así que esto no debería
            // pasar nunca; si pasa, es un problema de la instalación de Java.
            throw new IllegalStateException("El JDK no tiene SHA-256", e);
        }
    }

    /**
     * Hash de un eslabón de la cadena:
     * <pre>  hash = SHA-256( hash_anterior + contenido_canonico )</pre>
     * Al incluir el hash anterior, cada eslabón depende de TODOS los
     * anteriores: cambiar un registro viejo rompe su eslabón y deja de
     * cuadrar con el siguiente.
     */
    public static String eslabon(String hashAnterior, String contenidoCanonico) {
        return hex(hashAnterior + contenidoCanonico);
    }
}