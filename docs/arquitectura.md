# Arquitectura — Halley-7

Este documento describe los componentes y el flujo de datos. Las secciones
de Haskell y Julia C6 las mantiene el Integrante 1; Integrante 2 completa
Java/PostgreSQL y Integrante 3 completa Prolog/Julia C3.

## Vista general

```text
data/entrada (8 archivos)
        │
        ▼
   Haskell C1 ───────────────► POST /evidencia ──────────┐
   parsers, identidad,                                    │
   validación, timeline                                   ▼
        │                                         Java C4/C5
        ├──► salida/timeline.json                 servidor HTTP,
        └──► salida/problemas.json                snapshots, cadena SHA-256
                                                        │
                                                        ├──► PostgreSQL
                                                        │
   Julia C3 ───────────────► POST /evidencia ──────────┘
   simulador, cola durable,
   anomalías
                                                        │
   Julia C6 ◄── GET /evidencia, /integridad, ◄──────────┘
   informe          /problemas, /consultas
                                                        │
   Java ◄──────────── POST /preguntar ─────────────► Prolog C2
                                                        │
                                                        └──► respuesta con evidencia
```

## Componentes

| Componente | Capacidad | Responsable | Entrada | Salida |
|---|---|---|---|---|
| Haskell | C1 | Integrante 1 | 8 archivos | eventos, problemas, timeline JSON |
| Prolog | C2 | Integrante 3 | pregunta + snapshot | posible/imposible/no_se_puede_saber |
| Julia en vivo | C3 | Integrante 3 | lecturas del simulador | eventos en vivo |
| Java | C4/C5 | Integrante 2 | HTTP | snapshots, cadena, consultas |
| PostgreSQL | C4/C5 | Integrante 2 | SQL | evidencia solo-anexo |
| Julia informe | C6 | Integrante 1 | API de Java | `informe/informe.html` |

## Haskell (C1)

### Flujo

1. `Main` lee los ocho archivos como bytes UTF-8.
2. `Referencia` construye la tabla de personas, tarjetas y accesos.
3. Los seis parsers producen `[Evento]` y `[Problema]`.
4. `Validacion` cruza fuentes y agrega contradicciones.
5. `Timeline` ordena los eventos válidos y marca `sin_datos`.
6. `Json` serializa eventos y problemas.
7. `Main` escribe `salida/timeline.json` y `salida/problemas.json`.
8. Con `--enviar`, hace `POST /evidencia` a Java con reintentos.

### Decisiones

- Los parsers son puros; los efectos están en `Main`.
- Todo se normaliza a UTC, conservando `ts_original`.
- La identidad ambigua se representa, no se resuelve al azar.
- Los eventos corruptos se conservan, pero no entran a la timeline.
- La ventana sin datos es 01:40–02:15; radio reporta el restablecimiento
  a las 02:23.
- En radio, el módulo es del hablante: solo Petrov queda en RAD; Vidal en
  DOR porque lo dice el texto. Las menciones de otras personas van en
  `datos.menciones`.
- Un acceso DENEGADO conserva el módulo de origen, no el destino.
- Las notas del 12/06 y 13/06 usan fecha aproximada al mediodía.

### Pruebas

- 109 pruebas de hora, identidad, parsers, contradicciones, timeline y JSON.
- Salida real: 57 eventos, 13 problemas, 56 eventos en la timeline.

## Julia C6

### Flujo

1. `generar_informe.jl` consulta Java:
   - `GET /evidencia?vista=corregida`
   - `GET /integridad`
   - `GET /problemas`
   - `GET /consultas` (cada consulta con su respuesta y evidencia)
2. Convierte cada evento a `EvTarjeta`, `EvPresencia`, `EvTemperatura`,
   `EvEnergia`, `EvRadio`, `EvBitacora`, `EvAnomalia` o `EvOtra`.
3. `describir` y `citar` usan despacho múltiple.
4. `generar_html` arma las cinco secciones.
5. El resultado queda en `informe/informe.html`.
6. Si Java no responde, `--offline` usa `salida/`.

### Secciones del informe

1. Resumen.
2. Línea de tiempo con intervalos sin datos.
3. Problemas de las fuentes.
4. Preguntas y respuestas con evidencia.
5. Integridad de la cadena y snapshot usado.

### Pruebas

- 168 pruebas Julia en total.
- 40 pruebas específicas del informe.
- Informe generado con 56 eventos y 13 problemas.

## Java y PostgreSQL (Integrante 2)

### Paquetes y clases

| Paquete | Clases | Responsabilidad |
|---|---|---|
| `http` | `ServidorHttp` | Servidor del JDK con pool fijo de hilos; todas las rutas; página web en `/` |
| `persistencia` | `Almacen` (interfaz), `AlmacenPostgres`, `BaseDatos` | Única puerta a PostgreSQL: lotes, snapshots, consultas, correcciones, verificación |
| `custodia` | `Sha256`, `Canonico`, `LectorCanonico`, `VerificadorCadena` | Cadena de hashes y verificación |
| `modelo` | `Lote`, `EventoEntrada`, `ProblemaEntrada`, `Snapshot`, `Correccion`, `RegistroConsulta`, `ConsultaGuardada` | Datos inmutables (`record`) con validación de forma |
| `razonador` | `Razonador` (interfaz), `ClienteProlog` | Cliente HTTP de Prolog con reintentos y validación |
| `consultas` | `ServicioConsultas`, `Reconstruccion` | Foto, pregunta, guardado y reconstrucción |
| `alertas` | `Vigilante`, `Oyente` | Repreguntar cuando llega evidencia y avisar por SSE |

`Almacen` y `Razonador` son interfaces: las pruebas usan versiones falsas en memoria, y el servidor no sabe que detrás hay PostgreSQL o Prolog.

### Garantías

- **C4 · Consultas consistentes:** cada consulta lee un `Snapshot` en una transacción `REPEATABLE READ`; la versión es el último eslabón de evidencia, problemas o correcciones. Con la misma versión, Prolog (determinista) da la misma respuesta.
- **C4 · Alertas:** `GET /alertas?investigador=...` (SSE); el `Vigilante` corre en su propio hilo y avisa solo a quien hizo la pregunta.
- **C5 · Inmutabilidad:** triggers solo-anexo y permisos `INSERT/SELECT`; correcciones como versiones; vista original o corregida.
- **C5 · Integridad:** cadena SHA-256 global, `GET /integridad`, `scripts/verificar_cadena.sh` y `scripts/demo_manipulacion.sh`.
- **C5 · Trazabilidad:** cada consulta guarda pregunta, versión y vista; `GET /consultas/{id}/reconstruir` la repite sobre el mismo snapshot y compara.

### Pruebas

- 74 pruebas JUnit sin base y 91 con la base de pruebas (`HALLEY_TEST_DB=1`).
- Robustez y concurrencia: `docs/pruebas_robustez.md`.

## Prolog (Integrante 3)

- Grafo de la estación y reglas de acceso/tiempo.
- Evidencia recibida como snapshot, sin `assertz` global.
- Respuestas con `posible`, `imposible` o `no_se_puede_saber`.
- La ventana del apagón y la distinción “falso” vs “no se sabe” están en
  `docs/no_se_puede_saber.md`.

## Comunicación

- HTTP + JSON.
- Java es el servidor central.
- Haskell y Julia C3 envían evidencia a Java.
- Julia C6 lee de Java.
- Java consulta a Prolog.
- Java envía las alertas dirigidas por SSE (`GET /alertas?investigador=...`).
- Contrato completo de cada endpoint: `docs/contrato.md`.

## Riesgos y pendientes

| Riesgo | Mitigación |
|---|---|
| Java caído al generar el informe | `./scripts/generar_informe.sh --offline` usa `salida/` |
| Smart App Control bloquea ejecutables | ejecutar Haskell con GHCi y Julia con `--compiled-modules=no` |
| Repositorio dentro de OneDrive | `run.sh` compila Haskell con `--builddir` fuera del repo; se recomienda mover el repo fuera de OneDrive |
| Haskell no carga los 8 archivos | `run.sh` se detiene con error; no hay demo silenciosamente vacía |
