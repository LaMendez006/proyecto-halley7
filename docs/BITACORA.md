# Bitácora de decisiones técnicas — Halley-7

Formato de cada entrada: **fecha · autor · problema · alternativas consideradas · decisión · prueba que la respalda**. Cada integrante agrega sus propias entradas, con la fecha real en que tomó la decisión. Las fechas coinciden con los commits de Git.

---

## 2026-11-14 · Equipo · Arranque sin Docker

- **Problema:** levantar PostgreSQL y los cuatro servicios de forma reproducible.
- **Alternativas:**
  - Docker Compose (descartada: no todos los equipos del grupo lo tienen y complica Windows);
  - PostgreSQL nativo con scripts de shell.
- **Decisión:** PostgreSQL nativo, `scripts/setup_db.sh` idempotente y un `run.sh` que arranca todo.
- **Prueba:** `setup_db.sh` corre dos veces seguidas sin fallar.

---

## Integrante 3 · Prolog (C2)

### 2026-11-28 · Los accesos son de la tarjeta, no de la persona

- **Problema:** el plan proponía `tiene_acceso(Persona, Modulo)`, pero `personal.csv` da accesos por **tarjeta** y por **puerta**. Además, Petrov perdió su tarjeta: quien la tenga abre sus puertas.
- **Alternativas:**
  - `tiene_acceso(Persona, Modulo)` (descartada: no permite razonar sobre una tarjeta en manos de otra persona, y un módulo tiene varias puertas);
  - `acceso(Tarjeta, Puerta)`.
- **Decisión:** `acceso(Tarjeta, Puerta)`, más `tarjeta(Codigo, Persona)`, en `prolog/estacion.pl`.
- **Prueba:** `tests.plt` → `valcarcel_sin_p7_ni_p8` y `accesos_igual_que_csv` (los hechos coinciden con el CSV).

### 2026-11-28 · La evidencia se pasa como parámetro (snapshot), sin `assertz`

- **Problema:** cómo dar la evidencia a las reglas sin estado global.
- **Alternativas:**
  - `assertz(evidencia(...))` al cargar (descartada: es estado global, una consulta podría ver datos que cambian a mitad de camino y la rúbrica, criterio 6, lo penaliza);
  - un término `snapshot(Version, Eventos)` que se pasa a cada pregunta.
- **Decisión:** snapshot como parámetro (`prolog/evidencia.pl`). Encaja con los snapshots inmutables de Java (C4) y permite repetir una respuesta pasada (C5).
- **Prueba:** pruebas `evidencia` en `tests.plt`. Además, 20 consultas simultáneas al servidor devolvieron un JSON idéntico (mismo md5).

### 2026-11-28 · El tiempo se maneja en segundos, no en minutos

- **Problema:** el plan sugería minutos desde las 00:00, pero las tarjetas tienen segundos (`01:39:47`).
- **Alternativas:**
  - minutos (descartada: pierde precisión y redondea usos de tarjeta con segundos de diferencia);
  - segundos desde 2041-06-14T00:00:00Z.
- **Decisión:** segundos. Los márgenes de las horas aproximadas también se pasan a segundos.
- **Prueba:** `hora_segundos`, `hora_iso` y `epoch_temperatura` en `tests.plt`.

### 2026-11-28 · Ventana del apagón: 01:40 a 02:15

- **Problema:** las fuentes no coinciden:
  - corte: energía 01:40, radio 01:47, bitácora 01:50 aprox.;
  - vuelta de la luz: energía 02:15, radio 02:23.
- **Alternativas:**
  - 01:40–02:23 (cerrar con la radio);
  - 01:47–02:23 (solo la radio);
  - 01:40–02:15 (solo el medidor de energía).
- **Decisión:** 01:40–02:15, **deducida por regla** a partir de la evidencia de energía (`ventana_sin_datos/4`), no escrita a mano. La radio y la bitácora indican cuándo alguien *reportó* el corte. Las tarjetas leídas a las 02:18 y 02:22 prueban que a esa hora ya había energía.
- **Prueba:** `ventana_apagon` en `tests.plt`.

### 2026-11-28 · Cuándo es "imposible" y cuándo "no se puede saber"

- **Problema:** no confundir "no hay registro" con "no estuvo" (negación por falla tratada como falsedad).
- **Alternativas:**
  - responder imposible si no hay evidencia a favor (descartada: en el apagón no funcionan lectores ni sensores, y P8 abre con palanca sin dejar registro);
  - imposible solo con evidencia concreta en contra.
- **Decisión:** el orden de reglas de `docs/no_se_puede_saber.md`. Imposible solo por tiempo insuficiente, falta de acceso con energía o presencia = 0. Si el intervalo toca el apagón, o no hay posiciones conocidas, la respuesta es no_se_puede_saber.
- **Prueba:** `presencia_cero_imposible`, `apagon_no_se_puede_saber` y `posible_entre_posiciones` en `tests.plt`.

### 2026-11-28 · Tarjeta LP-04: perdida, sospechosa, no ubica al dueño

- **Problema:** LP-04 se usó a las 01:39:47, pero Petrov la reportó perdida el 12/06.
- **Alternativas:**
  - atribuir el uso a Petrov (descartada: afirma algo que la evidencia no permite);
  - descartar el registro (descartada: se pierde evidencia);
  - conservarlo como sospechoso.
- **Decisión:**
  - el uso queda como evidencia *sospechosa*, que no ubica a Petrov;
  - desde el 12/06, Petrov no tiene llaves propias (`llaves/4`);
  - `quien_pudo_usar_tarjeta` evalúa a todos los que pudieron estar en GEN llevando la tarjeta.
- **Prueba:** `tarjeta_perdida` y `petrov_sin_tarjeta` en `tests.plt`.

### 2026-11-28 · Servidor Prolog: evidencia en la petición, límite de tiempo y sin respuestas inventadas

- **Problema:** de dónde saca Prolog la evidencia y qué hace si algo falla.
- **Alternativas:**
  - Prolog consulta siempre a Java por su cuenta (descartada: podría usar un snapshot distinto al de la consulta);
  - Java manda la evidencia en la misma petición.
- **Decisión:**
  - la evidencia viene en la petición;
  - si no viene, se pide a Java; el archivo de ejemplo se usa solo con `HALLEY_PROLOG_EJEMPLO=si`;
  - cada respuesta dice `origen_evidencia`;
  - límite de 10 s por consulta; sin evidencia, se responde 503 y nunca se inventa una respuesta.
- **Prueba:** pruebas `servidor` en `tests.plt`, y Prueba C de integración (Integrante 2): HTTP 200 con `origen_evidencia: peticion`.

### 2026-11-29 · Contrato con Java: nombres de la base y alias resueltos por Prolog

- **Problema:** Java envía la evidencia tal como está en la base: `ts_margen_min`, `persona_id` en null cuando el alias es ambiguo, y desde/hacia dentro de `datos`.
- **Alternativas:**
  - que Java traduzca los campos y los alias (descartada: duplica la tabla de alias en dos lenguajes);
  - que Prolog acepte el formato de la base y resuelva los alias.
- **Decisión:** Prolog lee cada campo arriba o en `datos`, acepta `ts_margen_min` y resuelve `persona_texto` con la tabla de alias. "el doc" y "la doctora" son ambiguos y se responde por cada candidato.
- **Prueba:** `formato_java`, `persona_texto_doc` y `alias_con_articulo` en `tests.plt`.

---

## Integrante 3 · Julia (C3)

### 2026-11-29 · Cola durable en archivo, solo agregar, con fsync

- **Problema:** no perder ninguna lectura en vivo aunque Julia o Java se caigan.
- **Alternativas:**
  - cola solo en memoria (`Channel`) (descartada: se pierde todo si Julia se cae);
  - guardar solo "el último id confirmado" (descartada: falla si las confirmaciones llegan en desorden);
  - archivo de lecturas (solo agregar) más archivo de ids confirmados más archivo de rechazados.
- **Decisión:** la tercera (`julia/src/Cola.jl`). El receptor responde 202 solo después de escribir en disco y hacer flush y fsync.
- **Prueba:** `test_cola.jl`:
  - un proceso encola 20 lecturas y muere con `_exit` (como `kill -9`); al reabrir están las 20;
  - una línea cortada por una caída no daña lo que llega después.

### 2026-11-29 · Id de cada lectura determinista (sensor + hora)

- **Problema:** que un reintento no duplique evidencia en la base.
- **Alternativas:**
  - contador `vivo-000001` (descartada: si Julia se reinicia el contador vuelve a empezar y podría repetir ids de lecturas distintas);
  - id derivado de la lectura (`vivo-temp-T-ALM-20410614T020000`).
- **Decisión:** id determinista. Java hace `ON CONFLICT (id) DO NOTHING`, así que reenviar es seguro.
- **Prueba:** en `test_receptor.jl`, reenviar la misma lectura da `nueva: false`. En la Prueba B de integración (Integrante 2): 390 confirmadas, 390 en la base, 390 eslabones.

### 2026-11-29 · Detector de anomalías con tres reglas

- **Problema:** detectar la caída de temperatura del almacén (11,8 °C a −6,3 °C entre 01:50 y 02:00) sin marcar el ruido normal.
- **Alternativas:**
  - solo salto entre lecturas seguidas (descartada: no ve una caída repartida en varias lecturas);
  - solo desviación estándar (descartada: con pocas lecturas el ruido de 0,1 °C dispara);
  - salto (> 5 °C), caída acumulada en 10 min (> 15 °C) y desviación (> 4σ, con un piso de 0,5 °C).
- **Decisión:** las tres reglas. La anomalía se envía como evidencia `origen: derivada`, que cita las lecturas en que se basa y nunca se mezcla con el dato crudo.
- **Prueba:** `test_anomalias.jl`: detecta −18,1 °C a las 02:00, no marca el exterior ni el ruido 12,0 → 12,1. En la Prueba A de integración, la base recibió las 2 anomalías.

### 2026-11-29 · Qué hacer con cada respuesta de Java (200 / 400 / 503)

- **Problema:** reintentar sin quedarse en un bucle con un dato malo.
- **Alternativas:**
  - reintentar todo siempre (descartada: un dato inválido bloquea la cola para siempre);
  - descartar lo que falle (descartada: se pierden lecturas);
  - responder según el código.
- **Decisión** (`Reenvio.jl`):
  - **200:** confirmar;
  - **400:** reenviar el lote de a una para aislar la mala y apartarla en `rechazados.log` con su motivo;
  - **503 o sin conexión:** reintentar con espera de 1, 2, 4… hasta 30 s.
- **Prueba:** `test_receptor.jl`, con un Java falso apagado, luego con 503 y luego con un 400 mezclado en un lote.

### 2026-11-29 · El simulador transmite por HTTP

- **Problema:** demostrar el camino real de una lectura en vivo.
- **Alternativas:**
  - que el simulador llame directamente a la función del receptor (descartada: no prueba el HTTP ni la cola);
  - que transmita por `POST /lectura`, como la estación.
- **Decisión:** HTTP, con velocidad configurable, pausa, reanudación y modo continuo con ruido reproducible.
- **Prueba:** `test_simulador.jl` (velocidad, pausa, reintentos, punta a punta) y la Prueba A de integración.

### 2026-11-29 · Tarjeta desconocida en vivo: sospechosa, no rechazada (con Integrante 2)

- **Problema:** una lectura con una tarjeta que no está en `personal.csv` choca con la llave foránea y Java respondía 400.
- **Alternativas:**
  - dejar que se rechace y apartarla en Julia (descartada: no queda en la cadena de custodia);
  - enviarla como evidencia sospechosa.
- **Decisión:** el evento va con `tarjeta: null`, `datos.tarjeta_leida` y `estado: sospechoso`, más un problema `tarjeta_sospechosa` que lo cita. Lo propuso el Integrante 2.
- **Prueba:** `test_receptor.jl` (tarjeta ZZ-01 llega con su problema). El Integrante 2 lo probó contra la base real: 200.

### 2026-11-29 · `127.0.0.1` en vez de `localhost`

- **Problema:** en Windows, `localhost` se resolvía primero a IPv6 (`[::1]:8080`). Cada intento contra Java fallaba o tardaba más.
- **Alternativas:**
  - `localhost` (descartada por lo observado);
  - `127.0.0.1`.
- **Decisión:** `127.0.0.1` por defecto en Julia y en Prolog.
- **Prueba:** el error `connect error to [::1]:8080` que mostró `/estado` en Windows. Con `127.0.0.1`, las pruebas de integración A, B y C pasaron en Windows (Integrante 2).

---

## Integrante 1 · Haskell (C1)

### 2026-11-29 · Parsers puros y problemas como datos

- **Problema:** una línea mala no puede botar el programa ni desaparecer del informe.
- **Alternativas:**
  - lanzar excepciones y detener la carga (descartada: se pierde el resto del archivo);
  - devolver `([Problema], [Evento])` desde cada parser.
- **Decisión:** los parsers son funciones puras que devuelven eventos válidos y problemas. Leer archivos y enviar por HTTP queda en `Main`.
- **Prueba:** `cabal exec ghci -- -isrc test/Spec.hs -e main` (109 pruebas), incluidos duplicados, corruptos y horas inválidas.

### 2026-11-29 · Una sola hora UTC, con la hora original conservada

- **Problema:** las seis fuentes usan formatos distintos: epoch, `01.30`, `01:47`, ISO sin zona y horas aproximadas.
- **Alternativas:**
  - guardar cada formato por separado (descartada: impide ordenar y comparar);
  - normalizar todo a `UTCTime` y conservar `ts_original`.
- **Decisión:** `HoraEvidencia` con `Exacta`, `Aproximada` (con margen) y `HoraDesconocida`. La hora original se guarda en `ts_original`.
- **Prueba:** pruebas de `Hora` y `Parser.Temperatura`; `2254786200` se convierte en `2041-06-14T01:30:00Z`.

### 2026-11-29 · Identidad resuelta por tabla, sin elegir alias ambiguos al azar

- **Problema:** "doc" y "la doctora" pueden ser Vidal o Valcárcel; "jefe" es Okafor y "Luka" es Petrov.
- **Alternativas:**
  - elegir el primer candidato (descartada: afirma una identidad que la evidencia no permite);
  - representar `Conocida`, `Ambigua [PersonaId]` y `Desconocida`.
- **Decisión:** tabla de alias y tarjetas; los alias ambiguos se conservan como `Ambigua` y generan un problema `AliasAmbiguo`.
- **Prueba:** pruebas de `Persona` para `jefe`, `Luka`, `doc`, `la doctora`, tarjeta IV-07 y LP-04 perdida.

### 2026-11-29 · IDs deterministas por fuente y línea

- **Problema:** si Haskell se vuelve a ejecutar, no debe duplicar evidencia ni romper las referencias de los problemas.
- **Alternativas:**
  - UUID aleatorio (descartada: un reintento crearía filas nuevas);
  - id derivado de la fuente y la línea: `tarj-000005`, `pres-000008`, `ene-000002`.
- **Decisión:** ids deterministas con seis dígitos. Java usa `ON CONFLICT (id) DO NOTHING`.
- **Prueba:** las pruebas verifican ids concretos y el lote de `POST /evidencia`.

### 2026-11-29 · UTF-8 explícito en Windows

- **Problema:** `Data.Text.IO.readFile` usa la codificación local de Windows y rompía los acentos: `Valcárcel` dejaba de coincidir con `valcarcel`.
- **Alternativas:**
  - usar `Data.Text.IO.readFile` (descartada por el error observado);
  - leer bytes y decodificar UTF-8 explícitamente.
- **Decisión:** `Codificacion.decodificarUtf8` y `BS.readFile` en `Main`.
- **Prueba:** prueba de decodificación de `Tomás` y lectura de los ocho archivos reales.

### 2026-11-29 · Duplicados y corruptos: conservar, no borrar

- **Problema:** `tarjetas.csv` tiene una fila repetida y una fila corrupta.
- **Alternativas:**
  - descartar la repetida y la corrupta (descartada: se pierde evidencia);
  - conservar una como evento válido y registrar el duplicado como problema; guardar la corrupta como evento con estado `corrupto`.
- **Decisión:** la repetida no genera otro evento, pero sí un problema `Duplicado` que cita el primero. La corrupta se guarda como `AccesoIlegible` con estado `corrupto`.
- **Prueba:** `Parser.Tarjetas` con la fila duplicada, la fila corrupta y `LP-04` sospechosa.

### 2026-11-29 · Normalizar el `\r` de los CSV

- **Problema:** las líneas de los CSV de Windows conservaban el retorno de carro dentro de `crudo`.
- **Alternativas:**
  - dejarlo (descartada: ensucia el JSON y el contenido canónico);
  - quitarlo al preparar cada línea.
- **Decisión:** `CSV.limpiarLinea` elimina `\r` y BOM antes de parsear.
- **Prueba:** prueba específica con una línea `\r\n`; el JSON generado no contiene `\r`.

### 2026-11-29 · Contradicciones cruzadas con evidencia citada

- **Problema:** las fuentes no coinciden en el corte, el restablecimiento y el estado de RAD.
- **Alternativas:**
  - elegir una fuente (descartada: oculta la contradicción);
  - registrar un problema que cite todos los ids implicados.
- **Decisión:** `Validacion` crea `Contradiccion` para corte (energía/radio/bitácora), restablecimiento (energía/radio) y RAD con baterías. También revisa accesos concedidos sin permiso.
- **Prueba:** tres contradicciones sobre los datos reales y un acceso sintético sin permiso.

### 2026-11-29 · Línea de tiempo: válidos ordenados y sin_datos aparte

- **Problema:** mezclar eventos corruptos, notas sin hora y el apagón produciría una línea de tiempo engañosa.
- **Alternativas:**
  - ordenar todo por hora asumiendo una hora para las notas (descartada: inventa datos);
  - excluir corruptos, dejar las notas sin hora al final y marcar el apagón como intervalo.
- **Decisión:** `Timeline` ordena por UTC, agrupa por módulo/persona y usa `01:40–02:15` como ventana sin datos. Documenta que radio reporta el restablecimiento a las 02:23.
- **Prueba:** 56 eventos en la línea de tiempo, 1 intervalo sin datos y el corrupto fuera de la línea.

### 2026-11-29 · CLI: salida JSON y envío con reintentos

- **Problema:** el flujo debía ejecutarse con un comando y no perder el lote si Java tarda.
- **Alternativas:**
  - imprimir solo por pantalla (descartada: no deja evidencia para el informe);
  - escribir `salida/timeline.json` y `salida/problemas.json` y enviar con `--enviar`.
- **Decisión:** `Integrador` une los parsers; `Main` escribe los JSON y hace `POST /evidencia` con 3 intentos y espera creciente.
- **Prueba:** 57 eventos, 13 problemas y 56 eventos en la línea de tiempo; `salida/` generado y versionado.

---

### 2026-11-30 · Radio: el módulo es del hablante, no de la consola

- **Problema:** todos los mensajes de radio salían con `modulo: RAD`, incluso los de Okafor, Vidal y Ruiz. Eso hacía que Vidal apareciera en RAD aunque dijo que iba a dormitorios.
- **Alternativas:**
  - dejar RAD para todos (descartada: ubica mal a los hablantes);
  - usar el texto y el rol: Petrov es el radiooperador; los demás solo si el mensaje dice dónde están.
- **Decisión:** solo Petrov queda en RAD. Vidal queda en DOR porque dice «voy para dormitorios». Los demás quedan sin módulo si no lo dicen. Además se agregan las menciones que ubican a otras personas.
- **Prueba:** `rad-000004` (Okafor) y `rad-000009` (Ruiz) sin módulo; `rad-000005` (Vidal) en DOR; `rad-000002` (Petrov) en RAD.

### 2026-11-30 · Acceso DENEGADO: el módulo es el origen

- **Problema:** `tarj-000013` (Vidal en P4, resultado DENEGADO) quedaba con `modulo: GEN`, como si hubiera cruzado la puerta.
- **Alternativas:**
  - usar siempre `hacia` (descartada: la puerta no se abrió);
  - usar `desde` cuando el resultado es DENEGADO.
- **Decisión:** en un acceso denegado, el módulo es el de origen; en uno concedido, el de destino.
- **Prueba:** el JSON de `tarj-000013` queda con `modulo: LAB-B` y `datos.resultado: DENEGADO`.

### 2026-11-30 · Menciones y pérdida de tarjeta en `datos`

- **Problema:** Prolog no recibía las menciones del caso ni el dato de la tarjeta perdida de Petrov.
- **Alternativas:**
  - dejar que Prolog interprete el texto libre (descartada: frágil y duplica reglas);
  - agregar `datos.menciones` y los campos `tarjeta_perdida`/`perdida_desde`.
- **Decisión:** las menciones llevan persona, módulo y hora opcional. La nota del 12/06 lleva `LP-04` y `2041-06-12T00:00:00Z`. Se documenta el contrato en `docs/contrato.md`.
- **Prueba:** `bit-000002` tiene la pérdida; `rad-000002`, `rad-000009` y `bit-000006` tienen sus menciones.

### 2026-11-30 · Fechas aproximadas y compatibilidad con GHC 9.4–9.8

- **Problema:** las notas del 12/06 y 13/06 perdían la fecha, y los módulos usaban `foldl'` sin import explícito, que solo estaba en el Prelude de GHC 9.10.
- **Alternativas:**
  - dejar `HoraDesconocida` (descartada: se pierde la fecha);
  - usar el mediodía del día con margen de 12 horas.
- **Decisión:** las notas sin hora quedan como `Aproximada` al mediodía, con `ts_margen_min = 720`. Se agrega `import Data.List (foldl')` en los módulos que lo usan.
- **Prueba:** `bit-000002` y `bit-000004` tienen fecha aproximada; `cabal build all` compila.

## Integrante 1 · Julia (C6)

### 2026-11-29 · Despacho múltiple para describir evidencia

- **Problema:** el informe debía describir tarjetas, presencia, temperatura, energía, radio, bitácora y anomalías sin una cadena de `if/switch`.
- **Alternativas:**
  - una función con un `switch` por tipo (descartada: crece con cada tipo nuevo);
  - `abstract type Evidencia` y un método `describir` por subtipo.
- **Decisión:** `Informe.jl` define los subtipos y métodos `describir`/`citar`. Agregar un tipo nuevo no toca los demás.
- **Prueba:** `test_informe.jl` comprueba cada tipo, su descripción y su cita.

### 2026-11-29 · Informe desde Java, con respaldo local

- **Problema:** el informe debía leer la API, pero `/problemas` y `/consultas` todavía no existían.
- **Alternativas:**
  - bloquear C6 hasta tener todos los endpoints (descartada: atrasa todo);
  - leer Java y usar `salida/timeline.json` y `salida/problemas.json` como respaldo.
- **Decisión:** `cargar_desde_java` y `cargar_desde_archivos`. La sección de consultas queda vacía hasta que Java exponga `GET /consultas`.
- **Prueba:** informe generado con 56 eventos y 13 problemas; 168 pruebas Julia en total.

### 2026-11-29 · HTML con las cinco secciones y regenerable

- **Problema:** el informe debe mostrar resumen, línea de tiempo, problemas, preguntas e integridad.
- **Alternativas:**
  - generar un PDF desde Julia (descartada: dependencia extra);
  - HTML simple que se pueda imprimir o abrir en el navegador.
- **Decisión:** `generar_html` produce `informe/informe.html`; `generar_informe.jl` lo regenera desde Java o desde la salida local.
- **Prueba:** el HTML contiene las cinco secciones, el intervalo sin datos, los ids y el hash de integridad; generarlo dos veces da el mismo contenido.

### 2026-11-29 · Separar `Informe.jl` del script de consola

- **Problema:** en Windows `Informe.jl` e `informe.jl` son el mismo archivo, y el script se sobrescribía con el módulo.
- **Alternativas:**
  - mantener el mismo nombre (descartada: el script se llamaba a sí mismo);
  - llamar al script `generar_informe.jl`.
- **Decisión:** módulo `julia/src/Informe.jl` y comando `julia/src/generar_informe.jl`.
- **Prueba:** `julia --compiled-modules=no --project=julia julia/src/generar_informe.jl --offline` genera el HTML sin recursión.
