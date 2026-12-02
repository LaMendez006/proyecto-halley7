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

---

## Integrante 2 · Java y PostgreSQL (C4, C5)

Las fechas son las de los commits correspondientes en Git (`git log --author="Sebastian Villaneda"`).

### 2026-11-22 · PostgreSQL 18 nativo, no 16

- **Problema:** el plan pedía PostgreSQL 16, pero el equipo que hospeda la base ya tenía instalado el 18.
- **Alternativas:** instalar el 16 en paralelo (descartada: dos servidores en el mismo puerto y más pasos en Windows); usar el 18.
- **Decisión:** PostgreSQL 18. El esquema usa solo funciones disponibles desde la 14 (`GENERATED ALWAYS AS IDENTITY`, triggers por sentencia, `U&''` para tildes).
- **Prueba:** `scripts/setup_db.sh` corre dos veces seguidas sin errores en la 18 y en la 16 (máquina de pruebas Linux).

### 2026-11-22 · Huellas SHA-256 de los ocho archivos originales

- **Problema:** Git demuestra qué se subió, pero no impide editar un archivo de `data/entrada` antes de un commit.
- **Alternativas:** confiar solo en Git (descartada); guardar las huellas de los archivos tal como se recibieron.
- **Decisión:** `data/entrada.sha256` con las huellas de los 8 archivos, con saltos de línea LF fijados en `.gitattributes` para que `sha256sum -c` funcione en Windows.
- **Prueba:** `sha256sum -c data/entrada.sha256` da `OK` en los 8 archivos.

### 2026-11-22 · Tablas de referencia separadas de las tablas solo-anexo

- **Problema:** el modelo debe reflejar personas, módulos, fuentes, evidencia, consultas y respuestas con relaciones correctas (criterio 8), sin permitir que la evidencia cambie.
- **Alternativas:** una sola tabla `evidencia` con todo en JSON (descartada: sin llaves foráneas, campos críticos sueltos); tablas normalizadas.
- **Decisión:** referencia (`personas`, `tarjetas`, `accesos`, `modulos`, `puertas`, `fuentes`, `alias`) cargada desde `personal.csv` y `estacion.csv` con `\copy`; solo-anexo (`evidencia`, `problemas`, `problema_evidencia`, `correcciones`, `consultas`, `respuestas`, `respuesta_evidencia`, `cadena`). Un alias ambiguo es **una fila por candidato** (`doc` → vidal y valcarcel), no un `NULL`. Problemas y respuestas se unen a la evidencia por tablas de relación, no por un arreglo `INT[]`, para tener llave foránea.
- **Prueba:** después de `setup_db.sh`: personas 6, tarjetas 6, accesos 20, módulos 8, puertas 8, alias 14.

### 2026-11-22 · Dos barreras contra la modificación: triggers y permisos

- **Problema:** la evidencia original nunca debe cambiar (C5, criterio 9).
- **Alternativas:** solo permisos (descartada: el dueño de las tablas igual podría modificar); solo triggers (descartada: un rol con permisos podría desactivarlos); las dos.
- **Decisión:** triggers `BEFORE UPDATE/DELETE` por fila y `BEFORE TRUNCATE` por sentencia que lanzan "La tabla X es solo-anexo"; además, el rol `halley` de la aplicación solo tiene `INSERT` y `SELECT`, y el dueño de las tablas es el administrador.
- **Prueba:** `AlmacenPostgresTest.elRolDeLaAppNoPuedeModificarEvidencia` (SQLSTATE 42501) y la prueba manual con `UPDATE` y `DELETE` desde `psql`.

### 2026-11-22 · Tildes en Windows

- **Problema:** en Windows, `psql` leía los scripts como WIN1252 y guardaba "ValcÃ¡rcel".
- **Alternativas:** guardar los `.sql` en otra codificación (descartada: depende del equipo); forzar UTF-8.
- **Decisión:** `PGCLIENTENCODING=UTF8` en `setup_db.sh` y literales con escapes Unicode (`U&'Valc\00E1rcel'`) en las semillas.
- **Prueba:** `SELECT nombre FROM personas WHERE id='valcarcel'` devuelve "Irene Valcárcel" en Windows y en Linux.

### 2026-11-28 · Una sola cadena global de hashes

- **Problema:** demostrar que nada se alteró, en todas las tablas solo-anexo.
- **Alternativas:** una cadena por tabla (descartada: un atacante podría reordenar registros entre tablas sin romper ninguna); hash por fila sin encadenar (descartada: no detecta borrados).
- **Decisión:** tabla `cadena(seq, tabla, registro_id, hash_anterior, hash)`, con `hash = SHA-256(hash_anterior || contenido_canonico)` y un génesis fijo. El contenido canónico es JSON con llaves ordenadas (`docs/formato_hash.md`) y se relee desde la base (`LectorCanonico`), no desde lo que llegó por HTTP.
- **Prueba:** `CustodiaTest` (hash determinista, orden de llaves) y `AlmacenPostgresTest.guardaEventoYProblemaEncadenados` (el hash guardado coincide con el recalculado).

### 2026-11-28 · Candado asesor para encadenar, no `FOR UPDATE`

- **Problema:** dos inserciones simultáneas (Haskell y Julia) podían leer el mismo último hash y romper la cadena.
- **Alternativas:** `SELECT ... FOR UPDATE` sobre la última fila (descartada: requiere permiso `UPDATE`, que el rol de la aplicación no tiene a propósito); serializar en Java con `synchronized` (descartada: no protege contra otro proceso); `pg_advisory_xact_lock`.
- **Decisión:** candado asesor de transacción tomado antes de leer el último eslabón.
- **Prueba:** la prueba B de integración (Julia enviando con Java reiniciado) y 50 consultas simultáneas mientras entra evidencia: la cadena sigue íntegra.

### 2026-11-28 · Base de pruebas separada

- **Problema:** las pruebas JUnit contra PostgreSQL escriben, y la base no admite `DELETE`.
- **Alternativas:** limpiar con el administrador después de cada prueba (descartada: contradice el modelo solo-anexo); base aparte.
- **Decisión:** `halley7_test`, configurada en `config/halley-test.env`; las pruebas de base solo corren con `HALLEY_TEST_DB=1` y usan ids con sufijo aleatorio.
- **Prueba:** `HALLEY_TEST_DB=1 mvn package` corre las pruebas de base; sin la variable se omiten.

### 2026-11-28 · Servidor con `com.sun.net.httpserver` y pool fijo de hilos

- **Problema:** atender a varios investigadores a la vez (C4) sin bibliotecas que resuelvan la capacidad por sí solas.
- **Alternativas:** Javalin o Spring (descartadas: dependencias grandes para pocas rutas); un hilo por petición (descartada: sin límite); pool fijo.
- **Decisión:** el servidor del JDK con `Executors.newFixedThreadPool` (16 hilos por defecto, `HALLEY_JAVA_HILOS`).
- **Prueba:** `ServidorHttpTest` levanta el servidor real en un puerto libre; 50 consultas simultáneas responden todas.

### 2026-11-29 · Snapshot inmutable y versionado

- **Problema:** dos investigadores que preguntan lo mismo a la vez deben recibir lo mismo, aunque esté llegando evidencia (C4).
- **Alternativas:** `AtomicReference<Snapshot>` en memoria (descartada: duplica la base en memoria y se pierde al reiniciar); leer la evidencia sin aislamiento (descartada: una consulta podría ver la mitad de un lote); snapshot leído de la base en una transacción `REPEATABLE READ` de solo lectura.
- **Decisión:** `Snapshot` es un `record` inmutable (versión, vista, cantidad y eventos como texto JSON). La versión es el último `seq` de la cadena; la función SQL `evidencia_snapshot(version, vista)` devuelve la evidencia hasta ese eslabón, así un snapshot pasado nunca cambia.
- **Prueba:** `AlmacenPostgresTest.unSnapshotPasadoNoCambiaAunqueLleguenDatosNuevos`.

### 2026-11-29 · Correcciones aplicadas al leer, nunca sobre la fila

- **Problema:** una agencia puede corregir un dato y el sistema debe responder con la evidencia original o la corregida.
- **Alternativas:** actualizar la fila (descartada: rompe C5 y los triggers lo impiden); copiar la fila corregida (descartada: duplica evidencia); guardar solo el campo corregido como versión.
- **Decisión:** `correcciones(evidencia_id, version, campo, valor_nuevo, motivo, autor)` con su eslabón; la vista `evidencia_corregida` aplica la última versión de cada campo. La versión se calcula con el candado tomado. Como `valor_nuevo` es texto, Java comprueba que la persona, tarjeta o módulo existan.
- **Prueba:** `CorreccionesPostgresTest`: la original sigue igual, la corregida cambia, el snapshot de antes no cambia y la cadena sigue íntegra.

### 2026-11-29 · Cliente de Prolog: reintentos solo cuando sirve reintentar

- **Problema:** Prolog puede estar arrancando o caído; Java nunca debe inventar una respuesta (criterio 12).
- **Alternativas:** reintentar siempre (descartada: un 400 o 500 se repetiría igual); no reintentar (descartada: falla en el arranque).
- **Decisión:** reintenta con espera creciente si Prolog no contesta o responde 503; no reintenta 400 ni 500; rechaza respuestas con evidencia de ejemplo, de otro snapshot o con un resultado inválido. Si falla, `POST /consultas` responde 503 o 502 y no guarda nada.
- **Prueba:** `ClientePrologTest` (8 pruebas con un Prolog falso) y la prueba de robustez "Prolog caído".

### 2026-11-29 · Verificador de la cadena y su límite

- **Problema:** demostrar que nadie alteró la evidencia, incluso un superusuario.
- **Alternativas:** confiar en los triggers (descartada: un superusuario puede desactivarlos); recalcular la cadena.
- **Decisión:** `VerificadorCadena` recorre la cadena en `REPEATABLE READ`, recalcula cada hash y busca filas sin eslabón; devuelve el primer registro alterado con su `seq`. Límite conocido: si alguien borra los **últimos** eslabones junto con sus filas, la cadena restante cuadra; por eso se anota `ultimo_hash_valido` fuera del sistema (informe y bitácora).
- **Prueba:** `VerificadorCadenaTest.detectaUnaManipulacionEnElEslabonExacto` y `scripts/demo_manipulacion.sh`.

### 2026-11-29 · Alertas por SSE con un vigilante

- **Problema:** avisar solo al investigador cuya pregunta cambia cuando llega evidencia (C4, criterio 2).
- **Alternativas:** WebSocket (descartada: el servidor del JDK no lo trae y el canal es de una sola vía); que la página pregunte cada pocos segundos (descartada: gasta consultas a Prolog sin necesidad); SSE.
- **Decisión:** `GET /alertas?investigador=...` con Server-Sent Events. El `Vigilante` recuerda las últimas 10 preguntas de cada investigador, corre en su propio hilo, junta ráfagas de lecturas en una revisión, repregunta solo si el investigador tiene la página abierta y avisa solo si cambió el resultado o la evidencia citada; la consulta nueva queda guardada.
- **Prueba:** `VigilanteTest` (6 pruebas, incluida "50 lecturas en ráfaga, como máximo 3 revisiones") y `AlertasHttpTest` (a ana le llega, a luis no).

### 2026-11-29 · Página web sin frameworks, servida por Java

- **Problema:** mostrar en pantalla la línea de tiempo, los problemas, las preguntas y las alertas (fase 7).
- **Alternativas:** una aplicación en React o Angular (descartada: otra herramienta que instalar y explicar); HTML, CSS y JavaScript plano dentro del jar.
- **Decisión:** `java/src/main/resources/web/index.html`, servida en `GET /`; todo el texto de la evidencia se escapa antes de mostrarse.
- **Prueba:** `PaginaYProblemasTest` y la prueba en el navegador sin errores de JavaScript.

### 2026-11-29 · Haskell se compila fuera del repositorio

- **Problema:** con el repositorio dentro de OneDrive, `cabal` fallaba con "permission denied" al borrar `dist-newstyle/tmp`.
- **Alternativas:** pausar OneDrive en cada ejecución (descartada: depende de recordarlo); mover el repositorio (recomendado, pero no siempre posible); `--builddir` fuera del repo.
- **Decisión:** `run.sh` usa `cabal run --builddir="$HOME/.halley-dist"`.
- **Prueba:** `run.sh` completo en el equipo del Integrante 2: los 8 archivos entran.

### 2026-12-01 · La versión del snapshot cuenta solo la evidencia

- **Problema:** al correr 50 consultas simultáneas, casi cada una recibía una versión distinta, porque los eslabones de las propias consultas y respuestas subían el último `seq`. Dos investigadores que preguntaban a la vez no recibían la misma versión (C4).
- **Alternativas:** dejar la versión como estaba (descartada: no cumple C4); una secuencia aparte para la evidencia (descartada: duplica la cadena); tomar el último `seq` de `evidencia`, `problemas` y `correcciones`.
- **Decisión:** la última opción. Los eslabones de consultas no cambian lo que ve Prolog, así que no cambian la versión.
- **Prueba:** `scripts/prueba_concurrencia.sh 50 --con-evidencia`: 48 respuestas idénticas con la misma versión y 2 con la versión siguiente (llegó una lectura a mitad de la ráfaga); `ReconstruccionPostgresTest` sigue pasando.

### 2026-12-01 · Reconstrucción por HTTP y consultas para el informe

- **Problema:** la reconstrucción exacta (criterio 10) solo existía dentro de una prueba, y el informe de Julia no tenía de dónde leer las consultas.
- **Alternativas:** volver a ejecutar la pregunta sobre el snapshot vigente (descartada: daría otra respuesta si llegó evidencia); reconstruir sobre el snapshot guardado.
- **Decisión:** `GET /consultas`, `GET /consultas/{id}` y `GET /consultas/{id}/reconstruir`. La reconstrucción arma el snapshot con la versión y la vista guardadas, le pregunta a Prolog y compara los JSON (el orden de las llaves no importa, porque JSONB las reordena). No guarda nada. En la página, cada consulta guardada tiene un botón "Reconstruir".
- **Prueba:** `ReconstruccionPostgresTest` (después llegan una lectura y una corrección, y la respuesta sigue idéntica) y `ConsultasHttpTest` (5 pruebas).

### 2026-12-01 · `run.sh` falla en voz alta

- **Problema:** si faltaba `cabal`, `run.sh` solo avisaba y seguía sin cargar los ocho archivos; la demo se rompía sin que se notara.
- **Alternativas:** seguir avisando (descartada); detener todo con un error claro, salvo `--sin-haskell` explícito.
- **Decisión:** `run.sh` comprueba que PostgreSQL responda (y lo intenta arrancar), se detiene si Haskell no está o falla, acepta `HALLEY_HASKELL_CMD` y `HALLEY_JULIA_FLAGS` para los atajos de Windows y tiene `--informe`.
- **Prueba:** `run.sh` sobre una base vacía: 57 eventos y 13 problemas; sin `cabal` termina con error antes de arrancar ningún servicio.

### 2026-12-01 · Simulador con tarjetas y presencia (con Integrante 3)

- **Problema:** el enunciado pide lecturas en vivo de tarjetas, presencia y temperatura; el receptor aceptaba las tres, pero el simulador solo reproducía `temperatura.csv`.
- **Alternativas:** inventar lecturas al azar (descartada: no son reproducibles y podrían contradecir el caso); un guion fijo, separado de la evidencia original.
- **Decisión:** `data/simulacion/guion_vivo.jsonl`, fuera de `data/entrada` (no es evidencia del caso), con presencia a las 02:45 y 03:00 y dos usos de la tarjeta del jefe (02:56 y 02:58), coherentes con la bitácora de las 03:00 ("revisamos todos los módulos"). El simulador lo mezcla por hora con las temperaturas.
- **Prueba:** 14 pruebas nuevas en `julia/test/test_simulador.jl` (182 en total) y, en el navegador, la alerta "¿Quién pudo estar en ALM entre 02:55 y 03:05? Cambió de no se puede saber a posible: okafor".
