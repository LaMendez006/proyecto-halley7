# Julia

Esta carpeta contiene dos capacidades:

- **C3 — recepción en vivo** (`main.jl`, `Receptor.jl`, `Cola.jl`, `Reenvio.jl`, `Simulador.jl`, `Anomalias.jl`), del Integrante 3.
- **C6 — informe del caso** (`Informe.jl`, `generar_informe.jl`), del Integrante 1.

## Generar el informe

Desde la raíz del repositorio:

```bash
julia --project=julia julia/src/generar_informe.jl
```

Si Java no está arriba o todavía no expone `/problemas` y `/consultas`, se
puede usar la salida que dejó Haskell:

```bash
julia --project=julia julia/src/generar_informe.jl --offline
```

El resultado queda en `informe/informe.html`.

Opciones:

```text
--java URL      URL base de Java (por defecto http://127.0.0.1:8080)
--salida RUTA   archivo HTML de salida
--offline       usa salida/timeline.json y salida/problemas.json
--ayuda, -h     muestra la ayuda
```

El informe incluye resumen, línea de tiempo, problemas, preguntas/respuestas
e integridad. La sección de problemas y consultas se completa cuando Java
exponga `GET /problemas` y `GET /consultas`.

## Pruebas

```bash
julia --project=julia julia/test/runtests.jl
```

En este equipo Smart App Control bloquea algunos binarios de paquetes; si
ocurre, se puede ejecutar con:

```bash
julia --compiled-modules=no --project=julia julia/test/runtests.jl
```
