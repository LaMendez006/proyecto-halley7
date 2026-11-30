# Halley-7 · Sistema forense

Proyecto final de Paradigmas del Lenguaje. Usa cuatro lenguajes y una base de datos:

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
| PostgreSQL | 16 (nativo) | `psql --version` |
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
./stop.sh                # detiene todo
```

`run.sh` hace lo siguiente:

1. carga la configuración;
2. prepara la base (`scripts/setup_db.sh`);
3. compila Java e instala los paquetes de Julia;
4. arranca Java, Prolog y Julia;
5. espera a que respondan;
6. ejecuta Haskell sobre `data/entrada`.

Opciones: `--sin-compilar`, `--sin-haskell`, `--help`.

Para trabajar con la **base de pruebas** (la base no permite borrar, y `halley7` es la de la demo):

```bash
HALLEY_ENV_FILE=config/halley-test.env ./run.sh
```

## Servicios

| Servicio | Puerto | Endpoints principales | Log |
|---|---|---|---|
| Java | 8080 | `/ping`, `POST /evidencia`, `POST /consultas` | `logs/java.log` |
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

Si Java no está arriba o todavía no expone `/problemas` y `/consultas`, se
usa la salida de Haskell:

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
( cd java && mvn test )                              # Java
( cd haskell && cabal test )                         # Haskell
./scripts/verificar_cadena.sh                        # integridad de la cadena de hashes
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

Más detalles en `docs/`:

- `BITACORA.md`: decisiones técnicas;
- `no_se_puede_saber.md`: cómo decide Prolog;
- `formato_hash.md`: formato canónico de la cadena de hashes.
