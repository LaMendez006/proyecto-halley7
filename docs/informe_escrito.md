# Proyecto Halley-7 · Informe escrito

**Paradigmas del Lenguaje 2026-03** · Docente: John Harold Morales Vélez

**Autores:** Camila Méndez (Integrante 1: Haskell C1 y Julia C6) · Sebastián Villaneda (Integrante 2: Java C4 y C5, PostgreSQL) · Milerick Henao (Integrante 3: Prolog C2 y Julia C3)

**Repositorio:** `github.com/LaMendez006/proyecto-halley7` · Versión del informe: 1 de diciembre de 2026

---

## 1. Arquitectura del sistema

Halley-7 es un sistema forense de cinco tecnologías que se comunican por **HTTP con JSON**, sin intervención manual. Java es el servidor central: es el único que escribe en la base de datos, y todos los demás componentes le envían evidencia o le piden datos. Las alertas a los investigadores viajan por **Server-Sent Events (SSE)**.

![Componentes y comunicación](img/arquitectura.svg)

| Componente | Puerto | Capacidad | Entrada | Salida |
|---|---:|---|---|---|
| Haskell (`haskell/`) | — (línea de comandos) | **C1** Integrar la evidencia | Los 8 archivos de `data/entrada` | Lote de eventos y problemas a `POST /evidencia`; `salida/timeline.json` y `salida/problemas.json` |
| Prolog (`prolog/`) | 8082 | **C2** Responder a los investigadores | `POST /preguntar` con la pregunta y el snapshot | `posible`, `imposible` o `no_se_puede_saber`, con razón y evidencia citada |
| Julia (`julia/`, receptor) | 8083 | **C3** Recibir la estación en vivo | `POST /lectura` del simulador | Eventos y anomalías a `POST /evidencia`, con cola durable |
| Java (`java/`) | 8080 | **C4** Varios investigadores y **C5** Custodia | Lotes, preguntas, correcciones | Snapshots, respuestas guardadas, alertas SSE, verificación, página web |
| Julia (`julia/`, informe) | — (línea de comandos) | **C6** Informe del caso | `GET` a Java | `informe/informe.html` |
| PostgreSQL | 5432 | Persistencia solo-anexo | JDBC desde Java | Tablas, vista corregida, función de snapshot |

**Arranque.** `./run.sh` carga `config/halley.env`, comprueba que PostgreSQL responda (y lo intenta arrancar), crea o actualiza la base con `scripts/setup_db.sh` (idempotente), compila Java, arranca Java, Prolog y Julia, espera sus `/ping` y ejecuta Haskell sobre los ocho archivos. Si Haskell falla, se detiene con error, porque sin los ocho archivos la demostración no responde el caso. `./stop.sh` detiene todo. Docker se descartó (ver bitácora, 14 de noviembre).

**Flujo de una pregunta.** El investigador pregunta en la página → Java toma un **snapshot** de la evidencia (una foto inmutable con número de versión) → se lo envía a Prolog con la pregunta → Prolog razona y responde con la evidencia que sostiene la respuesta → Java guarda la consulta y la respuesta en la cadena de hashes y la devuelve → el **vigilante** recuerda la pregunta, y si después llega evidencia que cambia la respuesta, le envía una alerta solo a ese investigador.

## 2. Por qué cada lenguaje asumió su capacidad

La regla del enunciado es que cada lenguaje sea dueño de una capacidad completa: si se quita, el sistema la pierde.

| Lenguaje | Capacidad | Justificación desde el paradigma | Si se quita… |
|---|---|---|---|
| **Haskell** (funcional puro) | C1 | Integrar seis formatos distintos es una **transformación de datos**: texto → eventos tipados. Los **tipos algebraicos** obligan a representar los casos difíciles en vez de ocultarlos (`Exacta`, `Aproximada`, `Desconocida` para la hora; `Conocida`, `Ambigua [vidal, valcarcel]` para una persona). Los parsers son **funciones puras** que devuelven `([Problema], [Evento])`: una línea mala nunca lanza una excepción ni se pierde, se vuelve un dato. Los efectos (leer archivos, HTTP) solo ocurren en `Main`. Eso hace que cada regla se pruebe con un caso aislado (109 pruebas). | No hay línea de tiempo ni registro de problemas: nadie lee los ocho archivos. |
| **Prolog** (lógico) | C2 | Las preguntas son **consultas sobre lo que es posible**: "¿quién pudo estar en ALM entre 01:50 y 02:00?". Los hechos (grafo, accesos por tarjeta, evidencia) y las reglas (movimiento, tiempo mínimo, acceso) se expresan directamente; la **unificación y el backtracking** exploran todas las posibilidades. La búsqueda de rutas lleva la lista de visitados, así **termina aunque el anillo tenga ciclos**. Se distingue explícitamente "falso" de "no se puede saber": no se usa negación por falla como prueba de ausencia, porque durante el apagón no hay registros. La evidencia llega como parámetro (snapshot), sin `assertz` global. | Nadie responde las preguntas: Java no tiene reglas propias y no debe tenerlas. |
| **Java** (orientado a objetos y concurrente) | C4 y C5 | Atender a varios investigadores a la vez y custodiar la evidencia exige **estado compartido controlado**: un pool fijo de hilos, objetos inmutables (`record Snapshot`), transacciones, candados y un hilo propio para el vigilante. Las **interfaces** `Almacen` y `Razonador` separan el servidor de PostgreSQL y de Prolog, y permiten probarlo con objetos falsos. La custodia usa `MessageDigest` (SHA-256) y JDBC, bibliotecas permitidas por el enunciado. | No hay concurrencia consistente, ni custodia, ni alertas, ni base de datos. |
| **Julia** (despacho múltiple y numérico) | C3 y C6 | En vivo, cada clase de lectura es un **tipo** (`LecturaTemperatura`, `LecturaPresencia`, `LecturaTarjeta`) y `clave`, `tipo_evento` y `campos_evento` tienen un método por tipo: agregar una clase de lectura es un `struct` y tres métodos, sin tocar ningún `if`. Las **tareas** (`@async`) atienden el receptor mientras el simulador duerme, y el detector de anomalías aprovecha el cálculo numérico (ventana, promedio y salto brusco). En el informe, `describir` y `citar` usan despacho múltiple por tipo de evidencia (`EvTarjeta`, `EvRadio`, …). | No llegan lecturas en vivo ni anomalías, y no hay informe del caso. |
| **PostgreSQL** | Persistencia | Llaves foráneas para un modelo con relaciones correctas, **triggers** que impiden modificar la evidencia, permisos por rol, JSONB para los datos propios de cada fuente y transacciones `REPEATABLE READ` para los snapshots. | — (es la base de datos elegida por el grupo). |

## 3. Protocolo de comunicación

Todos los mensajes son JSON sobre HTTP; las horas van en **ISO 8601 UTC con `Z`**. El detalle completo de cada endpoint está en `docs/contrato.md`.

| De → a | Endpoint | Contenido | Respuestas y reglas |
|---|---|---|---|
| Haskell → Java | `POST /evidencia` | `{"eventos":[...],"problemas":[...]}` | 200 (resumen) · 400 dato inválido: no reintentar · 503 base caída: reintentar. Un id repetido se ignora, así un reintento no duplica. |
| Julia C3 → Java | `POST /evidencia` | Lecturas en vivo (`origen: vivo`) y anomalías (`origen: derivada`) | Igual que arriba; la lectura solo se confirma en la cola con 200. Ids deterministas (sensor + hora). |
| Simulador → Julia | `POST /lectura` | `{"tipo","ts_utc" o "epoch", …}` | 202 cuando quedó escrita en la cola durable. |
| Navegador → Java | `POST /consultas` | `{"investigador","vista","pregunta":{...}}` | 200 con `consulta_id`, `snapshot_version` y la respuesta · 400 · 502 Prolog respondió algo inválido · 503 Prolog o base caídos (no se guarda nada). |
| Java → Prolog | `POST /preguntar` | La pregunta, `vista`, `snapshot_version` y la evidencia del snapshot | Prolog responde `resultado`, `razon`, `evidencia`, `detalle`, `snapshot_version` y `origen_evidencia`. Java reintenta solo si Prolog no contesta o responde 503, y rechaza respuestas de otro snapshot o con evidencia de ejemplo. |
| Navegador → Java | `GET /alertas?investigador=ana` | Canal SSE | Eventos `conectado` y `alerta` (antes, ahora, evidencia nueva, consulta nueva); latido cada 15 s. |
| Agencia → Java | `POST /correcciones` | `{"evidencia_id","campo","valor_nuevo","motivo","autor"}` | 200 con la versión · 400 · 503. |
| Navegador o Julia C6 → Java | `GET /evidencia`, `/problemas`, `/consultas`, `/consultas/{id}/reconstruir`, `/integridad` | Lectura | La reconstrucción repite la pregunta sobre el snapshot guardado y dice si la respuesta es idéntica. |

**Las cuatro preguntas** (contrato con Prolog): `quien_pudo_estar` (módulo, desde, hasta), `donde_pudo_estar` (persona o alias, hora), `recorrido_posible` (persona, paradas) y `quien_pudo_usar_tarjeta` (tarjeta, hora). Las horas pueden escribirse `01:50`, `01:39:47`, `01.50` o en ISO.

## 4. Modelo de datos

![Modelo de datos](img/modelo_datos.svg)

- **Referencia** (`personas`, `tarjetas`, `accesos`, `modulos`, `puertas`, `fuentes`, `alias`), cargada desde `personal.csv` y `estacion.csv`. Los accesos son por **tarjeta y puerta**, porque así los da `personal.csv` y porque una tarjeta perdida abre las puertas de su dueño en manos de otra persona. Un alias ambiguo es una fila por candidato: `doc` → `vidal` y `valcarcel`.
- **Solo-anexo** (`evidencia`, `problemas`, `problema_evidencia`, `correcciones`, `consultas`, `respuestas`, `respuesta_evidencia`, `cadena`). Cada evento conserva su texto **crudo** y su hora original; los datos propios de cada fuente van en `datos` (JSONB). Problemas y respuestas se unen a la evidencia por tablas de relación con llave foránea.
- **Dos barreras:** triggers que lanzan error ante `UPDATE`, `DELETE` o `TRUNCATE`, y un rol de aplicación con solo `INSERT` y `SELECT`.
- **Cadena de hashes global:** cada registro solo-anexo tiene un eslabón `hash = SHA-256(hash_anterior ‖ contenido_canónico)`. El contenido canónico es JSON con las llaves ordenadas y se relee desde la base (`docs/formato_hash.md`).
- **Correcciones como versiones:** una corrección guarda un campo, su valor nuevo, el motivo y el autor; la vista `evidencia_corregida` aplica la última versión de cada campo, y la original nunca cambia.
- **Snapshots y trazabilidad:** la versión de un snapshot es el último eslabón de evidencia, problemas o correcciones. `evidencia_snapshot(version, vista)` devuelve la evidencia tal como estaba en esa versión. Cada consulta guarda la pregunta, la versión y la vista; cada respuesta, el JSON completo de Prolog. Con eso, `GET /consultas/{id}/reconstruir` repite cualquier respuesta pasada y comprueba que sea idéntica.

## 5. Bitácora de decisiones técnicas

La bitácora completa, con **53 entradas fechadas**, está en `docs/BITACORA.md`. Cada entrada tiene el problema, las alternativas, la decisión y la prueba que la respalda. Las fechas coinciden con los commits de Git. Este es un resumen de las principales:

| Fecha | Autor | Decisión | Alternativa descartada | Prueba |
|---|---|---|---|---|
| 14 nov | Equipo | PostgreSQL nativo y `run.sh` | Docker Compose | `setup_db.sh` dos veces seguidas sin fallar |
| 22 nov | I2 | Huellas SHA-256 de los 8 archivos | Confiar solo en Git | `sha256sum -c data/entrada.sha256` |
| 22 nov | I2 | Triggers solo-anexo **y** permisos `INSERT/SELECT` | Solo una de las dos barreras | `UPDATE` rechazado con SQLSTATE 42501 |
| 22 nov | I2 | Alias ambiguo = una fila por candidato | `persona_id` nulo | Personas 6, alias 14 |
| 28 nov | I2 | Cadena de hashes **global** | Una cadena por tabla | `CustodiaTest`, hash recalculado = guardado |
| 28 nov | I2 | Candado asesor para encadenar | `SELECT … FOR UPDATE` (requiere `UPDATE`) | Cadena íntegra tras 50 consultas simultáneas |
| 28 nov | I3 | Accesos de la **tarjeta**, no de la persona | `tiene_acceso(Persona, Modulo)` | `valcarcel_sin_p7_ni_p8` |
| 28 nov | I3 | Evidencia como parámetro (snapshot) | `assertz` como estado global | 20 consultas con el mismo md5 |
| 28 nov | I3 | Apagón 01:40–02:15 deducido de energía | 01:47–02:23 según la radio | `ventana_apagon` |
| 28 nov | I3 | "Imposible" solo con evidencia en contra | Imposible si no hay registro | `apagon_no_se_puede_saber` |
| 29 nov | I1 | Parsers puros; problemas como datos | Excepciones por línea mala | 109 pruebas de Haskell |
| 29 nov | I1 | Duplicados y corruptos se conservan | Borrarlos | Problemas `duplicado` y `corrupto` con su crudo |
| 29 nov | I3 | Cola durable con `fsync` | Cola en memoria | `kill -9` a Julia sin pérdida |
| 29 nov | I3 | Id determinista de cada lectura | Contador | Reintento → `ya_existian` |
| 29 nov | I2 | Snapshot inmutable en `REPEATABLE READ` | `AtomicReference` en memoria | Snapshot pasado no cambia |
| 29 nov | I2 | Correcciones aplicadas al leer | Actualizar la fila | Original intacta, vista corregida |
| 29 nov | I2 | Alertas por SSE con vigilante | Consultar cada pocos segundos | A ana le llega, a luis no |
| 29 nov | I1 | Informe con despacho múltiple | `if/else` por tipo | Pruebas de `describir` por tipo |
| 30 nov | I1 | Radio: el módulo es del hablante | Todos en RAD | Vidal a las 01:29 → DOR |
| 1 dic | I2 | Versión del snapshot = solo evidencia | Contar también las consultas | 48 de 50 consultas con la misma versión |
| 1 dic | I2 | Reconstrucción sobre el snapshot guardado | Repetir sobre el vigente | `ReconstruccionPostgresTest` |

## 6. Problemas de las fuentes y cómo se resolvieron

El catálogo completo está en `docs/catalogo_problemas.md`. **Ningún dato se descarta sin dejar rastro**: un registro problemático se conserva con su texto crudo, su estado y el problema que lo explica.

| Fuente | Problema | Tratamiento |
|---|---|---|
| `tarjetas.csv` | Fila duplicada: IV-07 en P4 a las 01:20:33 | Se conserva la primera; la repetida queda como problema `duplicado` citando a la original |
| `tarjetas.csv` | Fila corrupta `2041-06-14T0#:4?:1?,AK-0?,P2,DO` | Evento `corrupto` sin hora ni tarjeta, con el texto intacto; no se usa como prueba |
| `tarjetas.csv` | LP-04 usada a las 01:39:47; Petrov la perdió el 12/06 | Evento `sospechoso`; la nota del 12/06 trae `tarjeta_perdida` y `perdida_desde`; Prolog no ubica a Petrov con ese uso |
| `tarjetas.csv` | Acceso DENEGADO de Vidal en P4 | La persona queda en el módulo de origen (LAB-B), no en el destino |
| `presencia.csv` | Separador `;`, hora `01.30`, `LAB_B` | Parser propio, hora normalizada a UTC, módulo normalizado a `LAB-B` con su problema |
| `presencia.csv` | `01.40;*;SIN_ENERGIA` | Evento `presencia_sin_energia`: es ausencia de datos, no "cero personas" |
| `temperatura.csv` | Hora en epoch | Conversión a UTC con prueba (2254786200 = 01:30 UTC) |
| `energia.json`, `radio.txt`, `bitacora.txt` | Corte: 01:40, 01:47 y 01:50 aprox. | Contradicción registrada con las tres evidencias; se usa la de energía, que es el medidor |
| `energia.json`, `radio.txt` | Vuelta de la luz: 02:15 contra 02:23 | Contradicción registrada; la ventana sin datos es 01:40–02:15 |
| `energia.json`, `radio.txt` | RAD "sigue sin luz", pero tiene baterías | Contradicción registrada; se muestran las dos versiones |
| `radio.txt` | Alias: "jefe", "Luka", "Irene", "doc", "la doctora" | Tabla de alias; "doc" y "la doctora" quedan **ambiguos** (Vidal o Valcárcel) y Prolog responde con ambos |
| `radio.txt` | Los mensajes vienen de la consola de RAD | El módulo es del hablante: solo Petrov está en RAD; los demás, solo si el texto dice dónde |
| `bitacora.txt` | Horas aproximadas y notas sin hora | "01:50 aprox." con margen; las notas del 12/06 y 13/06, aproximadas al mediodía de su fecha |
| Todas | Durante el apagón no hay tarjetas ni presencia, y P8 abre con palanca sin registro | Intervalo `sin_datos`: Prolog responde "no se puede saber", no "imposible" |

## 7. Pruebas

| Componente | Pruebas automáticas |
|---|---|
| Haskell | 109 (hora, identidad, parsers, contradicciones, línea de tiempo, JSON) |
| Prolog | 61 (`prolog/tests.plt`) |
| Julia | 182 (cola, lecturas, anomalías, receptor, simulador con tarjetas y presencia, informe) |
| Java | 74 sin base y 91 con la base de pruebas |

Las pruebas de robustez (componentes caídos, 50 consultas simultáneas, corrección en caliente y manipulación de la evidencia) y sus resultados están en `docs/pruebas_robustez.md`. Incluyen **tres fallos encontrados y corregidos**: el mensaje "null" de Prolog caído, la versión del snapshot que contaba las consultas y el estado `java_disponible` de Julia durante una caída.

**Huella de la evidencia.** Al cerrar la carga de la demostración se anota el `ultimo_hash_valido` de `GET /integridad`. Así se compensa el único límite conocido del verificador: el borrado de los últimos eslabones junto con sus filas.

## 8. Declaración de uso de inteligencia artificial

El enunciado permite usar IA siempre que se declare. Cada integrante declara su uso en `docs/USO_IA.md`:
- **Integrante 1** usó OpenCode (modelo DeepSeek) para Haskell y el informe de Julia.
- **Integrantes 2 y 3** usaron Claude (Anthropic) para diseño, código, pruebas y documentación.
- El **cierre del 1 de diciembre** se hizo con ayuda de Claude: reconstrucción por HTTP, `GET /consultas`, guion del simulador, endurecimiento de `run.sh`, scripts de robustez y este informe.

En todos los casos, el código se compiló y se probó, y los resultados de las pruebas están en el repositorio. **Las decisiones son del equipo:** la asignación de capacidades, los contratos entre componentes y la revisión de cada Pull Request. Cada integrante debe poder justificarlas sin ayuda en la sustentación.
