#!/usr/bin/env bash
# =====================================================================
# Halley-7 · Demostración de manipulación de evidencia (sustentación)
# Responsable: Integrante 2 (Java + BD)
#
# Uso:  ./scripts/demo_manipulacion.sh [id_de_evidencia]
#       (sin id, usa el último registro de evidencia)
#
# Simula a un atacante con TODOS los privilegios (superusuario):
#   1. Verifica la cadena: debe estar íntegra.
#   2. Desactiva el trigger solo-anexo y altera el texto crudo del registro.
#   3. Verifica de nuevo: debe detectar el registro exacto alterado.
#   4. Restaura el valor original y reactiva el trigger (siempre, aunque
#      algo falle a mitad, gracias a "trap").
#   5. Verifica una última vez: vuelve a estar íntegra.
#
# Necesita HALLEY_DB_ADMIN_USER y HALLEY_DB_ADMIN_PASSWORD en halley.env.
# Úsenlo solo en la base de la demo, nunca con evidencia real.
# =====================================================================
set -euo pipefail

RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$RAIZ"

ENV_FILE="${HALLEY_ENV_FILE:-config/halley.env}"
set -a
# shellcheck disable=SC1090
source <(tr -d '\r' < "$ENV_FILE")
set +a

# psql como administrador, devolviendo solo el valor (-tA) y sin avisos.
psql_admin() {
    PGPASSWORD="$HALLEY_DB_ADMIN_PASSWORD" PGCLIENTENCODING=UTF8 psql -h "$HALLEY_DB_HOST" -p "$HALLEY_DB_PORT" \
        -U "$HALLEY_DB_ADMIN_USER" -d "$HALLEY_DB_NAME" -X -q -tA -v ON_ERROR_STOP=1 "$@"
}

# Registro a alterar: el indicado o el último que entró.
ID="${1:-$(psql_admin -c "SELECT id FROM evidencia ORDER BY seq DESC LIMIT 1")}"
if [[ -z "$ID" ]]; then
    echo "No hay evidencia cargada. Primero envíen datos a POST /evidencia." >&2
    exit 1
fi
# El valor original se guarda para restaurarlo después.
ORIGINAL="$(psql_admin -v id="$ID" <<'SQL'
SELECT crudo FROM evidencia WHERE id = :'id'
SQL
)"

restaurar() {
    echo
    echo "== 4. Restaurando el valor original y reactivando el trigger"
    psql_admin -v id="$ID" -v orig="$ORIGINAL" <<'SQL'
UPDATE evidencia SET crudo = :'orig' WHERE id = :'id';
ALTER TABLE evidencia ENABLE TRIGGER evidencia_solo_anexo;
SQL
}

echo "== 1. Verificación inicial"
./scripts/verificar_cadena.sh || { echo "La cadena ya estaba rota; se cancela la demo." >&2; exit 1; }

# Desde aquí, pase lo que pase, se restaura al salir.
trap restaurar EXIT

echo
echo "== 2. Atacante: desactiva el trigger y altera '$ID'"
echo "   antes:   $ORIGINAL"
psql_admin -v id="$ID" <<'SQL'
ALTER TABLE evidencia DISABLE TRIGGER evidencia_solo_anexo;
UPDATE evidencia SET crudo = crudo || ' [ALTERADO]' WHERE id = :'id';
SQL
echo "   después: $ORIGINAL [ALTERADO]"

echo
echo "== 3. Verificación tras la manipulación (debe fallar)"
if ./scripts/verificar_cadena.sh; then
    echo "ERROR: la manipulación NO se detectó" >&2
    exit 1
fi

restaurar
trap - EXIT   # ya se restauró; no repetir al salir

echo
echo "== 5. Verificación final"
./scripts/verificar_cadena.sh
