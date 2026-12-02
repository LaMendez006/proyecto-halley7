# Contrato de comunicación — Halley-7

Este documento describe los JSON y endpoints que unen los componentes.
La sección de Haskell/Julia C6 la mantiene el Integrante 1, la de Java/PostgreSQL
el Integrante 2 y la de Prolog el Integrante 3.

## Puertos

| Servicio | Puerto | Responsable |
|---|---:|---|
| Java | 8080 | Integrante 2 |
| Prolog | 8082 | Integrante 3 |
| Julia en vivo / receptor | 8083 | Integrante 3 |
| PostgreSQL | 5432 | Integrante 2 |

## Haskell → Java: `POST /evidencia`

Haskell envía un lote con eventos y problemas:

```json
{
  "eventos": [ { "id": "tarj-000005", "fuente": "tarjetas", "tipo": "acceso_tarjeta" } ],
  "problemas": [ { "id": "prob-tarjetas-006", "fuente": "tarjetas", "tipo": "duplicado" } ]
}
```

### Evento

| Campo | Tipo | Obligatorio | Nota |
|---|---|---|---|
| `id` | string | sí | Determinista: `tarj-000005`, `pres-000008`, etc. |
| `fuente` | string | sí | `tarjetas`, `radio`, `energia`, `presencia`, `temperatura`, `bitacora`, `personal`, `estacion` |
| `origen` | string | sí | `archivo`, `vivo` o `derivada` |
| `linea` | int | no | Línea del archivo o índice del registro |
| `tipo` | string | sí | Ver tipos abajo |
| `persona_texto` | string/null | no | Nombre tal como apareció: `jefe`, `Luka`, `doc` |
| `persona_id` | string/null | no | Identidad canónica; `null` si es ambigua o desconocida |
| `tarjeta` | string/null | no | Código de tarjeta |
| `modulo` | string/null | no | `COM`, `DOR`, `LAB-A`, `LAB-B`, `GEN`, `RAD`, `ALM`, `EXT`. En un acceso `DENEGADO` es el módulo de origen (`desde`), no el destino. En radio solo se llena si el texto ubica al hablante. |
| `puerta` | string/null | no | `P1` … `P8` |
| `ts_utc` | string/null | no | ISO 8601 UTC; `null` si es desconocida |
| `ts_precision` | string | sí | `exacta`, `aproximada`, `desconocida` |
| `ts_margen_min` | int | sí | Minutos de margen; 0 si es exacta |
| `ts_original` | string | no | Hora tal como venía: `01.30`, `2254786200`, `01:50 aprox.` |
| `estado` | string | sí | `valido`, `sospechoso`, `ambiguo`, `duplicado`, `corrupto` |
| `datos` | objeto | sí | Campos propios del tipo; puede ser `{}` |
| `crudo` | string | sí | Texto original completo |

### Tipos de evento

| `tipo` | `datos` principales |
|---|---|
| `acceso_tarjeta` | `desde`, `hacia`, `resultado` (`OK`/`DENEGADO`) |
| `conteo_personas` | `personas` |
| `presencia_sin_energia` | `motivo`, `modulo_original` |
| `lectura_temperatura` | `sensor` (`T-ALM`/`T-EXT`), `celsius` |
| `consumo_electrico` | un valor `kW` por módulo |
| `corte_energia` | `afecta` (lista de módulos), `nota` |
| `energia_restablecida` | `{}` |
| `mensaje_radio` | `texto`, `menciones` |
| `nota_bitacora` | `texto`, `menciones`; opcional `tarjeta_perdida`, `perdida_desde` |
| `anomalia_temperatura` | `sensor`, `valor_nuevo`, `valor_anterior`, `reglas`, `basada_en` |

### Menciones y pérdida de tarjeta

Dentro de `datos` de `mensaje_radio` y `nota_bitacora` puede venir
`menciones`. Cada mención ubica a otra persona; Prolog la convierte en un
evento derivado con el mismo id y hora del padre, salvo que traiga su propia
hora.

```json
"menciones": [
  {
    "persona_texto": "la doctora",
    "persona_id": null,
    "modulo": "LAB-B",
    "ts_utc": null,
    "ts_precision": "desconocida",
    "ts_margen_min": 0
  },
  {
    "persona_texto": "Irene",
    "persona_id": "valcarcel",
    "modulo": "GEN",
    "ts_utc": "2041-06-14T01:30:00Z",
    "ts_precision": "aproximada",
    "ts_margen_min": 10
  }
]
```

La nota del 12/06 lleva además:

```json
"datos": {
  "texto": "Petrov dice que perdió su tarjeta...",
  "tarjeta_perdida": "LP-04",
  "perdida_desde": "2041-06-12T00:00:00Z",
  "menciones": []
}
```

Las notas del 12/06 y 13/06 se guardan al mediodía de su fecha con
`ts_precision = "aproximada"` y `ts_margen_min = 720`; así se conserva la
fecha sin inventar una hora exacta.

### Problema

| Campo | Tipo | Obligatorio | Nota |
|---|---|---|---|
| `id` | string | sí | `prob-tarjetas-006`, `prob-validacion-001` |
| `fuente` | string | sí | Fuente principal del problema |
| `linea` | int | no | Línea o índice |
| `tipo` | string | sí | `duplicado`, `corrupto`, `contradiccion`, etc. |
| `descripcion` | string | sí | Explicación breve |
| `crudo` | string | no | Texto original |
| `severidad` | string | sí | `baja`, `media`, `alta` |
| `evidencia` | array | sí | Ids de eventos que sustentan el problema |

## Salidas de Haskell

### `salida/timeline.json`

```json
{
  "eventos": [ { "id": "tarj-000002", "ts_utc": "2041-06-14T00:12:04Z" } ],
  "sin_datos": [
    { "desde": "2041-06-14T01:40:00Z", "hasta": "2041-06-14T02:15:00Z", "motivo": "corte de energía" }
  ],
  "por_modulo": { "ALM": ["temp-000002"], "RAD": ["rad-000002"] },
  "por_persona": { "valcarcel": ["tarj-000002"] }
}
```

### `salida/problemas.json`

Es un arreglo con la misma forma de la tabla de problemas.

## Julia C6 → Java

El informe consume:

| Endpoint | Uso | Estado |
|---|---|---|
| `GET /evidencia?vista=corregida` | Eventos para la línea de tiempo | ✅ existe |
| `GET /integridad` | Estado de la cadena de hashes | ✅ existe |
| `GET /problemas` | Tabla de problemas del informe | ✅ existe |
| `GET /consultas` | Historial de preguntas y respuestas | ✅ existe |

### Forma esperada de `GET /problemas`

```json
{
  "cantidad": 13,
  "problemas": [
    {
      "id": "prob-tarjetas-006",
      "fuente": "tarjetas",
      "linea": 6,
      "tipo": "duplicado",
      "descripcion": "fila repetida",
      "crudo": "2041-06-14T01:20:33,IV-07,P4,LAB-B,GEN,OK",
      "severidad": "media",
      "evidencia": ["tarj-000005"]
    }
  ]
}
```

### Forma esperada de `GET /consultas`

```json
{
  "cantidad": 1,
  "consultas": [
    {
      "id": "cons-000001",
      "investigador": "ana",
      "pregunta": { "pregunta": "quien_pudo_estar", "modulo": "ALM" },
      "snapshot_version": 120,
      "vista": "corregida",
      "creado_en": "2041-06-14T03:10:00Z",
      "respuesta": {
        "resultado": "posible",
        "razon": "evidencia compatible",
        "evidencia": ["tarj-000002"]
      }
    }
  ]
}
```

`respuesta` es el JSON completo que devolvió Prolog (incluye `detalle`,
`snapshot_version` y `origen_evidencia`). Si Java no está arriba,
`generar_informe.jl --offline` usa `salida/timeline.json` y
`salida/problemas.json`, y la sección de consultas queda vacía.

## Java ↔ Prolog

- Java llama a `POST /preguntar` en Prolog con la pregunta y el snapshot.
- Prolog responde `resultado` (`posible`, `imposible`, `no_se_puede_saber`),
  `razon` y lista de `evidencia`.
- Java no inventa una respuesta si Prolog falla: responde 503.
- La especificación completa de los predicados está en
  `prolog/servidor.pl` y `docs/no_se_puede_saber.md` (Integrante 3).

## API de Java (Integrante 2)

Todas las respuestas son JSON (salvo `/` y `/alertas`). Los errores tienen la forma
`{"ok":false,"error":"..."}`.

| Método y ruta | Para qué | Respuestas |
|---|---|---|
| `GET /ping` | Saber si Java está vivo | 200 `{"servicio":"java","ok":true}` |
| `POST /evidencia` | Lote de Haskell o Julia: `{"eventos":[...],"problemas":[...]}` | 200 `{"ok":true,"eventos_nuevos","problemas_nuevos","ya_existian","ultimo_seq"}` · 400 dato inválido (no reintentar) · 503 base caída (reintentar) |
| `GET /evidencia?vista=original\|corregida&snapshot=N` | Snapshot de la evidencia; sin `snapshot`, el vigente | 200 `{"snapshot_version","vista","cantidad","evidencia":[...]}` · 400 · 503 |
| `GET /problemas` | Problemas de las fuentes con su evidencia | 200 `{"cantidad","problemas":[...]}` · 503 |
| `POST /consultas` | `{"investigador","vista"?, "pregunta":{...}}` | 200 `{"consulta_id","investigador","snapshot_version","vista","respuesta":{...}}` · 400 · 502 Prolog respondió algo inválido · 503 Prolog o base caídos (no se guarda nada) |
| `GET /consultas` | Todas las consultas con su respuesta | 200 (forma de arriba) · 503 |
| `GET /consultas/{id}` | Una consulta | 200 · 404 · 503 |
| `GET /consultas/{id}/reconstruir` | Repite la pregunta sobre el snapshot guardado | 200 `{"consulta_id","snapshot_version","vista","identica","guardada","reconstruida"}` · 404 · 502 · 503 |
| `POST /correcciones` | `{"evidencia_id","campo","valor_nuevo","motivo","autor"}`; campos: `ts_utc`, `persona_id`, `tarjeta_codigo`, `modulo_id`, `estado` | 200 `{"ok":true,"correccion_id","evidencia_id","version","ultimo_seq"}` · 400 · 503 |
| `GET /integridad` | Recalcula la cadena | 200 `{"ok":true,"eslabones_revisados","ultimo_hash_valido"}` o `{"ok":false,...,"roto":{"seq","tabla","registro_id","motivo"}}` · 503 |
| `GET /alertas?investigador=ana` | Canal SSE | eventos `conectado` y `alerta` (`{"pregunta","antes","ahora","evidencia_nueva","consulta_anterior","consulta_nueva","snapshot_version"}`); latido cada 15 s |
| `GET /` | Página de los investigadores | HTML |

### Formato del lote (`POST /evidencia`)

Campos obligatorios de cada evento: `id`, `fuente`, `tipo`, `estado`, `crudo`. Opcionales:
`origen` (`archivo` por defecto, `vivo` o `derivada`), `persona_id`, `persona_texto`, `tarjeta`,
`modulo`, `puerta`, `ts_utc` (ISO UTC con `Z`), `ts_precision`, `ts_margen_min`, `ts_original`,
`datos` (objeto). Un id que ya existe se ignora (`ya_existian`), así un reintento nunca duplica.
Cada problema: `id`, `fuente`, `tipo`, `descripcion`, `severidad`, y opcionales `linea`, `crudo`,
`evidencia` (ids que deben existir).
