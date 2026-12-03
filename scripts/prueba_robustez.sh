#!/usr/bin/env bash
# =====================================================================
# Halley-7 · Pruebas de robustez guiadas (criterio 12, fase 9)
#
# Uso (con el sistema arriba: ./run.sh):
#   ./scripts/prueba_robustez.sh prolog     Prolog caído: Java responde 503 sin colgarse
#                                           y sin guardar nada; Prolog vuelve y responde.
#   ./scripts/prueba_robustez.sh java       Java caído mientras el simulador transmite:
#                                           la cola de Julia guarda todo y no se pierde nada.
#   ./scripts/prueba_robustez.sh julia      Julia muere con kill -9: la cola durable
#                                           sigue desde donde iba al reiniciar.
#   ./scripts/prueba_robustez.sh postgres   Guía para detener y levantar PostgreSQL.
#   ./scripts/prueba_robustez.sh todas      prolog, java y julia, una tras otra.
#
# Cada prueba imprime lo que mide y termina con OK o FALLÓ. Los resultados
# se anotan en docs/pruebas_robustez.md.
# =====================================================================
set -uo pipefail
RAIZ="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$RAIZ"
ENV_FILE="${HALLEY_ENV_FILE:-config/halley.env}"
[[ -f "$ENV_FILE" ]] && { set -a; source <(tr -d '\r' < "$ENV_FILE"); set +a; }
JAVA="http://127.0.0.1:${HALLEY_JAVA_PORT:-8080}"
PROLOG_PORT="${HALLEY_PROLOG_PORT:-8082}"
JULIA="http://127.0.0.1:${HALLEY_JULIA_PORT:-8083}"
# shellcheck disable=SC2206
JULIA_FLAGS=(${HALLEY_JULIA_FLAGS:-})

titulo() { printf '\n\033[1;36m== %s\033[0m\n' "$*"; }
bien()   { printf '\033[32mOK\033[0m %s\n' "$*"; }
mal()    { printf '\033[31mFALLÓ\033[0m %s\n' "$*"; FALLOS=$((FALLOS + 1)); }
FALLOS=0
es_windows() { [[ "$(uname -s)" == MINGW* || "$(uname -s)" == MSYS* || "$(uname -s)" == CYGWIN* ]]; }
vivo() { curl -s -o /dev/null --max-time 2 "$1/ping"; }
campo() { grep -o "\"$2\":[0-9a-z]*" <<< "$1" | head -1 | cut -d: -f2; }

# Detiene el servicio "nombre" (de run/pids) y, en Windows, lo que escuche en su puerto.
detener() {   # nombre puerto [señal]
    local nombre="$1" puerto="$2" senal="${3:-TERM}" pid
    pid="$(awk -v n="$nombre" '$1==n {print $2}' run/pids 2>/dev/null | tail -1)"
    [[ -n "$pid" ]] && kill "-$senal" "$pid" 2>/dev/null
    if es_windows; then
        netstat -ano 2>/dev/null | tr -d '\r' | awk -v p=":$puerto" '$2 ~ p"$" && $4 == "LISTENING" {print $5}' |
            sort -u | while read -r w; do [[ -n "$w" && "$w" != 0 ]] && taskkill //PID "$w" //T //F >/dev/null 2>&1; done
    fi
    for _ in $(seq 1 20); do vivo "http://127.0.0.1:$puerto" || return 0; sleep 0.5; done
    return 1
}
# Arranca de nuevo un servicio y actualiza run/pids.
arrancar() {  # nombre puerto comando...
    local nombre="$1" puerto="$2"; shift 2
    "$@" >> "logs/$nombre.log" 2>&1 &
    sed -i "/^$nombre /d" run/pids 2>/dev/null; echo "$nombre $!" >> run/pids
    for _ in $(seq 1 120); do vivo "http://127.0.0.1:$puerto" && return 0; sleep 1; done
    return 1
}
consultar() {
    curl -s -w '\n%{http_code}' -X POST "$JAVA/consultas" -H "Content-Type: application/json" \
         -d '{"investigador":"robustez","pregunta":{"pregunta":"quien_pudo_usar_tarjeta","tarjeta":"LP-04","hora":"01:39:47"}}'
}
cantidad_consultas() { campo "$(curl -s "$JAVA/consultas")" cantidad; }

prueba_prolog() {
    titulo "Prolog caído durante consultas"
    vivo "$JAVA" || { mal "Java no responde: arranca con ./run.sh"; return; }
    local antes despues r codigo t0 t1
    antes="$(cantidad_consultas)"
    detener prolog "$PROLOG_PORT" && bien "Prolog detenido" || { mal "no pude detener Prolog"; return; }
    t0=$(date +%s); r="$(consultar)"; t1=$(date +%s); codigo="$(tail -1 <<< "$r")"
    [[ "$codigo" == 503 ]] && bien "la consulta responde 503 en $((t1 - t0)) s, con mensaje claro: $(head -1 <<< "$r" | head -c 120)" \
                           || mal "se esperaba 503 y llegó $codigo"
    vivo "$JAVA" && bien "Java sigue vivo (GET /ping)" || mal "Java dejó de responder"
    despues="$(cantidad_consultas)"
    [[ "$antes" == "$despues" ]] && bien "no se guardó ninguna respuesta inventada ($antes consultas antes y después)" \
                                 || mal "cambió el número de consultas: $antes -> $despues"
    arrancar prolog "$PROLOG_PORT" swipl prolog/servidor.pl && bien "Prolog arrancó de nuevo" || { mal "Prolog no volvió"; return; }
    codigo="$(tail -1 <<< "$(consultar)")"
    [[ "$codigo" == 200 ]] && bien "con Prolog de vuelta, la consulta responde 200" || mal "con Prolog de vuelta llegó $codigo"
}

prueba_java() {
    titulo "Java caído mientras el simulador transmite (sin pérdida de lecturas)"
    vivo "$JULIA" || { mal "Julia no responde"; return; }
    local e conf0 rec0 pend conf rec
    e="$(curl -s "$JULIA/estado")"; conf0="$(campo "$e" confirmadas)"; rec0="$(campo "$e" recibidas)"
    curl -s -X POST "$JULIA/simulador/iniciar" -H "Content-Type: application/json" -d '{"velocidad":600,"continuo":true}' >/dev/null
    sleep 3
    detener java "${HALLEY_JAVA_PORT:-8080}" && bien "Java detenido" || { mal "no pude detener Java"; return; }
    echo "   esperando 30 s con Java caído..."; sleep 30
    e="$(curl -s "$JULIA/estado")"; pend="$(campo "$e" pendientes)"
    [[ "${pend:-0}" -gt 0 ]] && bien "las lecturas se acumulan en la cola durable: $pend pendientes" \
                             || mal "no hay pendientes con Java caído (¿el simulador corre?)"
    arrancar java "${HALLEY_JAVA_PORT:-8080}" java -jar java/target/halley.jar && bien "Java arrancó de nuevo" || { mal "Java no volvió"; return; }
    curl -s -X POST "$JULIA/simulador/detener" >/dev/null
    for _ in $(seq 1 60); do e="$(curl -s "$JULIA/estado")"; [[ "$(campo "$e" pendientes)" == 0 ]] && break; sleep 1; done
    conf="$(campo "$e" confirmadas)"; rec="$(campo "$e" recibidas)"; pend="$(campo "$e" pendientes)"
    [[ "$pend" == 0 && "$conf" == "$rec" ]] && bien "cola vaciada: recibidas = confirmadas = $rec (esta prueba: +$((rec - rec0)))" \
                                            || mal "quedaron lecturas sin confirmar: recibidas $rec, confirmadas $conf, pendientes $pend"
    local ok_cadena; ok_cadena="$(campo "$(curl -s "$JAVA/integridad")" ok)"
    [[ "$ok_cadena" == true ]] && bien "la cadena sigue íntegra" || mal "la cadena no está íntegra"
}

prueba_julia() {
    titulo "Julia muere con kill -9 y vuelve (cola durable)"
    vivo "$JULIA" || { mal "Julia no responde"; return; }
    local e rec0 conf0 rec conf
    e="$(curl -s "$JULIA/estado")"; rec0="$(campo "$e" recibidas)"; conf0="$(campo "$e" confirmadas)"
    detener julia "${HALLEY_JULIA_PORT:-8083}" KILL && bien "Julia muerta con kill -9" || { mal "no pude matar Julia"; return; }
    arrancar julia "${HALLEY_JULIA_PORT:-8083}" julia "${JULIA_FLAGS[@]}" --project=julia julia/src/main.jl \
        && bien "Julia arrancó de nuevo" || { mal "Julia no volvió"; return; }
    e="$(curl -s "$JULIA/estado")"; rec="$(campo "$e" recibidas)"; conf="$(campo "$e" confirmadas)"
    [[ "$rec" == "$rec0" && "$conf" -ge "$conf0" ]] && bien "la cola releyó su archivo: recibidas $rec0 -> $rec, confirmadas $conf0 -> $conf" \
                                                    || mal "la cola no coincide: recibidas $rec0 -> $rec, confirmadas $conf0 -> $conf"
}

prueba_postgres() {
    titulo "PostgreSQL detenido y levantado (guiada)"
    cat <<'TXT'
  1. Detén PostgreSQL:
       Windows: Servicios > postgresql-x64-NN > Detener   (o: net stop postgresql-x64-NN como administrador)
       Linux:   sudo service postgresql stop
  2. En la página o con curl, haz una consulta: Java responde 503 "Base de datos no disponible"
     y sigue vivo (GET /ping responde). Julia acumula lecturas en su cola.
  3. Arranca PostgreSQL de nuevo (Iniciar / net start / sudo service postgresql start).
  4. Repite la consulta: responde 200 sin reiniciar Java (cada petición abre su conexión).
  5. Verifica la cadena: ./scripts/verificar_cadena.sh  -> evidencia ÍNTEGRA.
TXT
}

case "${1:-}" in
    prolog)   prueba_prolog ;;
    java)     prueba_java ;;
    julia)    prueba_julia ;;
    postgres) prueba_postgres ;;
    todas)    prueba_prolog; prueba_java; prueba_julia ;;
    *) sed -n '2,19p' "$0"; exit 2 ;;
esac
echo
[[ $FALLOS == 0 ]] && echo "Robustez: todo OK." || echo "Robustez: $FALLOS comprobaciones fallaron."
exit $FALLOS
