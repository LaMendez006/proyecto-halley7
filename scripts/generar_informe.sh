#!/usr/bin/env bash
# =====================================================================
# Halley-7 · Genera el informe del caso (C6, Julia) desde el sistema en marcha
#
# Uso:  ./scripts/generar_informe.sh            (Java debe estar arriba: ./run.sh)
#       ./scripts/generar_informe.sh --offline  (sin Java: usa salida/*.json de Haskell)
#
# Pide a Java la evidencia (vista corregida), los problemas, las consultas
# con sus respuestas y la verificación de integridad, y escribe
# informe/informe.html. Con el mismo snapshot produce el mismo informe.
# =====================================================================
set -euo pipefail
RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$RAIZ"

ENV_FILE="${HALLEY_ENV_FILE:-config/halley.env}"
if [[ -f "$ENV_FILE" ]]; then
    set -a
    # shellcheck disable=SC1090
    source <(tr -d '\r' < "$ENV_FILE")
    set +a
fi
JAVA_URL="${HALLEY_JAVA_URL:-http://127.0.0.1:${HALLEY_JAVA_PORT:-8080}}"
# shellcheck disable=SC2206
JULIA_FLAGS=(${HALLEY_JULIA_FLAGS:-})

if [[ "${1:-}" == "--offline" ]]; then
    julia "${JULIA_FLAGS[@]}" --project=julia julia/src/generar_informe.jl --offline
else
    curl -s -o /dev/null --max-time 3 "$JAVA_URL/ping" || {
        echo "Java no responde en $JAVA_URL. Arranca el sistema con ./run.sh (o usa --offline)." >&2; exit 1; }
    julia "${JULIA_FLAGS[@]}" --project=julia julia/src/generar_informe.jl --java "$JAVA_URL"
fi
echo "Listo: informe/informe.html"
