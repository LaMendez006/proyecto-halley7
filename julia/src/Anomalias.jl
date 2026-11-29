#  ====================================================================
#  Halley-7 · Anomalias.jl — detección de anomalías en la temperatura
#  Responsable: Integrante 3 (Julia, capacidad C3)
#
#  Cada sensor tiene su propia VENTANA DESLIZANTE con las últimas
#  lecturas. Con cada lectura nueva se revisan tres reglas:
#
#   1. salto      |valor - anterior| > umbral_salto (5 °C), si la
#                 lectura anterior es de hace menos de ventana_corta.
#   2. caida      el valor bajó más de umbral_caida (15 °C) respecto
#                 al máximo de las lecturas de los últimos ventana_corta
#                 minutos (10). Captura caídas repartidas en varias
#                 lecturas, como la del almacén entre 01:50 y 02:00.
#   3. desviacion |valor - promedio| > k · desviación estándar de la
#                 ventana (k = 4). La desviación tiene un piso de 0.5 °C
#                 para que el ruido normal (12.0 -> 12.1) no dispare.
#
#  Si alguna regla se cumple, se genera UN evento "anomalia_temperatura"
#  con origen "derivada": la calculó el sistema, no la midió la
#  estación. Así nunca se confunde con el dato crudo (C5), y cita los
#  ids de las lecturas en que se basa.
#
#  Los umbrales son configurables; los valores por defecto y su
#  justificación van en docs/BITACORA.md.
#  ====================================================================
module Anomalias

using Dates
using JSON3
using ..Lecturas

export ConfigAnomalias, DetectorAnomalias, observar!

Base.@kwdef struct ConfigAnomalias
    umbral_salto::Float64 = 5.0      # °C entre dos lecturas seguidas
    umbral_caida::Float64 = 15.0     # °C de caída acumulada
    ventana_corta::Int    = 600      # segundos (10 min)
    tam_ventana::Int      = 6        # lecturas para promedio y desviación
    k::Float64            = 4.0      # cuántas desviaciones es "anómalo"
    desv_minima::Float64  = 0.5      # °C, piso de la desviación estándar
end

#  Últimas lecturas de un sensor: (hora, valor, id).
const Punto = Tuple{DateTime,Float64,String}

mutable struct DetectorAnomalias
    config::ConfigAnomalias
    ventanas::Dict{String,Vector{Punto}}     # una por sensor
end

DetectorAnomalias(; kw...) = DetectorAnomalias(ConfigAnomalias(; kw...), Dict{String,Vector{Punto}}())

"""
    observar!(detector, lectura) -> evento de anomalía o `nothing`

Despacho múltiple: solo las lecturas de temperatura se analizan; para
cualquier otra lectura el método general devuelve `nothing`.
"""
observar!(::DetectorAnomalias, ::Lectura) = nothing

function observar!(d::DetectorAnomalias, l::LecturaTemperatura)
    v = get!(d.ventanas, l.sensor, Punto[])
    # Una lectura repetida o más vieja que la última no se analiza
    # (puede llegar por un reintento); no cambia la ventana.
    !isempty(v) && l.ts <= v[end][1] && return nothing

    id = id_lectura(l)
    reglas = reglas_cumplidas(d.config, v, l)
    push!(v, (l.ts, l.valor, id))
    length(v) > d.config.tam_ventana && popfirst!(v)

    isempty(reglas) && return nothing
    evento_anomalia(l, id, reglas)
end

# --------------------------------------------------------------------
# Las tres reglas (funciones puras sobre la ventana ANTERIOR a la lectura)
# --------------------------------------------------------------------
function reglas_cumplidas(c::ConfigAnomalias, v::Vector{Punto}, l::LecturaTemperatura)
    reglas = Dict{String,Any}[]
    isempty(v) && return reglas

    # 1. salto respecto a la lectura anterior
    (t_ant, x_ant, id_ant) = v[end]
    seg = Dates.value(l.ts - t_ant) ÷ 1000
    if seg <= c.ventana_corta && abs(l.valor - x_ant) > c.umbral_salto
        push!(reglas, Dict("regla" => "salto", "valor_anterior" => x_ant,
                           "ts_anterior" => iso(t_ant), "variacion" => redondo(l.valor - x_ant),
                           "basada_en" => [id_ant]))
    end

    # 2. caída acumulada desde el máximo de la ventana corta
    recientes = [p for p in v if Dates.value(l.ts - p[1]) ÷ 1000 <= c.ventana_corta]
    if !isempty(recientes)
        (t_max, x_max, id_max) = recientes[argmax([p[2] for p in recientes])]
        if x_max - l.valor > c.umbral_caida
            push!(reglas, Dict("regla" => "caida", "valor_anterior" => x_max,
                               "ts_anterior" => iso(t_max), "variacion" => redondo(l.valor - x_max),
                               "basada_en" => [id_max]))
        end
    end

    # 3. desviación respecto al promedio de la ventana
    if length(v) >= 3
        xs = [p[2] for p in v]
        m = promedio(xs)
        s = max(desviacion(xs, m), c.desv_minima)
        z = abs(l.valor - m) / s
        if z > c.k
            push!(reglas, Dict("regla" => "desviacion", "promedio" => redondo(m),
                               "desviacion" => redondo(s), "z" => redondo(z),
                               "basada_en" => [p[3] for p in v]))
        end
    end
    reglas
end

promedio(xs) = sum(xs) / length(xs)
desviacion(xs, m) = sqrt(sum((x - m)^2 for x in xs) / (length(xs) - 1))
redondo(x) = round(x; digits = 2)
iso(t::DateTime) = Dates.format(t, dateformat"yyyy-mm-ddTHH:MM:SS") * "Z"

# --------------------------------------------------------------------
# Evento para Java: origen "derivada", nunca mezclado con el dato crudo
# --------------------------------------------------------------------
function evento_anomalia(l::LecturaTemperatura, id_lec::String, reglas)
    basada = unique(vcat(id_lec, (r["basada_en"] for r in reglas)...))
    datos = Dict{String,Any}(
        "sensor"      => l.sensor,
        "valor_nuevo" => l.valor,
        "reglas"      => reglas,
        "basada_en"   => basada)
    # El resumen usa la caída acumulada si la hay (es la más informativa:
    # 11.8 °C a las 01:50 -> -6.3 °C a las 02:00); si no, la primera regla.
    i = findfirst(r -> r["regla"] == "caida", reglas)
    principal = reglas[something(i, 1)]
    haskey(principal, "valor_anterior") && (datos["valor_anterior"] = principal["valor_anterior"])
    haskey(principal, "ts_anterior")    && (datos["ts_anterior"]    = principal["ts_anterior"])
    Dict{String,Any}(
        "id"           => "deriv-anom-" * l.sensor * "-" * Dates.format(l.ts, dateformat"yyyymmddTHHMMSS"),
        "fuente"       => "vivo",
        "origen"       => "derivada",
        "tipo"         => "anomalia_temperatura",
        "modulo"       => Lecturas.MODULO_SENSOR[l.sensor],
        "ts_utc"       => iso(l.ts),
        "ts_precision" => "exacta",
        "estado"       => "valido",
        "datos"        => datos,
        "crudo"        => JSON3.write(datos))
end

end # module
