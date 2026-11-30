# halley-integrador (Haskell, C1)

Integrador de evidencia forense de Halley-7. Esta carpeta corresponde a la
capacidad **C1: integrar la evidencia**.

## Estado de la base

Ya están implementados y probados:

- `Tipos`: fuentes, módulos, puertas, personas, eventos, problemas y sus
  conversiones al contrato de Java/PostgreSQL.
- `Hora`: epoch, `HH.MM`, `HH:MM` e ISO sin zona, todo a `UTCTime`.
- `Persona`: tabla de identidad, alias, tarjetas, tarjeta perdida y accesos.
- `Referencia`: parsers puros de `personal.csv` y `estacion.csv`.
- `Json`: serialización de evento, problema y lote `POST /evidencia`.
- `Codificacion`: lectura explícita de UTF-8 (Windows no usa UTF-8 por
  defecto con `Data.Text.IO.readFile`).
- `Parser.Tarjetas`: lee `tarjetas.csv`, resuelve el dueño de la tarjeta,
  conserva el duplicado como problema, guarda la fila corrupta con estado
  corrupto y marca como sospechoso el uso de LP-04 después de su pérdida.
- `Parser.Presencia`: lee `presencia.csv` con separador `;`, normaliza
  `01.30` a UTC y `LAB_B` a `LAB-B`, conserva `SIN_ENERGIA` y separa la
  línea fusionada en dos eventos documentados.
- `Parser.Temperatura`: lee `temperatura.csv`, convierte el epoch a UTC y
  separa las lecturas `T-ALM` y `T-EXT`; las filas inválidas se conservan
  como eventos corruptos.
- `Parser.Energia`: lee `energia.json` y convierte lecturas de consumo,
  cortes y restablecimientos en eventos con hora UTC y módulos afectados.
- `Parser.Radio`: une mensajes partidos en varias líneas, resuelve el
  hablante y registra los alias `jefe` y `Luka`; una hora inválida deja el
  mensaje como corrupto.
- `Parser.Bitacora`: agrupa entradas partidas, lee `DD/MM`, reconoce horas
  exactas y aproximadas, y registra los alias mencionados sin asignarle una
  persona a la nota.
- `Validacion`: cruza los eventos y registra contradicciones con los ids de
  la evidencia: corte, restablecimiento, RAD con baterías y accesos
  concedidos sin permiso. No modifica los eventos.
- `Timeline`: ordena los eventos por UTC, agrupa por módulo y persona,
  deja las notas sin hora al final y marca la ventana sin datos del apagón
  (01:40–02:15). También serializa la línea de tiempo a JSON.
- `Integrador`: recibe los ocho archivos, ejecuta los parsers, la
  validación y la línea de tiempo, y deja todo listo para escribir o enviar.

## Uso

Desde `haskell/`:

```bash
# Genera ../salida/timeline.json y ../salida/problemas.json
cabal run halley-integrador -- ../data/entrada

# Además envía el lote a Java en http://127.0.0.1:8080/evidencia
cabal run halley-integrador -- ../data/entrada --enviar
```

Opciones: `--entrada DIR`, `--salida DIR`, `--java URL`, `--enviar`,
`--ayuda`.

Si Smart App Control bloquea el ejecutable, se puede ejecutar el mismo flujo
desde GHCi:

```bash
cabal exec ghci -- -isrc app/Main.hs -e main
```

## Comandos de prueba

```bash
cabal build all
cabal exec ghci -- -isrc test/Spec.hs -e main
```

`cabal test` también funciona, pero en este equipo Smart App Control bloquea
el ejecutable de pruebas recién compilado; por eso se usa GHCi.

Las pruebas cubren los parsers, la identidad, las contradicciones, la línea
de tiempo y el lote que espera Java. Sobre los ocho archivos reales se
obtienen 57 eventos, 13 problemas y 56 eventos en la línea de tiempo.

## Decodificación de los archivos

Los ocho archivos de `data/entrada/` están en UTF-8 sin BOM. En Windows,
`Data.Text.IO.readFile` usa la codificación local y rompe los acentos
(`Valcárcel` deja de coincidir con `valcarcel`). Por eso `Main` debe leer
bytes y usar `Codificacion.decodificarUtf8`.
