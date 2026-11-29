package halley.modelo;

import com.fasterxml.jackson.databind.JsonNode;

import java.time.Instant;

/**
 * Un evento de evidencia tal como llega por HTTP (desde Haskell o Julia),
 * ya validado y listo para insertarse en la tabla {@code evidencia}.
 *
 * <p>Es un {@code record}: inmutable. Una vez creado no cambia, así que se
 * puede pasar entre hilos sin cuidado especial.
 *
 * <p>Los campos que pueden faltar en el JSON son {@code null}
 * (por ejemplo, un mensaje de radio no tiene tarjeta ni puerta).
 */
public record EventoEntrada(
        String id,
        String fuente,
        String origen,          // archivo | vivo | derivada
        Integer linea,
        String tipo,
        String personaTexto,    // el nombre como apareció: "doc", "Luka"
        String personaId,       // identidad canónica, si se resolvió
        String tarjeta,
        String modulo,
        String puerta,
        Instant tsUtc,
        String tsPrecision,     // exacta | aproximada | desconocida
        int tsMargenMin,
        String tsOriginal,
        String estado,          // valido | sospechoso | ambiguo | duplicado | corrupto
        JsonNode datos,         // campos propios de cada tipo de evento
        String crudo) {
}