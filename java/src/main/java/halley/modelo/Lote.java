package halley.modelo;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.node.JsonNodeFactory;

import java.time.Instant;
import java.time.format.DateTimeParseException;
import java.util.ArrayList;
import java.util.List;

/**
 * Lo que recibe POST /evidencia: una lista de eventos y una de problemas.
 * <pre>
 * { "eventos":   [ {evento}, ... ],
 *   "problemas": [ {problema}, ... ] }
 * </pre>
 * Cualquiera de las dos listas puede faltar o venir vacía (Julia, por
 * ejemplo, envía lecturas sueltas sin problemas).
 *
 * <p>Esta clase solo hace validación de FORMA (que estén los campos
 * obligatorios y que la hora se pueda leer). Las reglas de VALORES
 * permitidos (qué tipos de evento existen, qué estados...) las impone
 * PostgreSQL con sus CHECK, para no tener la misma regla en dos sitios.
 */
public record Lote(List<EventoEntrada> eventos, List<ProblemaEntrada> problemas) {

    public Lote {
        eventos = List.copyOf(eventos);
        problemas = List.copyOf(problemas);
    }

    /**
     * Convierte el JSON recibido en un Lote.
     *
     * @throws IllegalArgumentException con un mensaje que dice exactamente
     *         qué falta y dónde (p. ej. "eventos[2]: falta 'crudo'"), para
     *         que quien envía pueda corregirlo.
     */
    public static Lote desdeJson(JsonNode raiz) {
        if (raiz == null || !raiz.isObject()) {
            throw new IllegalArgumentException("se esperaba un objeto JSON con 'eventos' y/o 'problemas'");
        }
        List<EventoEntrada> eventos = new ArrayList<>();
        int i = 0;
        for (JsonNode e : lista(raiz, "eventos")) {
            eventos.add(evento(e, "eventos[" + i++ + "]"));
        }
        List<ProblemaEntrada> problemas = new ArrayList<>();
        i = 0;
        for (JsonNode p : lista(raiz, "problemas")) {
            problemas.add(problema(p, "problemas[" + i++ + "]"));
        }
        if (eventos.isEmpty() && problemas.isEmpty()) {
            throw new IllegalArgumentException("el lote no trae eventos ni problemas");
        }
        return new Lote(eventos, problemas);
    }

    // ------------------------------------------------------------------
    // Conversión de cada elemento
    // ------------------------------------------------------------------

    private static EventoEntrada evento(JsonNode n, String donde) {
        Instant ts = hora(n, "ts_utc", donde);

        // Si no se indica la precisión, se deduce: con hora es "exacta",
        // sin hora es "desconocida". Una hora aproximada debe declararse.
        String precision = texto(n, "ts_precision");
        if (precision == null) {
            precision = (ts == null) ? "desconocida" : "exacta";
        }

        JsonNode datos = n.get("datos");
        if (datos == null || datos.isNull()) {
            datos = JsonNodeFactory.instance.objectNode();   // {} por defecto
        } else if (!datos.isObject()) {
            throw new IllegalArgumentException(donde + ": 'datos' debe ser un objeto JSON");
        }

        String origen = texto(n, "origen");
        return new EventoEntrada(
                obligatorio(n, "id", donde),
                obligatorio(n, "fuente", donde),
                origen == null ? "archivo" : origen,
                entero(n, "linea"),
                obligatorio(n, "tipo", donde),
                texto(n, "persona_texto"),
                texto(n, "persona_id"),
                texto(n, "tarjeta"),
                texto(n, "modulo"),
                texto(n, "puerta"),
                ts,
                precision,
                entero(n, "ts_margen_min") == null ? 0 : entero(n, "ts_margen_min"),
                texto(n, "ts_original"),
                obligatorio(n, "estado", donde),
                datos,
                obligatorio(n, "crudo", donde));
    }

    private static ProblemaEntrada problema(JsonNode n, String donde) {
        List<String> evidencia = new ArrayList<>();
        for (JsonNode id : lista(n, "evidencia")) {
            if (!id.isTextual()) {
                throw new IllegalArgumentException(donde + ": 'evidencia' debe ser una lista de ids de texto");
            }
            evidencia.add(id.asText());
        }
        return new ProblemaEntrada(
                obligatorio(n, "id", donde),
                obligatorio(n, "fuente", donde),
                entero(n, "linea"),
                obligatorio(n, "tipo", donde),
                obligatorio(n, "descripcion", donde),
                texto(n, "crudo"),
                obligatorio(n, "severidad", donde),
                evidencia);
    }

    // ------------------------------------------------------------------
    // Utilidades de lectura de campos
    // ------------------------------------------------------------------

    /** Devuelve el arreglo del campo, o una lista vacía si no existe. */
    private static Iterable<JsonNode> lista(JsonNode n, String campo) {
        JsonNode v = n.get(campo);
        if (v == null || v.isNull()) {
            return List.of();
        }
        if (!v.isArray()) {
            throw new IllegalArgumentException("'" + campo + "' debe ser una lista");
        }
        return v;
    }

    /** Texto del campo, o null si falta, es null o está vacío. */
    private static String texto(JsonNode n, String campo) {
        JsonNode v = n.get(campo);
        if (v == null || v.isNull()) {
            return null;
        }
        String s = v.asText();
        return s.isEmpty() ? null : s;
    }

    private static String obligatorio(JsonNode n, String campo, String donde) {
        String v = texto(n, campo);
        if (v == null) {
            throw new IllegalArgumentException(donde + ": falta '" + campo + "'");
        }
        return v;
    }

    private static Integer entero(JsonNode n, String campo) {
        JsonNode v = n.get(campo);
        return (v == null || v.isNull()) ? null : v.asInt();
    }

    /** Lee una hora ISO 8601 en UTC, por ejemplo "2041-06-14T01:20:33Z". */
    private static Instant hora(JsonNode n, String campo, String donde) {
        String v = texto(n, campo);
        if (v == null) {
            return null;
        }
        try {
            return Instant.parse(v);
        } catch (DateTimeParseException e) {
            throw new IllegalArgumentException(
                    donde + ": '" + campo + "' no es una hora UTC ISO 8601 (ej. 2041-06-14T01:20:33Z): " + v);
        }
    }
}