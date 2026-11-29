package halley.persistencia;

import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.SQLException;
import java.util.Properties;

/**
 * Abre conexiones a PostgreSQL con los datos de config/halley.env
 * (que run.sh exporta como variables de entorno).
 *
 * <p>Se abre una conexión NUEVA por operación y se cierra al terminar.
 * Las conexiones JDBC no se deben compartir entre hilos, y así cada hilo
 * del servidor tiene la suya. Para el volumen de este proyecto no hace
 * falta un pool de conexiones (decisión registrada en la bitácora).
 */
public final class BaseDatos {

    private final String url;
    private final Properties propiedades = new Properties();

    public BaseDatos(String host, int puerto, String base, String usuario, String clave) {
        this.url = "jdbc:postgresql://" + host + ":" + puerto + "/" + base;
        propiedades.setProperty("user", usuario);
        propiedades.setProperty("password", clave);
        // Nombre que aparece en pg_stat_activity: ayuda a ver quién está conectado.
        propiedades.setProperty("ApplicationName", "halley-java");
    }

    /** Construye la conexión a partir de las variables HALLEY_DB_*. */
    public static BaseDatos desdeEntorno() {
        return new BaseDatos(
                variable("HALLEY_DB_HOST", "localhost"),
                Integer.parseInt(variable("HALLEY_DB_PORT", "5432")),
                variable("HALLEY_DB_NAME", "halley7"),
                variable("HALLEY_DB_USER", "halley"),
                variable("HALLEY_DB_PASSWORD", ""));
    }

    /** Abre una conexión nueva. Quien la pide debe cerrarla (try-with-resources). */
    public Connection conectar() throws SQLException {
        return DriverManager.getConnection(url, propiedades);
    }

    /** La URL sin la clave, para mensajes de log. */
    public String url() {
        return url;
    }

    private static String variable(String nombre, String porDefecto) {
        String v = System.getenv(nombre);
        return (v == null || v.isBlank()) ? porDefecto : v.trim();
    }
}