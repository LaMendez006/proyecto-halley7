package halley.modelo;

import com.fasterxml.jackson.databind.JsonNode;

import java.time.Instant;
import java.time.format.DateTimeParseException;
import java.util.Set;

/**
 * Una corrección que envía una agencia sobre un registro de evidencia.
 * <pre>
 * {"evidencia_id":"tarj-000004", "campo":"ts_utc",
 *  "valor_nuevo":"2041-06-14T01:17:33Z",
 *  "motivo":"reloj del lector P4 adelantado 3 minutos", "autor":"agencia-chile"}
 * </pre>
 *
 * <p><b>La evidencia original nunca se modifica</b> (criterio 9): la
 * corrección se guarda aparte, como una versión nueva de UN campo, y la vista
 * corregida la aplica al leer. Así el sistema puede responder con la
 * evidencia original o con la corregida.
 *
 * <p>Esta clase valida la FORMA del valor según el campo (una hora debe ser
 * ISO UTC; un estado, uno de los cinco permitidos). Que la persona, la
 * tarjeta o el módulo existan lo comprueba el almacén contra la base.
 *
 * @param evidenciaId registro que se corrige
 * @param campo       uno de los campos corregibles
 * @param valorNuevo  el valor nuevo, como texto
 * @param motivo      por qué se corrige (obligatorio: queda en la bitácora del caso)
 * @param autor       agencia o investigador que envía la corrección
 */
public record Correccion(String evidenciaId, String campo, String valorNuevo, String motivo, String autor) {

    /** Campos que se pueden corregir (los mismos del CHECK de la tabla correcciones). */
    public static final Set<String> CAMPOS = Set.of("ts_utc", "persona_id", "tarjeta_codigo", "modulo_id", "estado");

    /** Estados válidos de un registro (los mismos del CHECK de la tabla evidencia). */
    public static final Set<String> ESTADOS = Set.of("valido", "sospechoso", "ambiguo", "duplicado", "corrupto");

    /**
     * Lee y valida el JSON de una corrección.
     *
     * @throws IllegalArgumentException con el motivo exacto (el servidor: 400)
     */
    public static Correccion desdeJson(JsonNode n) {
        if (n == null || !n.isObject()) {
            throw new IllegalArgumentException("se esperaba un objeto JSON con la corrección");
        }
        String evidenciaId = obligatorio(n, "evidencia_id");
        String campo = obligatorio(n, "campo");
        String valor = obligatorio(n, "valor_nuevo");
        String motivo = obligatorio(n, "motivo");
        String autor = obligatorio(n, "autor");

        if (!CAMPOS.contains(campo)) {
            throw new IllegalArgumentException("campo no corregible: '" + campo + "'; use uno de " + CAMPOS);
        }
        if (campo.equals("ts_utc")) {
            try {
                valor = Instant.parse(valor).toString();   // se guarda normalizado: 2041-06-14T01:17:33Z
            } catch (DateTimeParseException e) {
                throw new IllegalArgumentException("valor_nuevo de ts_utc debe ser una hora UTC ISO 8601 (ej. 2041-06-14T01:17:33Z)");
            }
        }
        if (campo.equals("estado") && !ESTADOS.contains(valor)) {
            throw new IllegalArgumentException("estado no válido: '" + valor + "'; use uno de " + ESTADOS);
        }
        return new Correccion(evidenciaId, campo, valor, motivo, autor);
    }

    private static String obligatorio(JsonNode n, String campo) {
        JsonNode v = n.get(campo);
        String s = (v == null || v.isNull()) ? "" : v.asText().trim();
        if (s.isEmpty()) {
            throw new IllegalArgumentException("falta '" + campo + "'");
        }
        return s;
    }
}
