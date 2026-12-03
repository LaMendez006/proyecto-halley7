#!/usr/bin/env bash
# =====================================================================
# Halley-7 · run.sh — levanta TODO el sistema con un solo comando
#
# Uso (desde la raíz del repositorio; en Windows, con Git Bash):
#     ./run.sh                    arranca todo
#     ./run.sh --simular=60       ... y además inicia el simulador de Julia
#     ./run.sh --sin-compilar     no recompila Java (usa el jar que ya existe)
#     ./run.sh --sin-haskell      no ejecuta el integrador de Haskell (solo para pruebas)
#     ./run.sh --informe          al final genera informe/informe.html (Julia, C6)
#     HALLEY_ENV_FILE=config/halley-test.env ./run.sh    usa la base de pruebas
#
# Atajos para equipos con Windows (ver README, "Problemas comunes"):
#     HALLEY_HASKELL_CMD='...'     comando COMPLETO que reemplaza a "cabal run" para
#                                  Haskell; se corre dentro de haskell/. Por ejemplo,
#                                  si Smart App Control bloquea el ejecutable:
#       HALLEY_HASKELL_CMD='cabal exec ghci -- -isrc app/Main.hs -e ":main ../data/entrada --enviar"' ./run.sh
#     HALLEY_JULIA_FLAGS="--compiled-modules=no"   opciones extra para julia
#     HALLEY_PG_SERVICE=postgresql-x64-18          servicio de Windows de PostgreSQL
#
# Qué hace, en orden:
#   1. Carga config/halley.env (o HALLEY_ENV_FILE), quitando los \r de Windows.
#   2. Revisa que estén las herramientas (java, mvn, swipl, julia, psql).
#   3. Comprueba que PostgreSQL responda (y, si puede, lo arranca) y prepara
#      la base con scripts/setup_db.sh (idempotente).
#   4. Compila Java (mvn package) e instala los paquetes de Julia si faltan.
#   5. Arranca Java (8080), Prolog (8082) y Julia (8083) en segundo plano.
#      Guarda los PID en run/pids y la salida de cada uno en logs/.
#   6. Espera a que cada servicio responda GET /ping.
#   7. Ejecuta Haskell sobre data/entrada (envía los 8 archivos a Java).
#      Si Haskell no está o falla, run.sh SE DETIENE con error: sin los ocho
#      archivos la demostración no tiene sentido (usa --sin-haskell a propósito).
#   8. (Opcional) inicia el simulador y genera el informe.
# Para detener todo:  ./stop.sh
# =====================================================================
set -euo pipefail

RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$RAIZ"

SIMULAR=""; COMPILAR=si; HASKELL=si; INFORME=no
for arg in "$@"; do
    case "$arg" in
        --simular=*)    SIMULAR="${arg#*=}" ;;
        --simular)      SIMULAR=60 ;;
        --sin-compilar) COMPILAR=no ;;
        --sin-haskell)  HASKELL=no ;;
        --informe)      INFORME=si ;;
        -h|--help)      sed -n '2,36p' "$0"; exit 0 ;;
        *) echo "Opción desconocida: $arg (usa --help)" >&2; exit 1 ;;
    esac
done

paso() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
ok()   { printf '    \033[32mOK\033[0m %s\n' "$*"; }
aviso(){ printf '    \033[33mAVISO\033[0m %s\n' "$*"; }
falla(){ printf '\n\033[1;31mERROR:\033[0m %s\n' "$*" >&2; exit 1; }

# ---------------------------------------------------------------------
# 1. Configuración
# ---------------------------------------------------------------------
paso "Configuración"
ENV_FILE="${HALLEY_ENV_FILE:-config/halley.env}"
[[ -f "$ENV_FILE" ]] || falla "no existe $ENV_FILE. Créalo con:  cp config/halley.env.example config/halley.env"
set -a
# shellcheck disable=SC1090
source <(tr -d '\r' < "$ENV_FILE")
set +a
export HALLEY_ENV_FILE="$ENV_FILE"          # para que setup_db.sh use el mismo
JAVA_PORT="${HALLEY_JAVA_PORT:-8080}"
PROLOG_PORT="${HALLEY_PROLOG_PORT:-8082}"
JULIA_PORT="${HALLEY_JULIA_PORT:-8083}"
export HALLEY_JAVA_URL="${HALLEY_JAVA_URL:-http://127.0.0.1:$JAVA_PORT}"
ok "$ENV_FILE (base: ${HALLEY_DB_NAME:-?}; puertos $JAVA_PORT, $PROLOG_PORT, $JULIA_PORT)"
# shellcheck disable=SC2206
JULIA_FLAGS=(${HALLEY_JULIA_FLAGS:-})

# ---------------------------------------------------------------------
# 2. Herramientas
# ---------------------------------------------------------------------
paso "Herramientas"
for h in java swipl julia psql curl; do
    command -v "$h" >/dev/null || falla "no encuentro '$h' en el PATH (ver README: requisitos)"
done
[[ "$COMPILAR" == no ]] || command -v mvn >/dev/null || falla "no encuentro 'mvn' (o usa --sin-compilar si ya tienes java/target/halley.jar)"
if [[ "$HASKELL" == si && -z "${HALLEY_HASKELL_CMD:-}" ]]; then
    command -v cabal >/dev/null || falla "no encuentro 'cabal': sin Haskell no se cargan los 8 archivos.
       Instálalo con GHCup (ver README), define HALLEY_HASKELL_CMD, o usa --sin-haskell solo para pruebas."
fi
ok "java, swipl, julia, psql, curl$([[ $COMPILAR == si ]] && echo ', mvn')$([[ $HASKELL == si && -z ${HALLEY_HASKELL_CMD:-} ]] && echo ', cabal')"

#  ¿Ya hay algo escuchando en los puertos? (otra ejecución sin detener)
for p in "$JAVA_PORT" "$PROLOG_PORT" "$JULIA_PORT"; do
    if curl -s -o /dev/null --max-time 2 "http://127.0.0.1:$p/ping"; then
        falla "ya hay un servicio en el puerto $p. Detén la ejecución anterior con ./stop.sh"
    fi
done

mkdir -p logs run
: > run/pids

# ---------------------------------------------------------------------
# 3. Base de datos
# ---------------------------------------------------------------------
paso "PostgreSQL"
DB_HOST="${HALLEY_DB_HOST:-localhost}"; DB_PORT="${HALLEY_DB_PORT:-5432}"
pg_vivo() {
    if command -v pg_isready >/dev/null; then
        pg_isready -q -h "$DB_HOST" -p "$DB_PORT"
    else
        PGPASSWORD="${HALLEY_DB_ADMIN_PASSWORD:-}" psql -h "$DB_HOST" -p "$DB_PORT" \
            -U "${HALLEY_DB_ADMIN_USER:-postgres}" -d postgres -Atqc 'SELECT 1' >/dev/null 2>&1
    fi
}
if ! pg_vivo; then
    aviso "PostgreSQL no responde en $DB_HOST:$DB_PORT; intento arrancarlo"
    case "$(uname -s)" in
        MINGW*|MSYS*|CYGWIN*)
            net start "${HALLEY_PG_SERVICE:-postgresql-x64-18}" >/dev/null 2>&1 || true ;;
        Darwin)
            brew services start postgresql >/dev/null 2>&1 || true ;;
        *)
            if [[ -n "${PGDATA:-}" ]] && command -v pg_ctl >/dev/null; then
                pg_ctl -D "$PGDATA" -l logs/postgres.log start >/dev/null 2>&1 || true
            else
                sudo -n service postgresql start >/dev/null 2>&1 || true
            fi ;;
    esac
    for ((i = 0; i < 20; i++)); do pg_vivo && break; sleep 1; done
    pg_vivo || falla "PostgreSQL no está corriendo en $DB_HOST:$DB_PORT y no pude arrancarlo.
       Windows: abre 'Servicios' y arranca postgresql-x64-NN (o define HALLEY_PG_SERVICE y vuelve a correr).
       Linux: sudo service postgresql start · macOS: brew services start postgresql"
fi
ok "PostgreSQL responde en $DB_HOST:$DB_PORT"

paso "Base de datos (scripts/setup_db.sh)"
./scripts/setup_db.sh > logs/setup_db.log 2>&1 || { tail -n 20 logs/setup_db.log; falla "setup_db.sh falló (detalle en logs/setup_db.log)"; }
ok "base '${HALLEY_DB_NAME}' lista"

# ---------------------------------------------------------------------
# 4. Compilar / instalar
# ---------------------------------------------------------------------
if [[ "$COMPILAR" == si ]]; then
    paso "Compilando Java (mvn package)"
    ( cd java && mvn -q package -DskipTests ) > logs/mvn.log 2>&1 || { tail -n 20 logs/mvn.log; falla "Maven falló (detalle en logs/mvn.log)"; }
fi
[[ -f java/target/halley.jar ]] || falla "no existe java/target/halley.jar"
ok "java/target/halley.jar"

paso "Paquetes de Julia"
julia "${JULIA_FLAGS[@]}" --project=julia -e 'using Pkg; Pkg.instantiate()' > logs/julia_pkg.log 2>&1 || { tail -n 20 logs/julia_pkg.log; falla "no se pudieron instalar los paquetes de Julia"; }
ok "julia/Project.toml instanciado"

# ---------------------------------------------------------------------
# 5. Arrancar los servicios
# ---------------------------------------------------------------------
arrancar() {   # nombre, comando...
    local nombre="$1"; shift
    "$@" > "logs/$nombre.log" 2>&1 &
    echo "$nombre $!" >> run/pids
    ok "$nombre (pid $!, log en logs/$nombre.log)"
}

#  Si algo falla de aquí en adelante, se detiene lo que ya arrancó.
limpiar() { echo; aviso "deteniendo lo que alcanzó a arrancar..."; ./stop.sh >/dev/null 2>&1 || true; }
trap 'limpiar' ERR

paso "Arrancando servicios"
arrancar java   java -jar java/target/halley.jar
arrancar prolog swipl prolog/servidor.pl
arrancar julia  julia "${JULIA_FLAGS[@]}" --project=julia julia/src/main.jl

# ---------------------------------------------------------------------
# 6. Esperar a que respondan
# ---------------------------------------------------------------------
paso "Esperando a que respondan /ping"
esperar() {    # nombre, puerto, segundos
    local nombre="$1" puerto="$2" max="$3" pid
    pid="$(awk -v n="$nombre" '$1==n {print $2}' run/pids)"
    for ((i = 0; i < max; i++)); do
        if curl -s -o /dev/null --max-time 2 "http://127.0.0.1:$puerto/ping"; then
            ok "$nombre responde en el puerto $puerto"; return 0
        fi
        if ! kill -0 "$pid" 2>/dev/null; then
            tail -n 20 "logs/$nombre.log"
            limpiar; falla "$nombre se cerró al arrancar (detalle en logs/$nombre.log)"
        fi
        sleep 1
    done
    tail -n 20 "logs/$nombre.log"
    limpiar; falla "$nombre no respondió en $max s (detalle en logs/$nombre.log)"
}
esperar java   "$JAVA_PORT"   90
esperar prolog "$PROLOG_PORT" 60
esperar julia  "$JULIA_PORT"  300      # la primera vez Julia precompila

# ---------------------------------------------------------------------
# 7. Haskell: los 8 archivos -> Java
# ---------------------------------------------------------------------
if [[ "$HASKELL" == si ]]; then
    paso "Haskell: integrando data/entrada"
    if [[ -n "${HALLEY_HASKELL_CMD:-}" ]]; then
        comando_haskell=(bash -c "$HALLEY_HASKELL_CMD")
    else
        # --builddir fuera del repo: OneDrive bloquea dist-newstyle (ver bitácora).
        comando_haskell=(cabal run -v0 --builddir="$HOME/.halley-dist" halley-integrador -- ../data/entrada --enviar)
    fi
    if ( cd haskell && "${comando_haskell[@]}" ) > logs/haskell.log 2>&1 \
       && grep -q '"ok":true' logs/haskell.log; then
        ok "integrador ejecutado: $(grep -o 'Eventos: [0-9]*' logs/haskell.log | head -1), $(grep -o 'Problemas: [0-9]*' logs/haskell.log | head -1)"
    else
        tail -n 15 logs/haskell.log
        limpiar
        falla "Haskell no cargó los 8 archivos (detalle en logs/haskell.log). Sin ellos la demo no responde el caso.
       Si es un bloqueo de Windows, revisa README > Problemas comunes; para seguir sin Haskell usa --sin-haskell."
    fi
fi

# ---------------------------------------------------------------------
# 8. Simulador (opcional)
# ---------------------------------------------------------------------
if [[ -n "$SIMULAR" ]]; then
    paso "Simulador de Julia (velocidad x$SIMULAR)"
    curl -s -X POST "http://127.0.0.1:$JULIA_PORT/simulador/iniciar" \
         -H "Content-Type: application/json" -d "{\"velocidad\":$SIMULAR}" > /dev/null
    ok "transmitiendo (estado: curl 127.0.0.1:$JULIA_PORT/simulador)"
fi

# ---------------------------------------------------------------------
# 9. Informe del caso (opcional, Julia C6)
# ---------------------------------------------------------------------
if [[ "$INFORME" == si ]]; then
    paso "Informe del caso (Julia)"
    if julia "${JULIA_FLAGS[@]}" --project=julia julia/src/generar_informe.jl --java "$HALLEY_JAVA_URL" > logs/informe.log 2>&1; then
        ok "informe/informe.html (se regenera en cualquier momento con ./scripts/generar_informe.sh)"
    else
        tail -n 10 logs/informe.log
        aviso "no se pudo generar el informe (logs/informe.log); los servicios siguen arriba"
    fi
fi

trap - ERR
printf '\n\033[1;32mHalley-7 listo.\033[0m  Abrir http://localhost:%s   ·   Detener: ./stop.sh\n' "$JAVA_PORT"
