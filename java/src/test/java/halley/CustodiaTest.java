package halley.custodia;

import com.fasterxml.jackson.databind.node.ObjectNode;
import org.junit.jupiter.api.Test;

import java.time.Instant;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNotEquals;

/** Pruebas unitarias de SHA-256 y del contenido canónico (no usan la BD). */
class CustodiaTest {

    @Test
    void sha256DeTextoConocido() {
        // Vector de prueba estándar: SHA-256("abc") según FIPS 180-2.
        assertEquals("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
                Sha256.hex("abc"));
    }

    @Test
    void sha256UsaUtf8() {
        // Con otra codificación, la "á" daría otros bytes y otro hash.
        // Valor calculado aparte con:  printf 'Valcárcel' | sha256sum
        assertEquals("c685880a6f2d73c5571074a9413aef1c744f3ecf30ac6833f345aee04b4b7b8d",
                Sha256.hex("Valcárcel"));
        assertNotEquals(Sha256.hex("Valcarcel"), Sha256.hex("Valcárcel"));
    }

    @Test
    void elGenesisSonSesentaYCuatroCeros() {
        assertEquals(64, Sha256.GENESIS.length());
        assertEquals("", Sha256.GENESIS.replace("0", ""));
    }

    @Test
    void elOrdenDeLasLlavesNoCambiaElCanonico() {
        String a = Canonico.escribir(Canonico.leerJson("{\"b\":2,\"a\":{\"z\":1,\"y\":[3,1]}}"));
        String b = Canonico.escribir(Canonico.leerJson("{ \"a\": { \"y\": [3, 1], \"z\": 1 }, \"b\": 2 }"));
        assertEquals("{\"a\":{\"y\":[3,1],\"z\":1},\"b\":2}", a);
        assertEquals(a, b);
    }

    @Test
    void losDecimalesNoPierdenDigitos() {
        // La temperatura 12.0 debe seguir siendo "12.0" y -38.2 no puede
        // convertirse en -38.199999...
        assertEquals("{\"celsius\":12.0,\"otro\":-38.2}",
                Canonico.escribir(Canonico.leerJson("{\"otro\":-38.2,\"celsius\":12.0}")));
    }

    @Test
    void lasFechasSiempreEnUtcConSeisDecimales() {
        assertEquals("2041-06-14T01:20:33.000000Z",
                Canonico.fecha(Instant.parse("2041-06-14T01:20:33Z")));
    }

    @Test
    void cambiarUnDatoCambiaElHashDelEslabon() {
        ObjectNode registro = Canonico.objeto();
        registro.put("id", "tarj-000004");
        registro.put("crudo", "2041-06-14T01:20:33,IV-07,P4,LAB-B,GEN,OK");
        String original = Sha256.eslabon(Sha256.GENESIS, Canonico.escribir(registro));

        registro.put("crudo", "2041-06-14T01:21:33,IV-07,P4,LAB-B,GEN,OK");   // un minuto distinto
        String alterado = Sha256.eslabon(Sha256.GENESIS, Canonico.escribir(registro));

        assertNotEquals(original, alterado);
    }
}