#  ====================================================================
#  Halley-7 · Receptor.jl — servicio HTTP de lecturas en vivo
#  Responsable: Integrante 3 (Julia, capacidad C3)
#
#  Endpoints (puerto HALLEY_JULIA_PORT, por defecto 8083):
#    GET  /ping     {"servicio":"julia","ok":true}
#    POST /lectura  recibe UNA lectura; responde 202 solo DESPUÉS de
#                   guardarla en la cola durable. 400 si está mal.
#    GET  /estado   cola (recibidas, pendientes, confirmadas, rechazadas),
#                   reenvío (Java disponible, enviados, último error)
#                   y anomalías detectadas.
#    GET  /simulador                estado del simulador
#    POST /simulador/iniciar        {"velocidad":60, "continuo":true} (opcional)
#    POST /simulador/pausar | /simulador/reanudar | /simulador/detener
#
#  Por cada lectura de temperatura se pasa por el detector de
#  anomalías; si hay anomalía, el evento derivado entra a la MISMA
#  cola durable, así tampoco se pierde.
#  ====================================================================
module Receptor

using HTTP
using JSON3
using ..Lecturas, ..Cola, ..Anomalias, ..Reenvio, ..Simulador

export Servicio, iniciar_receptor, detener_receptor, recibir!

mutable struct Servicio
    cola::ColaDurable
    detector::DetectorAnomalias
    reenvio::Reenviador
    candado::ReentrantLock            # el detector tiene estado: una lectura a la vez
    anomalias::Vector{String}         # ids de las anomalías detectadas
    servidor::Any
    simulador::Union{Sim,Nothing}
    tarjetas::Union{Set{String},Nothing}   # tarjetas válidas (personal.csv); nothing = no validar
end

Servicio(cola, detector, reenvio; simulador = nothing, tarjetas = nothing) =
    Servicio(cola, detector, reenvio, ReentrantLock(), String[], nothing, simulador, tarjetas)

"""
    recibir!(servicio, cuerpo) -> (status, Dict)

La lógica de POST /lectura, separada del HTTP para poder probarla.
"""
function recibir!(s::Servicio, cuerpo::AbstractString)
    l = try
        leer_lectura(cuerpo)
    catch e
        e isa ErrorLectura || rethrow()
        return (400, Dict("error" => e.mensaje))
    end
    registros = a_registros(l, s.tarjetas)   # evento (+ problema si la tarjeta es desconocida)
    ev = first(registros)
    anomalia = lock(s.candado) do
        a = observar!(s.detector, l)
        nueva = encolar!(s.cola, ev)          # en disco ANTES de responder
        foreach(r -> encolar!(s.cola, r), registros[2:end])
        if a !== nothing && encolar!(s.cola, a)
            push!(s.anomalias, a["id"])
        end
        (nueva, a)
    end
    despertar!(s.reenvio)
    (nueva, a) = anomalia
    (202, Dict("id" => ev["id"], "nueva" => nueva, "estado" => ev["estado"],
               "anomalia" => a === nothing ? nothing : a["id"]))
end

function estado(s::Servicio)
    Dict("servicio" => "julia",
         "cola"     => estado_cola(s.cola),
         "reenvio"  => estado_reenvio(s.reenvio),
         "anomalias_detectadas" => length(s.anomalias),
         "anomalias" => s.anomalias,
         "simulador" => s.simulador === nothing ? nothing : estado_sim(s.simulador))
end

#  /simulador/...
function control_simulador(s::Servicio, metodo, accion, cuerpo)
    sim = s.simulador
    sim === nothing && return (404, Dict("error" => "el simulador no está configurado"))
    if metodo == "GET" && accion == ""
        return (200, estado_sim(sim))
    elseif metodo == "POST" && accion == "iniciar"
        op = try
            isempty(strip(cuerpo)) ? Dict{String,Any}() : JSON3.read(cuerpo, Dict{String,Any})
        catch
            return (400, Dict("error" => "el cuerpo debe ser JSON, p. ej. {\"velocidad\":60}"))
        end
        v = get(op, "velocidad", sim.velocidad)
        (v isa Real && v > 0) || return (400, Dict("error" => "'velocidad' debe ser un número > 0"))
        iniciar_sim!(sim; velocidad = Float64(v), continuo = get(op, "continuo", sim.continuo) == true)
    elseif metodo == "POST" && accion == "pausar"
        pausar_sim!(sim)
    elseif metodo == "POST" && accion == "reanudar"
        reanudar_sim!(sim)
    elseif metodo == "POST" && accion == "detener"
        @async detener_sim!(sim)          # no bloquea la respuesta
        sim.estado in (:corriendo, :pausado) && (sim.estado = :detenido)
    else
        return (404, Dict("error" => "acción del simulador desconocida: $accion"))
    end
    (200, estado_sim(sim))
end

# --------------------------------------------------------------------
# HTTP
# --------------------------------------------------------------------
json(status, d) = HTTP.Response(status, ["Content-Type" => "application/json"], JSON3.write(d))

function atender(s::Servicio, req::HTTP.Request)
    ruta = first(split(req.target, '?'))
    try
        if req.method == "GET" && ruta == "/ping"
            return json(200, Dict("servicio" => "julia", "ok" => true))
        elseif req.method == "GET" && ruta == "/estado"
            return json(200, estado(s))
        elseif req.method == "POST" && ruta == "/lectura"
            status, d = recibir!(s, String(req.body))
            return json(status, d)
        elseif ruta == "/simulador" || startswith(ruta, "/simulador/")
            accion = replace(ruta, r"^/simulador/?" => "")
            status, d = control_simulador(s, req.method, accion, String(req.body))
            return json(status, d)
        else
            return json(404, Dict("error" => "ruta no encontrada: $(req.method) $ruta"))
        end
    catch e
        # Si falla el disco, NO se responde 202: el simulador reintentará.
        return json(503, Dict("error" => "no se pudo guardar la lectura: " * sprint(showerror, e)))
    end
end

function iniciar_receptor(s::Servicio, host::AbstractString, puerto::Integer)
    s.servidor = HTTP.serve!(req -> atender(s, req), host, puerto)
    s
end

detener_receptor(s::Servicio) = (s.servidor === nothing || close(s.servidor); nothing)

end # module
