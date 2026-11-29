package halley.custodia;

import com.fasterxml.jackson.core.JsonProcessingException;
import com.fasterxml.jackson.databind.DeserializationFeature;
import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.node.ArrayNode;
import com.fasterxml.jackson.databind.node.JsonNodeFactory;
import com.fasterxml.jackson.databind.node.ObjectNode;

import java.time.Instant;
import java.time.ZoneOffset;
import java.time.format.DateTimeFormatter;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Iterator;
import java.util.List;

/**
 * Construye el CONTENIDO CANÓNICO de un registro: un texto JSON único y
 * siempre igual para los mismos datos. Es lo que se firma con SHA-256.
 *
 * <p>¿Por qué hace falta? Un mismo objeto JSON se puede escribir de muchas
 * formas: {"a":1,"b":2} y { "b": 2, "a": 1 } dicen lo mismo, pero sus hashes
 * son distintos. Para que el hash dependa solo de los DATOS, se fijan reglas:
 * <ol>
 *   <li>Las llaves de todo objeto van en orden alfabético (también dentro
 *       de objetos anidados, como la columna {@code datos}).</li>
 *   <li>Sin espacios ni saltos de línea.</li>
 *   <li>Las fechas en UTC con formato fijo de 6 decimales
 *       ({@code 2041-06-14T01:20:33.000000Z}), que es la precisión de
 *       PostgreSQL.</li>
 *   <li>Los decimales se leen como BigDecimal para no perder ni inventar
 *       dígitos (12.0 sigue siendo "12.0", no 12 ni 11.9999).</li>
 * </ol>
 * Las reglas están documentadas en docs/formato_hash.md.
 *
 * <p>Esta clase no toca la base de datos: recibe valores ya leídos. Así se
 * puede probar sola (pruebas unitarias) y es segura entre hilos, porque
 * ObjectMapper, una vez configurado, se puede compartir.
 */
public final class Canonico {

    /**
     * Fábrica de nodos JSON que conserva los decimales EXACTOS. Sin esto,
     * Jackson "normaliza" 12.0 a 12, y el hash dependería de ese detalle.
     */
    private static final JsonNodeFactory NODOS = JsonNodeFactory.withExactBigDecimals(true);

    /** ObjectMapper compartido. Configurado una vez; después solo se lee. */
    private static final ObjectMapper JSON = new ObjectMapper()
            .enable(DeserializationFeature.USE_BIG_DECIMAL_FOR_FLOATS)
            .setNodeFactory(NODOS);

    /** Formato fijo de fechas: siempre UTC y siempre 6 decimales. */
    private static final DateTimeFormatter FECHA =
            DateTimeFormatter.ofPattern("uuuu-MM-dd'T'HH:mm:ss.SSSSSS'Z'").withZone(ZoneOffset.UTC);

    private Canonico() {
        // Clase utilitaria: no se instancia.
    }

    /** Formatea un instante en el formato canónico de fechas. */
    public static String fecha(Instant instante) {
        return FECHA.format(instante);
    }

    /**
     * Convierte un texto JSON cualquiera a su forma canónica.
     * Sirve para la columna JSONB {@code datos}, cuyo texto puede venir
     * con las llaves en otro orden.
     */
    public static JsonNode leerJson(String texto) {
        try {
            return ordenar(JSON.readTree(texto));
        } catch (JsonProcessingException e) {
            throw new IllegalArgumentException("JSON inválido: " + e.getOriginalMessage(), e);
        }
    }

    /** Escribe un nodo JSON en forma canónica (ordenado y sin espacios). */
    public static String escribir(JsonNode nodo) {
        try {
            // writeValueAsString no agrega espacios ni saltos de línea.
            return JSON.writeValueAsString(ordenar(nodo));
        } catch (JsonProcessingException e) {
            throw new IllegalStateException("No se pudo escribir JSON canónico", e);
        }
    }

    /** Un objeto JSON vacío para ir llenando campo por campo. */
    public static ObjectNode objeto() {
        return NODOS.objectNode();
    }

    /**
     * Devuelve una copia del nodo con las llaves de TODOS los objetos en
     * orden alfabético. Es recursiva: entra en objetos y arreglos anidados.
     * Los arreglos conservan su orden (en un arreglo el orden sí significa algo).
     */
    static JsonNode ordenar(JsonNode nodo) {
        if (nodo.isObject()) {
            List<String> llaves = new ArrayList<>();
            Iterator<String> it = nodo.fieldNames();
            it.forEachRemaining(llaves::add);
            Collections.sort(llaves);   // orden alfabético por código de carácter

            ObjectNode ordenado = NODOS.objectNode();
            for (String llave : llaves) {
                ordenado.set(llave, ordenar(nodo.get(llave)));
            }
            return ordenado;
        }
        if (nodo.isArray()) {
            ArrayNode copia = NODOS.arrayNode();
            for (JsonNode hijo : nodo) {
                copia.add(ordenar(hijo));
            }
            return copia;
        }
        return nodo;   // texto, número, booleano o null: se deja igual
    }
}