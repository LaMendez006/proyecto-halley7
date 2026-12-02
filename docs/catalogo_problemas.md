# Catálogo de problemas de las fuentes — Halley-7

Responsable principal: Integrante 1 (C1). Los Integrantes 2 y 3 revisan las
secciones de Java/BD y Prolog/Julia.

Regla del proyecto: **un dato problemático no se borra**. Se conserva el
texto crudo, se registra el problema y, cuando corresponde, el evento queda
con estado `corrupto`, `duplicado`, `sospechoso` o `ambiguo`.

## Resumen

La versión actual de Haskell procesa los ocho archivos y registra:

- 57 eventos (incluye eventos corruptos y sospechosos).
- 13 problemas de fuente/validación.
- 56 eventos en la línea de tiempo (los corruptos quedan fuera).
- 1 intervalo sin datos: 01:40–02:15.

## Problemas registrados

| # | Fuente | Línea | Texto o dato | Tipo | Tratamiento | Evidencia |
|---|---:|---|---|---|---|---|
| 1 | `tarjetas.csv` | 6 | `2041-06-14T01:20:33,IV-07,P4,LAB-B,GEN,OK` | `duplicado` | Se conserva el evento de la línea 5; la línea 6 se registra como problema y no genera otro evento. | `tarj-000005` |
| 2 | `tarjetas.csv` | 8 | `2041-06-14T0#:4?:1?,AK-0?,P2,DO` | `corrupto` | Se guarda como evento `AccesoIlegible` con estado `corrupto`; no se usa como prueba. | `tarj-000008` |
| 3 | `tarjetas.csv` | 9 | `2041-06-14T01:39:47,LP-04,P7,GEN,ALM,OK` | `tarjeta_sospechosa` | LP-04 fue reportada perdida el 12/06. El evento queda sospechoso y no ubica a Petrov. | `tarj-000009` |
| 4 | `presencia.csv` | 1 | `hora;modulo;personas` | `separador_distinto` | Se registra una vez que la fuente usa `;`; el parser usa ese separador. | — |
| 5 | `presencia.csv` | 5 | `01.30;LAB_B;0` | `modulo_nombre_alterno` | Se normaliza `LAB_B` a `LAB-B` y se conserva el evento. | `pres-000005` |
| 6 | `radio.txt` | 8 | `[02:23] jefe: Volvió la energía. ¿Alguien ha visto a Irene?` | `alias_usado` | `jefe` se resuelve como Okafor y se registra el alias. | `rad-000008` |
| 7 | `radio.txt` | 10 | `[02:31] Luka: Durante el corte escuché la puerta exterior...` | `alias_usado` | `Luka` se resuelve como Petrov y se registra el alias. | `rad-000010` |
| 8 | `bitacora.txt` | 4 | `13/06 - Día 5. La doctora Valcárcel insiste...` | `alias_usado` | «la doctora» se resuelve por el apellido Valcárcel; se registra el alias usado. | `bit-000004` |
| 9 | `bitacora.txt` | 6 | `14/06 - Día 6, 01:50 aprox. ... el doc está con ella.` | `alias_ambiguo` | «el doc» queda ambiguo entre Vidal y Valcárcel; no se elige uno. | `bit-000006` |
| 10 | `bitacora.txt` | 8 | `14/06 - Día 6, 03:00. Irene no aparece...` | `alias_usado` | «Irene» se resuelve como Valcárcel y se registra el alias. | `bit-000008` |
| 11 | `energia.json` | 2 | Energía 01:40; radio 01:47; bitácora 01:50 aprox. | `contradiccion` | Se registra el corte con las tres evidencias; no se elige una hora como única. | `ene-000002`, `rad-000006`, `bit-000006` |
| 12 | `energia.json` | 3 | Energía 02:15; radio 02:23 | `contradiccion` | Se registran las dos horas de restablecimiento. | `ene-000003`, `rad-000008` |
| 13 | `energia.json` | 2 | «RAD continua con baterías» vs «Sigo sin luz aquí en radio» | `contradiccion` | Se conservan ambas versiones: energía y radio. | `ene-000002`, `rad-000007` |

## Casos especiales que no se registran como problema

Estos datos son válidos, pero requieren una decisión de interpretación:

| Fuente | Dato | Decisión |
|---|---|---|
| `presencia.csv` | `01.40;*;SIN_ENERGIA` | Evento `PresenciaSinEnergia`; no se inventa un módulo para `*`. |
| `tarjetas.csv` | `DENEGADO` de DV-02 en P4 | Evento válido con resultado `Denegado`; no es un dato corrupto. |
| `presencia.csv` | Horas `01.30` y `02.20` | Se normalizan a UTC; el formato se documenta en el problema de separador. |
| `temperatura.csv` | Epoch `2254786200`, etc. | Se convierten a UTC; no se guarda el epoch como si fuera una hora ISO. |
| `radio.txt` | Mensaje de 00:52 partido en dos líneas | Se une al mensaje anterior; la línea 3 no genera un evento aparte. |
| `bitacora.txt` | Entradas sin hora del 12/06 y 13/06 | Se guardan al mediodía de su fecha, con `ts_precision = "aproximada"` y margen de 12 horas; el texto original se conserva en `ts_original` (ver la tabla de correcciones de integración más abajo). |
| `estacion.csv` | P8 con palanca de emergencia | Se modela en Prolog como `palanca_sin_registro(p8)`; no es un problema de la fuente. |

## Correcciones después de la integración

Estas correcciones no agregan problemas nuevos: cambian la interpretación de
datos que ya estaban registrados.

| Caso | Antes | Ahora |
|---|---|---|
| Radio y módulo | Todos los mensajes tenían `modulo: RAD`. | Solo Petrov (radiooperador) queda en RAD. Vidal dice «voy para dormitorios» y queda en DOR. Okafor, Ruiz y Luka quedan sin módulo salvo que el texto diga dónde están. |
| Acceso denegado | `tarj-000013` quedaba en GEN. | Queda en LAB-B, que es donde estaba Vidal al ser rechazada la puerta P4. |
| Pérdida de tarjeta | La nota del 12/06 no traía datos para Prolog. | `datos.tarjeta_perdida = "LP-04"` y `datos.perdida_desde = "2041-06-12T00:00:00Z"`. |
| Menciones | No se pasaban a Prolog. | `datos.menciones` incluye a la doctora en LAB-B (00:52), a Irene en GEN a la 01:30 (02:24) y a Okafor, doc y Kimura en COM (01:50). |
| Notas del 12/06 y 13/06 | Quedaban con hora desconocida. | Se guardan al mediodía de su fecha con margen de 12 horas y `ts_precision = "aproximada"`. |

## Trampa del enunciado no presente en el archivo actual

El plan menciona una línea fusionada de presencia:

```text
DOR;201.30;LAB-A;0
```

Esa línea **no aparece en `data/entrada/presencia.csv` actual**, pero el
parser la soporta y la prueba con un fixture. La interpretación elegida es:

```text
01.30;DOR;2
01.30;LAB-A;0
```

Se generan dos eventos, se registra `linea_fusionada` y ambos quedan en
estado `sospechoso`.

## Cómo se conserva la evidencia

- `crudo` guarda el texto original (sin `\r` de Windows).
- Los eventos corruptos conservan su línea y su problema asociado.
- Los duplicados conservan la primera aparición y citan su id.
- Las contradicciones citan **todos** los ids implicados.
- Los problemas nunca se eliminan al corregir un dato: una corrección se
  guarda como versión aparte en la base.

## Pruebas

- `cabal exec ghci -- -isrc test/Spec.hs -e main`: 109 pruebas.
- `salida/problemas.json`: 13 problemas.
- `salida/timeline.json`: 56 eventos y 1 intervalo sin datos.
- Los casos de duplicado, corrupción, alias, línea fusionada y
  contradicciones tienen pruebas específicas en `haskell/test/Spec.hs`.
