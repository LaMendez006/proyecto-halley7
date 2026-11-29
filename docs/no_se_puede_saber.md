# Cómo decide Prolog: posible, imposible o no se puede saber

Responsable: Integrante 3 · Código: `prolog/reglas.pl` (predicado `clasificar/7`)

Para cada persona P, módulo M e intervalo [D, H], las reglas se revisan **en este orden** y gana la primera que se cumple:

| # | Condición | Resultado | Evidencia citada |
|---|-----------|-----------|------------------|
| 1 | El sensor de presencia contó **0** personas en M y todo el intervalo cae en ese minuto | imposible | el conteo (p. ej. `pres-000008`) |
| 2 | Hay una posición conocida de P en M dentro del intervalo (tarjeta, "aquí radio", testimonio) | posible | esa evidencia |
| 3 | En **ningún** hueco entre sus posiciones conocidas le alcanza el tiempo o tiene acceso | imposible | las posiciones antes y después |
| 4 | Hay evidencia **ambigua** que incluye a P ("la doctora sigue en el B") | posible | la evidencia ambigua |
| 5 | El intervalo toca el **apagón** (01:40 a 02:15) | no_se_puede_saber | corte y restablecimiento |
| 6 | Le alcanza entre dos posiciones conocidas (hueco cerrado) | posible | las dos posiciones |
| 7 | Solo le alcanza en un hueco abierto (no se sabe dónde estaba antes o después) | no_se_puede_saber | la posición conocida más cercana |

## Principios

- **Imposible solo con evidencia en contra.** Que no haya registro no prueba nada: en el apagón no funcionan los lectores ni los sensores de presencia, y P8 se abre con palanca sin dejar registro. Confundir "no hay registro" con "no estuvo" sería tratar la negación por falla como falsedad.
- **Ventana del apagón deducida de energía (01:40 a 02:15).** La radio (01:47, 02:23) y la bitácora (01:50) indican cuándo alguien reportó el corte o la vuelta de la luz. Las tarjetas leídas a las 02:18 y 02:22 confirman que a esa hora ya había luz. Alternativa descartada: cerrar la ventana a las 02:23.
- **Durante el apagón** las puertas internas se desbloquean. Ese desbloqueo solo se usa en el tramo del recorrido que toca la ventana.
- **Tarjeta perdida.** Petrov reportó la pérdida de LP-04 el 12/06 (`bita-000002`), así que el 14/06 no se le cuenta como llave propia. El uso de LP-04 a las 01:39:47 es *sospechoso*: no lo ubica a él. Quien la usó pudo ser cualquiera que estuviera en GEN a esa hora con la tarjeta en la mano.
- **Alias ambiguo** ("doc"): se responde por cada candidato. Si los resultados difieren, la respuesta es no_se_puede_saber y se muestran ambos.
- **Márgenes.** Las horas aproximadas (bitácora 01:50 ±10 min; testimonio de Ruiz 01:30 ±5 min) amplían el intervalo a favor de "no descartar".

## Limitación conocida (para la sustentación)

No se deduce nada de la *ausencia* de un registro de tarjeta fuera del apagón. Por ejemplo, la regla no concluye que alguien "no cruzó P4 porque no hay registro". Es una mejora posible, pero exige suponer que los lectores nunca fallan y que nadie entra detrás de otra persona.
