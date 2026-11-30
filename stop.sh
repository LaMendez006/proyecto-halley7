#!/usr/bin/env bash
# =====================================================================
# Halley-7 · stop.sh — detiene lo que arrancó run.sh
#
# Uso:  ./stop.sh
#
# Lee run/pids ("nombre pid" por línea), pide a cada proceso que termine
# y espera hasta 10 s. Si alguno sigue vivo, lo fuerza. En Windows (Git
# Bash) además busca por PUERTO con netstat/taskkill, por si el PID de
# Git Bash ya no corresponde al proceso de Windows.
#
# No toca PostgreSQL ni borra nada: la cola de Julia (data/queue) y la
# base se conservan.
# =====================================================================
set -uo pipefail

RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$RAIZ"

ENV_FILE="${HALLEY_ENV_FILE:-config/halley.env}"
if [[ -f "$ENV_FILE" ]]; then
    set -a
    # shellcheck disable=SC1090
    source <(tr -d '\r' < "$ENV_FILE")
    set +a
fi
PUERTOS=("${HALLEY_JAVA_PORT:-8080}" "${HALLEY_PROLOG_PORT:-8082}" "${HALLEY_JULIA_PORT:-8083}")

es_windows() { [[ "$(uname -s)" == MINGW* || "$(uname -s)" == MSYS* || "$(uname -s)" == CYGWIN* ]]; }

# 1. Por PID (run/pids), en orden inverso al arranque: Julia, Prolog, Java.
if [[ -f run/pids ]]; then
    tac run/pids 2>/dev/null | while read -r nombre pid; do
        [[ -n "${pid:-}" ]] || continue
        if kill -0 "$pid" 2>/dev/null; then
            kill "$pid" 2>/dev/null
            for _ in $(seq 1 20); do
                kill -0 "$pid" 2>/dev/null || break
                sleep 0.5
            done
            if kill -0 "$pid" 2>/dev/null; then
                kill -9 "$pid" 2>/dev/null
                echo "  $nombre (pid $pid): forzado"
            else
                echo "  $nombre (pid $pid): detenido"
            fi
        else
            echo "  $nombre (pid $pid): ya no estaba corriendo"
        fi
    done
    rm -f run/pids
else
    echo "  No hay run/pids (¿se arrancó con ./run.sh?)"
fi

# 2. En Windows: lo que siga escuchando en los puertos del sistema.
if es_windows; then
    for p in "${PUERTOS[@]}"; do
        netstat -ano 2>/dev/null | tr -d '\r' | awk -v p=":$p" '$2 ~ p"$" && $4 == "LISTENING" {print $5}' | sort -u |
        while read -r wpid; do
            [[ -n "$wpid" && "$wpid" != 0 ]] || continue
            taskkill //PID "$wpid" //T //F > /dev/null 2>&1 && echo "  puerto $p: proceso $wpid detenido"
        done
    done
fi

# 3. Comprobación final.
quedan=0
for p in "${PUERTOS[@]}"; do
    if curl -s -o /dev/null --max-time 1 "http://127.0.0.1:$p/ping"; then
        echo "  ATENCIÓN: algo sigue respondiendo en el puerto $p"; quedan=1
    fi
done
[[ $quedan == 0 ]] && echo "Halley-7 detenido."
exit $quedan
