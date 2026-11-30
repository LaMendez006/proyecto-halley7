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
