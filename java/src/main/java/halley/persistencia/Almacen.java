package halley.persistencia;

import halley.modelo.Lote;
import halley.modelo.ResultadoLote;

/**
 * Dónde se guarda la evidencia.
 *
 * <p>Es una INTERFAZ: el servidor HTTP solo conoce este contrato y no sabe
 * que detrás hay PostgreSQL. Eso permite probar el servidor con un almacén
 * falso en memoria (sin base de datos) y cambiar la implementación sin
 * tocar el resto del código.
 */
public interface Almacen {

    /**
     * Guarda un lote completo en una sola transacción: o entra todo o no
     * entra nada. Cada registro nuevo agrega su eslabón a la cadena de hashes.
     *
     * @throws AlmacenException si la base rechaza el lote (dato inválido,
     *         referencia inexistente) o no está disponible
     */
    ResultadoLote guardar(Lote lote) throws AlmacenException;
}