#!/usr/bin/env bash
# =====================================================================
# Halley-7 · Prueba de consultas simultáneas (C4, criterio 12)
#
# Uso:  ./scripts/prueba_concurrencia.sh [N] [--con-evidencia]
#       N = cantidad de consultas a la vez (por defecto 20)
#       --con-evidencia: a mitad de la ráfaga envía una lectura en vivo,
#                        para ver que cada consulta es coherente con SU snapshot.
#
# Requiere el sistema arriba (./run.sh). Lanza N veces, en paralelo, la misma
# pregunta (¿quién pudo usar LP-04 a las 01:39:47?) con N investigadores
# distintos. Luego agrupa las respuestas por snapshot_version y comprueba
# que dentro de cada grupo TODAS sean idénticas (se ignoran solo el id de
# la consulta y el nombre del investigador). Al final reconstruye una de
# ellas para mostrar el criterio 10.
# Termina con 0 si todo es consistente y 1 si no.
# =====================================================================
set -uo pipefail
RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$RAIZ"
ENV_FILE="${HALLEY_ENV_FILE:-config/halley.env}"
[[ -f "$ENV_FILE" ]] && { set -a; source <(tr -d '\r' < "$ENV_FILE"); set +a; }
URL="http://127.0.0.1:${HALLEY_JAVA_PORT:-8080}"

N=20; CON_EVIDENCIA=no
for a in "$@"; do
    case "$a" in
        --con-evidencia) CON_EVIDENCIA=si ;;
        ''|*[!0-9]*) echo "Opción desconocida: $a" >&2; exit 2 ;;
        *) N="$a" ;;
    esac
done
curl -s -o /dev/null --max-time 3 "$URL/ping" || { echo "Java no responde en $URL (¿./run.sh?)" >&2; exit 2; }

DIR="$(mktemp -d)"
PREGUNTA='{"pregunta":"quien_pudo_usar_tarjeta","tarjeta":"LP-04","hora":"01:39:47"}'
echo "Lanzando $N consultas simultáneas..."
inicio=$(date +%s)
for ((i = 1; i <= N; i++)); do
    curl -s -X POST "$URL/consultas" -H "Content-Type: application/json" \
         -d "{\"investigador\":\"inv-$i\",\"pregunta\":$PREGUNTA}" > "$DIR/$i.json" &
    if [[ "$CON_EVIDENCIA" == si && $i -eq $((N / 2)) ]]; then
        sello="$(date +%s%N)"
        curl -s -X POST "$URL/evidencia" -H "Content-Type: application/json" -d \
          "{\"eventos\":[{\"id\":\"vivo-prueba-$sello\",\"fuente\":\"vivo\",\"origen\":\"vivo\",\"tipo\":\"lectura_temperatura\",\"modulo\":\"ALM\",\"ts_utc\":\"2041-06-14T03:30:00Z\",\"estado\":\"valido\",\"datos\":{\"sensor\":\"T-ALM\",\"celsius\":-7.6},\"crudo\":\"prueba de concurrencia\"}]}" \
          > "$DIR/evidencia.json" &
    fi
done
wait
fin=$(date +%s)

fallidas=0; declare -A huellas
for ((i = 1; i <= N; i++)); do
    f="$DIR/$i.json"
    if ! grep -q '"consulta_id"' "$f"; then
        fallidas=$((fallidas + 1)); echo "  consulta $i sin respuesta: $(head -c 200 "$f")"; continue
    fi
    version="$(grep -o '"snapshot_version":[0-9]*' "$f" | head -1 | cut -d: -f2)"
    # Lo que debe ser igual: todo menos el id de la consulta y el investigador.
    huella="$(sed -e 's/"consulta_id":"[^"]*",//' -e 's/"investigador":"[^"]*",//' "$f" | sha256sum | cut -c1-16)"
    huellas["$version"]+="$huella "
done

echo
echo "Resultado ($((fin - inicio)) s):"
consistente=si
for v in "${!huellas[@]}"; do
    distintas="$(echo "${huellas[$v]}" | tr ' ' '\n' | sed '/^$/d' | sort -u | wc -l)"
    total="$(echo "${huellas[$v]}" | wc -w)"
    if [[ "$distintas" == 1 ]]; then
        echo "  snapshot $v: $total respuestas, todas IDÉNTICAS"
    else
        echo "  snapshot $v: $total respuestas, $distintas DISTINTAS  <-- inconsistencia"; consistente=no
    fi
done
[[ "$CON_EVIDENCIA" == si ]] && echo "  (lectura en vivo enviada a mitad de la ráfaga: $(head -c 120 "$DIR/evidencia.json"))"
[[ $fallidas == 0 ]] || { echo "  $fallidas consultas no respondieron"; consistente=no; }

uno="$(grep -o '"consulta_id":"[^"]*"' "$DIR/1.json" | cut -d'"' -f4)"
if [[ -n "$uno" ]]; then
    echo
    echo "Reconstrucción de $uno:"
    curl -s "$URL/consultas/$uno/reconstruir" | grep -o '"identica":[a-z]*' | sed 's/^/  /'
fi
rm -rf "$DIR"
[[ "$consistente" == si ]] && { echo; echo "OK: consultas simultáneas consistentes."; exit 0; }
echo; echo "FALLÓ: hay respuestas inconsistentes."; exit 1
