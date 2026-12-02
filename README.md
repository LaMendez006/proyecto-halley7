# Halley-7 · Sistema forense

Proyecto final de Paradigmas del Lenguaje (2026-03).
Autores: **Camila Méndez** (Haskell C1, Julia C6), **Sebastián Villaneda** (Java C4 y C5, PostgreSQL) y **Milerick Henao** (Prolog C2, Julia C3).

Usa cuatro lenguajes y una base de datos:

- Haskell (C1);
- Prolog (C2);
- Julia (C3);
- Java (C4 y C5);
- PostgreSQL.

Se levanta **sin Docker**, con un solo comando.

## Requisitos (versiones probadas)

| Herramienta | Versión | Comprobar |
|---|---|---|
| JDK + Maven | 21 + 3.9 | `java -version`, `mvn -v` |
| SWI-Prolog | 9.x | `swipl --version` |
| Julia | 1.10 o superior | `julia --version` |
| GHC + cabal | 9.4 o superior | `ghc --version`, `cabal --version` |
| PostgreSQL | 16 o 18 (nativo) | `psql --version` |
| curl, bash | — | en Windows: **Git Bash** |

## Primera vez

```bash
cp config/halley.env.example config/halley.env
#   editar las claves:
#   - HALLEY_DB_ADMIN_PASSWORD = clave del usuario postgres
#   - HALLEY_DB_PASSWORD       = clave nueva para la aplicación
chmod +x run.sh stop.sh scripts/*.sh
```

## Un solo comando

```bash
./run.sh                 # arranca todo
./run.sh --simular=60    # ... y además inicia el simulador de lecturas en vivo
./run.sh --informe       # ... y al final genera informe/informe.html
./stop.sh                # detiene todo
```

Después abrir **http://localhost:8080**: línea de tiempo, problemas de las fuentes,
preguntas, alertas en vivo, consultas guardadas (con "Reconstruir"), integridad y
correcciones.

`run.sh` hace lo siguiente:

1. carga la configuración;
2. comprueba que PostgreSQL responda (y, si puede, lo arranca);
3. prepara la base (`scripts/setup_db.sh`);
4. compila Java e instala los paquetes de Julia;
5. arranca Java, Prolog y Julia;
6. espera a que respondan;
7. ejecuta Haskell sobre `data/entrada`. **Si Haskell no está o falla, se detiene con
   error**: sin los ocho archivos la demostración no responde el caso.

Opciones: `--simular=N`, `--informe`, `--sin-compilar`, `--sin-haskell` (solo para pruebas), `--help`.

Para trabajar con la **base de pruebas** (la base no permite borrar, y `halley7` es la de la demo):

```bash
HALLEY_ENV_FILE=config/halley-test.env ./run.sh
```

## Guion de la demostración (10 minutos)

```bash
./run.sh                                 # 1. desde cero: base, servicios y los 8 archivos
```

2. Abrir http://localhost:8080 y preguntar, por ejemplo:
   - ¿Quién pudo usar LP-04 a las 01:39:47?
   - ¿Dónde pudo estar Vidal a las 01:29? · ¿Dónde pudo estar Irene a las 01:45?
   - ¿Quién pudo estar en ALM entre 01:50 y 02:00? (apagón: "no se puede saber")
   - ¿Quién pudo estar en ALM entre 02:55 y 03:05? (deja esta pregunta vigilada)
3. Iniciar el simulador:
   `curl -X POST 127.0.0.1:8083/simulador/iniciar -H "Content-Type: application/json" -d '{"velocidad":600}'`.
   Llegan temperaturas (con la anomalía de 01:50–02:00) y, después, tarjetas y presencia
   de `data/simulacion/guion_vivo.jsonl`. Al pasar JS-01 por P7 a las 02:58, la página
   muestra la alerta solo a quien hizo la última pregunta.
4. "Reconstruir" una consulta guardada y "Verificar la cadena".
5. `./scripts/generar_informe.sh` y abrir `informe/informe.html`.

Pruebas de robustez (5 minutos): `./scripts/prueba_robustez.sh prolog|java|julia|postgres`,
`./scripts/prueba_concurrencia.sh 20`, una corrección desde la página y
`./scripts/demo_manipulacion.sh`. Resultados en `docs/pruebas_robustez.md`.

## Servicios

| Servicio | Puerto | Endpoints principales | Log |
|---|---|---|---|
| Java | 8080 | `/`, `/ping`, `/evidencia`, `/problemas`, `/consultas`, `/consultas/{id}/reconstruir`, `/correcciones`, `/integridad`, `/alertas` (SSE) | `logs/java.log` |
| Prolog | 8082 | `/ping`, `POST /preguntar` | `logs/prolog.log` |
| Julia | 8083 | `/ping`, `POST /lectura`, `/estado`, `/simulador/...` | `logs/julia.log` |

Ver los logs en vivo: `tail -f logs/julia.log`.

## Haskell (C1)

El integrador lee los ocho archivos, genera la línea de tiempo y los
problemas, y opcionalmente los envía a Java:

```bash
cd haskell
cabal run halley-integrador -- ../data/entrada
cabal run halley-integrador -- ../data/entrada --enviar
```

La salida queda en `salida/timeline.json` y `salida/problemas.json`.
Si Smart App Control bloquea el ejecutable, se puede usar GHCi:

```bash
cabal exec ghci -- -isrc app/Main.hs -e main
```

## Informe del caso (C6)

Julia genera el informe en `informe/informe.html`:

```bash
julia --project=julia julia/src/generar_informe.jl
```

Con el sistema arriba (lee evidencia, problemas, consultas e integridad de Java):

```bash
./scripts/generar_informe.sh
```

Si Java no está arriba, se usa la salida de Haskell (sin la sección de consultas):

```bash
julia --project=julia julia/src/generar_informe.jl --offline
```

En este equipo, si Smart App Control bloquea paquetes de Julia:

```bash
julia --compiled-modules=no --project=julia julia/src/generar_informe.jl --offline
```

## Pruebas por componente

```bash
swipl -g run_tests -t halt prolog/tests.plt          # Prolog
julia --project=julia julia/test/runtests.jl         # Julia
( cd java && mvn test )                              # Java (sin base)
HALLEY_TEST_DB=1 mvn -f java/pom.xml test            # Java contra la base de pruebas (cargar antes config/halley-test.env)
( cd haskell && cabal test )                         # Haskell
./scripts/verificar_cadena.sh                        # integridad de la cadena de hashes
./scripts/prueba_concurrencia.sh 50 --con-evidencia  # consultas simultáneas
./scripts/prueba_robustez.sh todas                   # componentes caídos
```

Si Smart App Control bloquea los ejecutables recién compilados, usar las
variantes con GHCi (`haskell/README.md`) y `--compiled-modules=no` para Julia
(`julia/README.md`).

## Problemas comunes

| Síntoma | Solución |
|---|---|
| `setup_db.sh`: no me pude conectar | PostgreSQL apagado, o la clave del admin en `halley.env` es incorrecta |
| "ya hay un servicio en el puerto ..." | Quedó una ejecución anterior: `./stop.sh` |
| Julia tarda en arrancar la primera vez | Es normal: precompila los paquetes (hasta unos minutos) |
| En Windows, las claves fallan | Usar Git Bash; los scripts ya quitan los `\r` del `.env` |
| `curl` desde CMD da "no es JSON válido" | En CMD las comillas simples no sirven: usar Git Bash o `-d "{\"campo\":1}"` |
| "PostgreSQL no está corriendo" | `run.sh` intenta `net start postgresql-x64-18`; si tu servicio se llama distinto: `HALLEY_PG_SERVICE=postgresql-x64-16 ./run.sh` (o arrancarlo en "Servicios") |
| "no encuentro 'cabal'" o Haskell falla | Instalar GHCup. Si Smart App Control bloquea el ejecutable: `HALLEY_HASKELL_CMD='cabal exec ghci -- -isrc app/Main.hs -e ":main ../data/entrada --enviar"' ./run.sh` |
| Julia bloqueada por Smart App Control | `HALLEY_JULIA_FLAGS="--compiled-modules=no" ./run.sh` |
| `permission denied` en `dist-newstyle` o `target` | El repositorio está en OneDrive: pausar la sincronización o moverlo fuera de OneDrive |

Más detalles en `docs/`:

- `BITACORA.md`: decisiones técnicas;
- `no_se_puede_saber.md`: cómo decide Prolog;
- `formato_hash.md`: formato canónico de la cadena de hashes;
- `contrato.md`: endpoints y JSON entre componentes;
- `arquitectura.md`: componentes y responsabilidades;
- `pruebas_robustez.md`: pruebas de fallas y sus resultados;
- `preguntas_sustentacion.md`: ensayo de la sustentación cruzada;
- `informe_escrito.md` y `Informe_Halley7.pdf`: informe escrito;
- `USO_IA.md`: declaración de uso de inteligencia artificial.

## Versión final

Cuando los tres hayan hecho sus commits y el PR esté unido a `develop` (y `develop` a `main`):

```bash
git tag -a v1.0 -m "Halley-7: versión de la sustentación"
git push origin v1.0
```
