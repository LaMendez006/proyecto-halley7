package halley;

import halley.http.ServidorHttp;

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

        ServidorHttp servidor = new ServidorHttp(config.puertoHttp(), config.hilos());
        servidor.iniciar();
        System.out.printf("Halley-7 Java escuchando en http://localhost:%d (%d hilos)%n",
                servidor.puerto(), config.hilos());

        Runtime.getRuntime().addShutdownHook(new Thread(() -> {
            System.out.println("Deteniendo servidor Java...");
            servidor.detener();
        }));
    }
}