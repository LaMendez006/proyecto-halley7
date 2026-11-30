#  ====================================================================
#  Halley-7 · Reenvio.jl — de la cola durable a Java, con reintentos
#  Responsable: Integrante 3 (Julia, capacidad C3)
#
#  Una TAREA (corrutina de Julia) saca lotes de la cola y los envía a
#      POST $JAVA/evidencia   {"eventos": [...]}
#  Lo que responde Java decide qué pasa con cada lectura:
#
#    200        guardado (o ya existía: Java es idempotente por id)
#               -> confirmar!: deja de estar pendiente.
#    400        el dato es inválido; reintentarlo no sirve
#               -> si el lote tenía varias, se reenvían una por una para
#                  encontrar la mala; esa va a rechazados.log con el
#                  motivo y las demás se confirman.
#    503 / sin conexión / otro
#               -> Java o la base no están disponibles: NO se confirma
#                  nada y se espera 1, 2, 4, 8... hasta 30 s antes de
#                  reintentar. Las lecturas siguen seguras en el disco.
#
#  Solo se confirma con un 200. Nunca se da por enviada una lectura
#  que Java no guardó.
#  ====================================================================
module Reenvio

using HTTP
using JSON3
using Dates
using ..Cola
using ..Lecturas: es_problema

export Reenviador, iniciar_reenvio!, detener_reenvio!, despertar!, estado_reenvio

Base.@kwdef mutable struct Reenviador
    cola::ColaDurable
    url::String                        # http://localhost:8080/evidencia
    tam_lote::Int = 50
    espera_inicial::Float64 = 1.0      # segundos
    espera_maxima::Float64 = 30.0
    # estado (lo muestra GET /estado)
    activo::Bool = false
    java_disponible::Bool = false
    enviados::Int = 0
    rechazados::Int = 0
    intentos_fallidos::Int = 0
    ultimo_error::String = ""
    ultimo_error_en::String = ""       # cuándo ocurrió (para no confundirlo con el presente)
    ultimo_envio::String = ""
    aviso::Channel{Nothing} = Channel{Nothing}(1)   # "hay lecturas nuevas"
    tarea::Union{Task,Nothing} = nothing
end

"Avisa a la tarea de reenvío que llegó algo (no bloquea)."
despertar!(r::Reenviador) = (isready(r.aviso) || put!(r.aviso, nothing); nothing)

function iniciar_reenvio!(r::Reenviador)
    r.activo = true
    r.tarea = @async bucle(r)
    r
end

function detener_reenvio!(r::Reenviador)
    r.activo = false
    despertar!(r)
    r.tarea === nothing || wait(r.tarea)
    nothing
end

estado_reenvio(r::Reenviador) = Dict{String,Any}(
    "java_disponible"   => r.java_disponible,
    "enviados"          => r.enviados,
    "rechazados_java"   => r.rechazados,
    "intentos_fallidos" => r.intentos_fallidos,
    "ultimo_error"      => r.ultimo_error,
    "ultimo_error_en"   => r.ultimo_error_en,
    "ultimo_envio"      => r.ultimo_envio)

# --------------------------------------------------------------------
# El bucle
# --------------------------------------------------------------------
function bucle(r::Reenviador)
    espera = r.espera_inicial
    while r.activo
        lote = proximos(r.cola, r.tam_lote)
        if isempty(lote)
            esperar_aviso(r, 1.0)          # duerme hasta que llegue algo
            continue
        end
        if enviar_lote(r, lote)
            espera = r.espera_inicial      # todo bien: sin espera
        else
            esperar_aviso(r, espera)       # falló: espera creciente
            espera = min(espera * 2, r.espera_maxima)
        end
    end
end

#  Espera hasta `seg` segundos o hasta que alguien llame despertar!.
function esperar_aviso(r::Reenviador, seg::Real)
    t = Timer(_ -> despertar!(r), seg)
    take!(r.aviso)
    close(t)
end

"""
    enviar_lote(r, lote) -> Bool

`true` si Java contestó (200 o 400): el lote quedó resuelto.
`false` si hay que reintentar más tarde.
"""
function enviar_lote(r::Reenviador, lote)
    status, cuerpo = post_java(r, lote)
    ids = [string(x["id"]) for x in lote]
    if status == 200
        confirmar!(r.cola, ids)
        r.enviados += length(ids)
        r.java_disponible = true
        r.ultimo_envio = string(now(UTC))
        return true
    elseif status == 400
        r.java_disponible = true
        if length(lote) == 1
            rechazar!(r.cola, ids, "HTTP 400: " * cuerpo)
            r.rechazados += 1
            return true
        end
        # Hay al menos una mala: se aísla enviándolas de a una.
        for x in lote
            enviar_lote(r, [x]) || return false
        end
        return true
    else
        r.java_disponible = false
        r.intentos_fallidos += 1
        r.ultimo_error = status == 0 ? cuerpo : "HTTP $status: $cuerpo"
        r.ultimo_error_en = string(now(UTC))
        return false
    end
end

#  (status, cuerpo). status = 0 si no hubo conexión.
function post_java(r::Reenviador, lote)
    # La cola guarda eventos y problemas; Java los recibe en dos listas.
    eventos   = [x for x in lote if !es_problema(x)]
    problemas = [delete!(copy(x), "registro") for x in lote if es_problema(x)]
    cuerpo = JSON3.write(Dict("eventos" => eventos, "problemas" => problemas))
    try
        resp = HTTP.post(r.url, ["Content-Type" => "application/json"], cuerpo;
                         status_exception = false, retry = false,
                         connect_timeout = 5, tiempo_limite(15)...)
        return (Int(resp.status), String(resp.body))
    catch e
        return (0, "sin conexión con Java: " * sprint(showerror, e)[1:min(end, 200)])
    end
end

#  HTTP.jl 1.x usa `readtimeout`; HTTP.jl 2.x lo renombró.
tiempo_limite(seg) = pkgversion(HTTP) >= v"2" ? (; request_timeout = seg) : (; readtimeout = seg)

end # module
