package halley.alertas;

/**
 * Quien recibe las alertas de un investigador: en el servidor, una conexión
 * SSE abierta desde la página; en las pruebas, una lista en memoria.
 */
@FunctionalInterface
public interface Oyente {

    /**
     * Envía un evento.
     *
     * @param evento nombre del evento SSE ("alerta", "conectado"), o null
     *               para un latido (un comentario vacío que solo comprueba
     *               que la conexión sigue abierta)
     * @param json   el contenido, en JSON (null en un latido)
     * @return false si el oyente ya no está (la página se cerró): el
     *         vigilante lo quita de la lista
     */
    boolean enviar(String evento, String json);
}
