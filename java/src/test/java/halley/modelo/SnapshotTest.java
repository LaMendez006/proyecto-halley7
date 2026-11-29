package halley.modelo;

import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;

/** Pruebas de la validación de vistas del snapshot. */
class SnapshotTest {

    @Test
    void aceptaLasDosVistas() {
        assertEquals("original", Snapshot.validarVista("original"));
        assertEquals("corregida", Snapshot.validarVista("corregida"));
    }

    @Test
    void rechazaOtraVista() {
        assertThrows(IllegalArgumentException.class, () -> Snapshot.validarVista("todas"));
        assertThrows(IllegalArgumentException.class, () -> Snapshot.validarVista(null));
    }
}