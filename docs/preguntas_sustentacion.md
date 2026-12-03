# Preguntas de ensayo para la sustentación cruzada — Halley-7

Cada integrante debe poder responder **todas**, no solo las de su componente (criterios 13 y 14).
Dónde está la respuesta va entre paréntesis.

## Haskell (C1)

1. ¿Por qué los parsers son funciones puras y dónde ocurren los efectos? (`haskell/app/Main.hs`, bitácora)
2. ¿Qué es `Either` y para qué se usa en los parsers?
3. ¿Cómo se representa a una persona ambigua como "el doc"? (`Persona`)
4. ¿Cómo se convierte el epoch de temperatura a UTC y cómo se prueba?
5. ¿Qué pasa con la fila duplicada de IV-07 y con la fila corrupta? ¿Se borran?
6. ¿Por qué un mensaje de radio de Okafor no tiene módulo y uno de Petrov sí?
7. ¿Cómo se marca la tarjeta LP-04 y qué datos agrega la nota del 12/06?
8. ¿Cómo se envía el lote a Java y qué pasa si Java responde 503?
9. ¿Cómo se predice la salida para una línea nueva de `tarjetas.csv` con hora `25:99`?
10. ¿Qué cambió para que compile con GHC 9.4?

## Prolog (C2)

1. ¿Cómo termina la búsqueda de rutas si el anillo tiene ciclos?
2. ¿Cuándo responde "imposible" y cuándo "no se puede saber"? (`docs/no_se_puede_saber.md`)
3. ¿Cómo se calcula el tiempo mínimo entre dos módulos?
4. ¿Por qué la evidencia llega como parámetro y no con `assertz`?
5. ¿Cómo se devuelve la evidencia que sostiene cada respuesta?
6. ¿De dónde sale la ventana del apagón 01:40–02:15 y por qué no 02:23?
7. Predigan: ¿quién pudo usar LP-04 a las 01:39:47? ¿Y dónde pudo estar Vidal a las 01:29?
8. ¿Qué pasa con "la doctora" en las respuestas?
9. ¿Qué hace el servidor si la evidencia no llega o tarda más de 10 s?
10. ¿Por qué los accesos son de la tarjeta y no de la persona?

## Java (C4 y C5)

1. ¿Qué garantiza que dos consultas simultáneas den lo mismo? (snapshot, `REPEATABLE READ`, versión de evidencia)
2. ¿Por qué el snapshot es inmutable y qué es su versión?
3. ¿Cómo se calcula y se verifica la cadena de hashes? ¿Qué es el contenido canónico?
4. ¿Qué hacen los triggers y por qué además el rol solo tiene `INSERT` y `SELECT`?
5. ¿Por qué un candado asesor y no `SELECT ... FOR UPDATE`?
6. ¿Cómo se guarda una corrección y cómo se ve la evidencia original?
7. ¿Cómo se reconstruye una respuesta de hace una semana? (`GET /consultas/{id}/reconstruir`)
8. ¿Qué hace Java si Prolog no responde? ¿Y si la base se cae?
9. ¿Cómo llega una alerta solo al investigador correcto? ¿Qué es SSE?
10. ¿Qué no detecta el verificador y cómo se compensa? (borrado de los últimos eslabones, `ultimo_hash_valido`)

## Julia (C3 y C6)

1. ¿Cómo evita perder lecturas la cola durable?
2. ¿Qué pasa si Java está caído mientras llegan lecturas?
3. ¿Por qué el id de una lectura es determinista?
4. ¿Cómo se detecta la caída de casi 20 °C del almacén?
5. ¿Qué es el despacho múltiple y dónde se usa (`describir`, `campos_evento`)?
6. ¿Qué transmite el simulador y de dónde salen las lecturas de tarjetas y presencia?
7. ¿Qué pasa con una tarjeta en vivo que no está en `personal.csv`?
8. ¿Cómo se genera el informe y de qué endpoints lee?

## Transversales

1. ¿Por qué se descartó Docker?
2. ¿Qué alternativas se consideraron en cada decisión de la bitácora?
3. ¿Qué capacidad se pierde si se quita cada lenguaje?
4. Detengan Prolog en plena demo: ¿qué ve el investigador y qué queda en la base?
5. ¿Qué evidencia hay de la "antena del sur" y qué puede afirmar el sistema sobre ella?
