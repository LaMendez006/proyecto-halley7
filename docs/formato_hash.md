# Formato canónico y cadena de hashes

Responsable: Integrante 2. Código: `java/src/main/java/halley/custodia/`.

## Qué se firma

Cada registro que entra a una tabla solo-anexo (`evidencia`, `problemas`,
`correcciones`, `consultas`, `respuestas`) agrega un eslabón a la tabla
`cadena`:

    hash = SHA-256( hash_anterior + contenido_canonico )

- `hash_anterior` es el `hash` del eslabón anterior (orden por `cadena.seq`).
  El primer eslabón usa 64 ceros (génesis).
- `+` es concatenación de texto. Todo se codifica en UTF-8.
- El hash se guarda en hexadecimal, minúsculas, 64 caracteres.

## Contenido canónico

Es un objeto JSON con:

| Llave | Valor |
|---|---|
| `_tabla` | nombre de la tabla (`"evidencia"`, `"problemas"`, ...) |
| una llave por columna | el valor de la columna tal como quedó guardado en PostgreSQL |
| `_evidencia` | solo en `problemas` y `respuestas`: ids de la evidencia citada, ordenados |

Reglas de escritura:

1. Llaves en orden alfabético, también dentro de objetos anidados (columna `datos`).
2. Sin espacios ni saltos de línea.
3. Fechas en UTC, siempre con 6 decimales: `2041-06-14T01:20:33.000000Z`.
4. Decimales exactos: 12.0 se escribe `12.0`.
5. `NULL` se escribe `null` (la llave aparece igual).
6. Los arreglos JSON conservan su orden.

## Por qué el contenido se lee de la base y no del JSON recibido

El contenido canónico se arma **después** de insertar, leyendo la fila de
PostgreSQL. El verificador lo arma de la misma forma. Así hay un solo
camino de cálculo, y el hash no depende de cómo escribió el JSON Haskell o
Julia (espacios, orden de llaves, `12.0` frente a `12.00`).

## Cómo se verifica

El verificador recorre `cadena` en orden y, para cada eslabón:

1. Comprueba que `hash_anterior` sea igual al `hash` del eslabón previo.
2. Lee la fila original, arma su contenido canónico y recalcula el hash.
3. Si no coincide, informa el `seq` del primer eslabón roto y el motivo.