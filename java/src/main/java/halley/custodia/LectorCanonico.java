package halley.custodia;

import com.fasterxml.jackson.databind.node.ArrayNode;
import com.fasterxml.jackson.databind.node.ObjectNode;

import java.sql.Connection;
import java.sql.PreparedStatement;
import java.sql.ResultSet;
import java.sql.ResultSetMetaData;
import java.sql.SQLException;
import java.time.OffsetDateTime;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Map;
import java.util.Optional;

/**
 * Lee un registro de una tabla solo-anexo y arma su contenido canónico
 * (ver docs/formato_hash.md).
 *
 * <p>Lo usan DOS partes del sistema, y es importante que sea el mismo
 * código para ambas:
 * <ul>
 *   <li>AlmacenPostgres, justo después de insertar, para calcular el hash.</li>
 *   <li>El verificador de integridad, para recalcularlo y comparar.</li>
 * </ul>
 * Si cada uno armara el contenido a su manera, cualquier diferencia mínima
 * (un espacio, el orden de las llaves) daría una falsa alarma de alteración.
 */
public final class LectorCanonico {

    /**
     * Tablas que entran a la cadena, y la tabla que guarda la evidencia que
     * cita cada una (vacío si no cita evidencia). El nombre de tabla se pega
     * dentro del SQL, por eso SOLO se aceptan los de esta lista: así no hay
     * forma de inyectar SQL por este camino.
     */
    private static final Map<String, Optional<String[]>> TABLAS = Map.of(
            "evidencia",    Optional.empty(),
            "correcciones", Optional.empty(),
            "consultas",    Optional.empty(),
            "problemas",    Optional.of(new String[] {"problema_evidencia", "problema_id"}),
            "respuestas",   Optional.of(new String[] {"respuesta_evidencia", "respuesta_id"}));

    private LectorCanonico() {
        // Clase utilitaria: no se instancia.
    }

    /**
     * Contenido canónico del registro {@code id} de {@code tabla}.
     *
     * @return el JSON canónico, o vacío si el registro no existe (el
     *         verificador lo reporta como eslabón roto)
     */
    public static Optional<String> leer(Connection conn, String tabla, String id) throws SQLException {
        Optional<String[]> relacion = TABLAS.get(tabla);
        if (relacion == null) {
            throw new IllegalArgumentException("Tabla fuera de la cadena: " + tabla);
        }

        ObjectNode obj = Canonico.objeto();
        obj.put("_tabla", tabla);

        try (PreparedStatement ps = conn.prepareStatement("SELECT * FROM " + tabla + " WHERE id = ?")) {
            ps.setString(1, id);
            try (ResultSet rs = ps.executeQuery()) {
                if (!rs.next()) {
                    return Optional.empty();
                }
                // Recorre TODAS las columnas: si en el futuro se agrega una
                // columna a la tabla, entra sola en el hash.
                ResultSetMetaData meta = rs.getMetaData();
                for (int i = 1; i <= meta.getColumnCount(); i++) {
                    agregarColumna(obj, rs, i, meta.getColumnName(i), meta.getColumnTypeName(i));
                }
            }
        }

        // Problemas y respuestas: se agrega la lista de evidencia citada.
        if (relacion.isPresent()) {
            String tablaRel = relacion.get()[0];
            String columnaRel = relacion.get()[1];
            List<String> ids = new ArrayList<>();
            try (PreparedStatement ps = conn.prepareStatement(
                    "SELECT evidencia_id FROM " + tablaRel + " WHERE " + columnaRel + " = ?")) {
                ps.setString(1, id);
                try (ResultSet rs = ps.executeQuery()) {
                    while (rs.next()) {
                        ids.add(rs.getString(1));
                    }
                }
            }
            // Se ordena en Java y NO con ORDER BY: el orden de textos en SQL
            // depende de la configuración regional (collation) de cada
            // instalación, y el hash debe dar igual en cualquier máquina.
            Collections.sort(ids);
            ArrayNode arr = obj.putArray("_evidencia");
            ids.forEach(arr::add);
        }

        return Optional.of(Canonico.escribir(obj));
    }

    /**
     * Pone el valor de una columna en el objeto, convertido según su tipo
     * de PostgreSQL para que siempre se escriba igual.
     */
    private static void agregarColumna(ObjectNode obj, ResultSet rs, int i, String nombre, String tipo)
            throws SQLException {
        switch (tipo) {
            case "timestamptz", "timestamp" -> {
                // getObject(..., OffsetDateTime) devuelve el mismo instante sin
                // importar la zona horaria de la sesión; luego se fija en UTC.
                OffsetDateTime t = rs.getObject(i, OffsetDateTime.class);
                if (t == null) obj.putNull(nombre); else obj.put(nombre, Canonico.fecha(t.toInstant()));
            }
            case "json", "jsonb" -> {
                String json = rs.getString(i);
                if (json == null) obj.putNull(nombre); else obj.set(nombre, Canonico.leerJson(json));
            }
            case "int2", "int4", "int8" -> {
                long v = rs.getLong(i);
                if (rs.wasNull()) obj.putNull(nombre); else obj.put(nombre, v);
            }
            case "numeric" -> obj.put(nombre, rs.getBigDecimal(i));   // put(String, null) escribe null
            case "bool" -> {
                boolean v = rs.getBoolean(i);
                if (rs.wasNull()) obj.putNull(nombre); else obj.put(nombre, v);
            }
            default -> obj.put(nombre, rs.getString(i));   // text, char... (null -> null)
        }
    }
}