package halley.persistencia;

import halley.custodia.ResultadoVerificacion;
import halley.modelo.ConsultaGuardada;
import halley.modelo.Correccion;
import halley.modelo.Lote;
import halley.modelo.RegistroConsulta;
import halley.modelo.ResultadoCorreccion;
import halley.modelo.ResultadoLote;
import halley.modelo.Snapshot;

import java.util.List;
import java.util.Optional;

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

    /**
     * Snapshot VIGENTE: toda la evidencia hasta el último eslabón de la
     * cadena en este momento.
     *
     * @param vista "original" o "corregida"
     * @throws IllegalArgumentException si la vista no es válida
     * @throws AlmacenException si la base no está disponible
     */
    Snapshot snapshot(String vista) throws AlmacenException;

    /**
     * Snapshot PASADO: la evidencia tal como estaba cuando la cadena llegaba
     * al eslabón {@code version}. Con la misma versión y la misma vista
     * devuelve siempre exactamente lo mismo, aunque después hayan llegado
     * más datos o correcciones. Sirve para reconstruir respuestas pasadas.
     */
    Snapshot snapshot(long version, String vista) throws AlmacenException;

    /**
     * Guarda una consulta y su respuesta en una sola transacción, cada una
     * con su eslabón en la cadena de hashes, más los vínculos con la
     * evidencia que cita la respuesta.
     *
     * @return seq del último eslabón (el de la respuesta)
     * @throws AlmacenException si la base rechaza el registro (por ejemplo,
     *         la respuesta cita evidencia que no existe) o no está disponible
     */
    long guardarConsulta(RegistroConsulta registro) throws AlmacenException;

    /**
     * Recalcula toda la cadena de hashes y dice si la evidencia está íntegra
     * o cuál es el primer registro alterado.
     *
     * <p>Es un método {@code default}: un almacén que no sabe verificarse
     * (como los almacenes falsos de las pruebas) no tiene que implementarlo,
     * y responde que la verificación no está disponible.
     *
     * @throws AlmacenException si la base no está disponible
     */
    default ResultadoVerificacion verificar() throws AlmacenException {
        throw new AlmacenException("Este almacén no sabe verificar la cadena", false, null);
    }

    /**
     * Guarda una corrección como una versión nueva de un campo, con su
     * eslabón en la cadena. La fila original de evidencia NO se toca.
     *
     * <p>Método {@code default}, como verificar(): los almacenes falsos de
     * las pruebas no tienen que implementarlo.
     *
     * @throws AlmacenException si el registro no existe o el valor nuevo no
     *         es válido (dato inválido: 400), o si la base no está disponible
     */
    default ResultadoCorreccion corregir(Correccion correccion) throws AlmacenException {
        throw new AlmacenException("Este almacén no acepta correcciones", false, null);
    }

    /**
     * Todos los problemas encontrados en las fuentes, en orden de llegada,
     * cada uno con los ids de la evidencia que lo sustenta. Lo usan la
     * página web y el informe de Julia (GET /problemas).
     *
     * <p>Método {@code default}: los almacenes falsos de las pruebas no
     * tienen que implementarlo.
     *
     * @return un arreglo JSON, como texto
     * @throws AlmacenException si la base no está disponible
     */
    default String problemasJson() throws AlmacenException {
        throw new AlmacenException("Este almacén no lista problemas", false, null);
    }

    /**
     * Todas las consultas guardadas, en orden, cada una con su respuesta
     * (GET /consultas: la página y el informe de Julia).
     *
     * <p>Método {@code default}: los almacenes falsos no tienen que implementarlo.
     */
    default List<ConsultaGuardada> consultas() throws AlmacenException {
        throw new AlmacenException("Este almacén no lista consultas", false, null);
    }

    /** Una consulta guardada por su id (vacío si no existe). */
    default Optional<ConsultaGuardada> consulta(String id) throws AlmacenException {
        throw new AlmacenException("Este almacén no lee consultas", false, null);
    }
}
