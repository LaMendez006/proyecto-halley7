# Pruebas de robustez — Halley-7 (fase 9, criterio 12)

Cada prueba se puede repetir con un script. Todas suponen el sistema arriba con `./run.sh`
(para no tocar la base de la demo, usar `HALLEY_ENV_FILE=config/halley-test.env`).

| # | Prueba | Cómo se corre | Qué se espera |
|---|---|---|---|
| 1 | Prolog caído durante consultas | `./scripts/prueba_robustez.sh prolog` | 503 con mensaje claro, Java sigue vivo, no se guarda ninguna respuesta; al volver Prolog, 200 |
| 2 | Java caído mientras Julia transmite | `./scripts/prueba_robustez.sh java` | Las lecturas se acumulan en la cola de Julia; al volver Java, recibidas = confirmadas = filas en la base |
| 3 | Julia muere con `kill -9` | `./scripts/prueba_robustez.sh julia` | Al reiniciar, la cola relee su archivo y no se pierde nada |
| 4 | PostgreSQL detenido | `./scripts/prueba_robustez.sh postgres` (guía) | 503 sin colgar Java; al volver la base, 200 sin reiniciar Java; cadena íntegra |
| 5 | Consultas simultáneas | `./scripts/prueba_concurrencia.sh 50 --con-evidencia` | Dentro de cada versión de snapshot, todas las respuestas idénticas |
| 6 | Corrección en caliente | Formulario "Enviar una corrección" de la página, o `POST /correcciones` | Versión nueva, original intacta, alerta al investigador afectado |
| 7 | Manipulación de la evidencia | `./scripts/demo_manipulacion.sh` | El verificador señala el `seq` exacto; al restaurar, la cadena vuelve a cuadrar |

## Resultados

### En el equipo del Integrante 2 (Windows 11, Git Bash, PostgreSQL 18), 29 de noviembre

| Prueba | Resultado |
|---|---|
| Integración A: simulador → Julia → Java → base | 16 lecturas confirmadas, 0 pendientes; la base subió +14 lecturas y +2 anomalías; cadena íntegra (+16 eslabones) |
| Integración B: Java caído y reiniciado (equivale a la prueba 2) | `confirmadas` +390, filas en la base +390, eslabones +390; `recibidas = confirmadas = 406`, 0 pendientes. **Fallo encontrado:** durante la caída, `/estado` de Julia mostraba `java_disponible: true`; se avisó a la Integrante 3 |
| Integración C: pregunta de investigador → Java → Prolog | 200, con `snapshot_version` y `origen_evidencia: peticion` |
| 7. Manipulación | Alteración detectada en `seq 413` (`t-26d53669-b`, "el contenido del registro cambió"); al restaurar, mismo hash final que antes |

### En el entorno de pruebas de cierre (Linux, PostgreSQL 16, GHC 9.4, Julia 1.9, SWI-Prolog 9), 1 de diciembre

Partiendo de una base vacía con `./run.sh`: 57 eventos y 13 problemas de Haskell.

| Prueba | Resultado |
|---|---|
| 1. Prolog caído | 503 en 4 s; Java vivo; 138 consultas antes y después (nada inventado); con Prolog de vuelta, 200. **Fallo encontrado:** el mensaje decía "Prolog no disponible: null"; **corrección:** ahora dice "sin conexión" |
| 2. Java caído 30 s con el simulador en modo continuo | 382 lecturas pendientes en la cola; al volver Java, `recibidas = confirmadas = 430` y 430 lecturas en la base; cadena íntegra |
| 3. Julia con `kill -9` | Recibidas 430 → 430, confirmadas 430 → 430 |
| 4. PostgreSQL detenido | `POST /consultas` → 503 "Base de datos no disponible"; `/ping` sigue respondiendo; al arrancar PostgreSQL, 200 sin reiniciar Java; `/integridad` → íntegra (782 eslabones) |
| 5. 50 consultas simultáneas | **Fallo encontrado:** casi cada consulta recibía una versión distinta, porque los eslabones de las propias consultas subían la versión. **Corrección:** la versión cuenta solo evidencia, problemas y correcciones (bitácora, 1 dic). Después: 48 respuestas idénticas con la misma versión y 2 con la siguiente (llegó una lectura a mitad de la ráfaga); la reconstrucción de una de ellas, idéntica |
| 6. Alerta en vivo | Pregunta "¿quién pudo estar en ALM entre 02:55 y 03:05?" → no se puede saber; el simulador transmite el uso de JS-01 en P7 a las 02:58 → alerta "posible: okafor" solo para ese investigador; reconstrucción de la consulta nueva, idéntica |

## Pendiente de repetir en el equipo de la sustentación

Correr la tabla completa una vez más el día anterior, con `./run.sh` desde cero, y anotar aquí los resultados.
