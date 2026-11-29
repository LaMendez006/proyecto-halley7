#!/usr/bin/env bash
# =====================================================================
# Halley-7 · Verifica la cadena de hashes de la evidencia
# Responsable: Integrante 2 (Java + BD)
#
# Uso:  ./scripts/verificar_cadena.sh
#       HALLEY_ENV_FILE=config/halley-test.env ./scripts/verificar_cadena.sh
#
# Recalcula cada eslabón de la cadena y busca registros sin eslabón.
# Imprime el resultado en JSON y termina con:
#     0 = evidencia íntegra
#     1 = evidencia ALTERADA (el JSON dice el primer registro afectado)
#     2 = no se pudo verificar (base apagada, falta compilar...)
#
# No necesita que el servidor Java esté corriendo: usa el mismo jar en
# modo "verificar" y se conecta directo a PostgreSQL.
# =====================================================================
set -euo pipefail

RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$RAIZ"

ENV_FILE="${HALLEY_ENV_FILE:-config/halley.env}"
if [[ ! -f "$ENV_FILE" ]]; then
    echo "ERROR: no existe $ENV_FILE" >&2
    exit 2
fi
# Igual que setup_db.sh: se quitan los \r por si el archivo tiene CRLF.
set -a
# shellcheck disable=SC1090
source <(tr -d '\r' < "$ENV_FILE")
set +a

JAR=java/target/halley.jar
if [[ ! -f "$JAR" ]]; then
    echo "Compilando el servidor Java (no se encontró $JAR)..." >&2
    ( cd java && mvn -q package -DskipTests ) || exit 2
fi

# "set +e" para capturar el código de salida de Java sin que el script se corte.
set +e
# stdout.encoding=UTF-8: que las tildes del mensaje salgan bien en la consola.
java -Dstdout.encoding=UTF-8 -jar "$JAR" verificar
codigo=$?
set -e

case $codigo in
    0) echo "Resultado: evidencia ÍNTEGRA." ;;
    1) echo "Resultado: evidencia ALTERADA. Ver 'roto' arriba." >&2 ;;
    *) echo "Resultado: no se pudo verificar." >&2 ;;
esac
exit $codigo
