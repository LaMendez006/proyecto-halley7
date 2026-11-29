package halley;

import halley.http.ServidorHttp;
import halley.persistencia.AlmacenPostgres;
import halley.persistencia.BaseDatos;
import halley.razonador.ClienteProlog;

/**
 * Punto de entrada del servidor central de Halley-7.
 *
 * <p>Arranca el servidor HTTP y registra un "shutdown hook": un hilo que
 * la JVM ejecuta al recibir la señal de terminar (Ctrl+C o el kill que
 * envía stop.sh). Así el servidor se apaga ordenadamente en vez de cortar
 * peticiones a la mitad.
 */
public final class App {

    private App() {
        // Clase utilitaria: no se instancia.
    }

    public static void main(String[] args) throws Exception {
        Configuracion config = Configuracion.desdeEntorno();

        // La base de datos se configura con las variables HALLEY_DB_*.
        // No se conecta aquí: cada petición abre su conexión. Así el
        // servidor arranca aunque PostgreSQL tarde, y se recupera solo si
        // la base se reinicia (prueba de robustez de la Fase 9).
        BaseDatos bd = BaseDatos.desdeEntorno();
        System.out.println("Base de datos: " + bd.url());

        // Prolog se configura con HALLEY_PROLOG_PORT. Tampoco se conecta aquí:
        // si Prolog no está arriba, las consultas responden 503 y el resto
        // del servidor (recibir evidencia, leer snapshots) sigue funcionando.
        ClienteProlog prolog = ClienteProlog.desdeEntorno();

        ServidorHttp servidor = new ServidorHttp(config.puertoHttp(), config.hilos(),
                new AlmacenPostgres(bd), prolog);
        servidor.iniciar();
        System.out.printf("Halley-7 Java escuchando en http://localhost:%d (%d hilos)%n",
                servidor.puerto(), config.hilos());

        Runtime.getRuntime().addShutdownHook(new Thread(() -> {
            System.out.println("Deteniendo servidor Java...");
            servidor.detener();
        }));
    }
}