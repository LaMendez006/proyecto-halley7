#  ====================================================================
#  Halley-7 · Simulador.jl — la estación sigue transmitiendo
#  Responsable: Integrante 3 (Julia, capacidad C3)
#
#  Reproduce las lecturas de temperatura de data/entrada/temperatura.csv
#  en TIEMPO SIMULADO y las transmite al receptor (POST /lectura), igual
#  que lo haría la estación. Después transmite, mezcladas por hora, las
#  lecturas de TARJETAS y PRESENCIA de data/simulacion/guion_vivo.jsonl
#  (el enunciado pide las tres clases de lectura en vivo). Con `continuo = true`, al terminar el
#  histórico sigue generando lecturas nuevas cada `intervalo` segundos
#  simulados ("los sensores siguen encendidos").
#
#  velocidad = 60  ->  un minuto de la estación pasa en un segundo real.
#  velocidad = 1   ->  tiempo real.
#
#  Se puede pausar, reanudar y detener mientras corre (desde HTTP con
#  /simulador/... o desde el teclado con julia/src/simular.jl).
#
#  Corre en una TAREA (@async): el receptor sigue atendiendo mientras
#  el simulador duerme entre lecturas.
#  ====================================================================
module Simulador

using Dates
using Random
using HTTP
using JSON3

export Sim, iniciar_sim!, pausar_sim!, reanudar_sim!, detener_sim!, estado_sim,
       lecturas_historicas, lecturas_guion, mezclar_lecturas, emisor_http

Base.@kwdef mutable struct Sim
    emitir::Function                 # lectura (Dict) -> :ok | :rechazada | :error
    historico::Vector{Dict{String,Any}} = Dict{String,Any}[]
    velocidad::Float64 = 60.0
    continuo::Bool = false
    intervalo::Int = 60              # segundos simulados entre lecturas generadas
    max_generadas::Int = 10_000      # tope de seguridad en modo continuo
    semilla::Int = 7                 # ruido reproducible
    # estado
    estado::Symbol = :detenido       # :detenido | :corriendo | :pausado | :terminado
    enviadas::Int = 0
    rechazadas::Int = 0
    reintentos::Int = 0
    hora_simulada::String = ""
    tarea::Union{Task,Nothing} = nothing
end

"""
    lecturas_historicas(ruta) -> Vector{Dict}

Las lecturas de temperatura.csv en orden de hora, listas para POST /lectura
(con "epoch", "sensor" y "valor").
"""
function lecturas_historicas(ruta::AbstractString)
    ls = Dict{String,Any}[]
    for linea in Iterators.drop(eachline(ruta), 1)
        partes = split(strip(linea), ',')
        length(partes) == 3 || continue
        epoch = tryparse(Int, partes[1]); valor = tryparse(Float64, partes[3])
        (epoch === nothing || valor === nothing) && continue
        push!(ls, Dict{String,Any}("epoch" => epoch, "sensor" => String(partes[2]), "valor" => valor))
    end
    sort!(ls; by = l -> l["epoch"])
end

"""
    lecturas_guion(ruta) -> Vector{Dict}

Lecturas en vivo de tarjetas y presencia (data/simulacion/guion_vivo.jsonl):
una por línea, con el formato de POST /lectura y su hora en "ts_utc". Se
les pone "epoch" (lo que usa el simulador para el tiempo simulado; el
receptor también lo acepta). Las líneas vacías o con # se ignoran. Si el
archivo no existe, no hay guion: devuelve una lista vacía.
"""
function lecturas_guion(ruta::AbstractString)
    ls = Dict{String,Any}[]
    isfile(ruta) || return ls
    for linea in eachline(ruta)
        l = strip(linea)
        (isempty(l) || startswith(l, "#")) && continue
        d = JSON3.read(l, Dict{String,Any})
        ts = DateTime(replace(String(d["ts_utc"]), r"Z$" => ""), dateformat"yyyy-mm-ddTHH:MM:SS")
        delete!(d, "ts_utc")                       # manda "epoch", como en temperatura.csv
        d["epoch"] = round(Int, datetime2unix(ts))
        push!(ls, d)
    end
    sort!(ls; by = l -> l["epoch"])
end

"""
    mezclar_lecturas(listas...) -> Vector{Dict}

Une varias listas de lecturas y las ordena por hora. El orden es estable:
a la misma hora, se respeta el orden en que venían.
"""
mezclar_lecturas(listas...) = sort!(reduce(vcat, listas; init = Dict{String,Any}[]); by = l -> l["epoch"])

"""
    emisor_http(url_lectura) -> función

La forma normal de transmitir: POST al receptor, como la estación real.
202 -> :ok · 400 -> :rechazada · otro o sin conexión -> :error (se reintenta).
"""
function emisor_http(url::AbstractString)
    function (l::Dict)
        try
            r = HTTP.post(url, ["Content-Type" => "application/json"], JSON3.write(l);
                          status_exception = false, retry = false, connect_timeout = 5)
            r.status == 202 ? :ok : r.status == 400 ? :rechazada : :error
        catch
            :error
        end
    end
end

# --------------------------------------------------------------------
# Control
# --------------------------------------------------------------------
function iniciar_sim!(s::Sim; velocidad = s.velocidad, continuo = s.continuo)
    s.estado in (:corriendo, :pausado) && return s          # ya está corriendo
    velocidad > 0 || throw(ArgumentError("la velocidad debe ser > 0"))
    s.velocidad = velocidad
    s.continuo = continuo
    s.estado = :corriendo
    s.tarea = @async correr(s)
    s
end

pausar_sim!(s::Sim)   = (s.estado == :corriendo && (s.estado = :pausado); s)
reanudar_sim!(s::Sim) = (s.estado == :pausado && (s.estado = :corriendo); s)

function detener_sim!(s::Sim)
    s.estado in (:corriendo, :pausado) && (s.estado = :detenido)
    s.tarea === nothing || wait(s.tarea)
    s
end

estado_sim(s::Sim) = Dict{String,Any}(
    "estado" => string(s.estado), "velocidad" => s.velocidad, "continuo" => s.continuo,
    "enviadas" => s.enviadas, "rechazadas" => s.rechazadas, "reintentos" => s.reintentos,
    "hora_simulada" => s.hora_simulada, "historicas" => length(s.historico))

activo(s::Sim) = s.estado in (:corriendo, :pausado)

# --------------------------------------------------------------------
# El bucle
# --------------------------------------------------------------------
function correr(s::Sim)
    try
        anterior = nothing
        # 1. Histórico, respetando el tiempo entre lecturas.
        for l in s.historico
            activo(s) || return
            anterior === nothing || dormir_simulado(s, l["epoch"] - anterior)
            activo(s) || return
            transmitir(s, l)
            anterior = l["epoch"]
        end
        # 2. Modo continuo: lecturas nuevas con un poco de ruido.
        if s.continuo && !isempty(s.historico)
            rng = Xoshiro(s.semilla)
            # Solo los sensores de temperatura generan lecturas nuevas con ruido;
            # las de tarjetas y presencia del guion no se repiten.
            ultimo = Dict(l["sensor"] => l["valor"] for l in s.historico if haskey(l, "sensor"))
            t = s.historico[end]["epoch"]
            for _ in 1:s.max_generadas
                activo(s) || return
                dormir_simulado(s, s.intervalo)
                t += s.intervalo
                for sensor in sort(collect(keys(ultimo)))
                    activo(s) || return
                    ultimo[sensor] = round(ultimo[sensor] + 0.1 * randn(rng); digits = 1)
                    transmitir(s, Dict{String,Any}("epoch" => t, "sensor" => sensor,
                                                   "valor" => ultimo[sensor]))
                end
            end
        end
        s.estado == :corriendo && (s.estado = :terminado)
    catch e
        @error "El simulador se detuvo por un error" exception = (e, catch_backtrace())
        s.estado = :detenido
    end
end

#  Duerme `seg` segundos SIMULADOS (= seg / velocidad reales), en pasos
#  cortos para responder rápido a pausar o detener. El tiempo en pausa
#  no cuenta.
function dormir_simulado(s::Sim, seg::Real)
    restante = seg / s.velocidad
    paso = 0.05
    while restante > 0 && activo(s)
        if s.estado == :pausado
            sleep(paso)
            continue
        end
        d = min(paso, restante)
        sleep(d)
        restante -= d
    end
end

#  Envía una lectura. Si el receptor no la acepta por un problema
#  pasajero, reintenta cada segundo: el simulador nunca "salta" una
#  lectura. Una lectura inválida (400) se cuenta y se sigue.
function transmitir(s::Sim, l::Dict)
    while activo(s)
        s.estado == :pausado && (sleep(0.05); continue)
        r = s.emitir(l)
        if r == :ok
            s.enviadas += 1
            s.hora_simulada = Dates.format(unix2datetime(l["epoch"]), dateformat"yyyy-mm-ddTHH:MM:SS") * "Z"
            return
        elseif r == :rechazada
            s.rechazadas += 1
            return
        else
            s.reintentos += 1
            sleep(1.0)
        end
    end
end

end # module
