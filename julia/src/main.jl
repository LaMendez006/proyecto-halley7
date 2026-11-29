#  ====================================================================
#  Halley-7 · main.jl — arranca el componente en vivo de Julia
#  Responsable: Integrante 3 (Julia, capacidad C3)
#
#  Desde la raíz del repositorio:
#      julia --project=julia julia/src/main.jl
#
#  Variables (config/halley.env; todas tienen valor por defecto):
#      HALLEY_JULIA_PORT   8083
#      HALLEY_JULIA_HOST   127.0.0.1
#      HALLEY_JAVA_URL     http://localhost:8080   (o HALLEY_JAVA_PORT)
#      HALLEY_COLA_DIR     data/queue
#  ====================================================================

include(joinpath(@__DIR__, "Lecturas.jl"))
include(joinpath(@__DIR__, "Cola.jl"))
include(joinpath(@__DIR__, "Anomalias.jl"))
include(joinpath(@__DIR__, "Reenvio.jl"))
include(joinpath(@__DIR__, "Receptor.jl"))
using .Lecturas, .Cola, .Anomalias, .Reenvio, .Receptor

const RAIZ = normpath(joinpath(@__DIR__, "..", ".."))

function url_java()
    haskey(ENV, "HALLEY_JAVA_URL") && return ENV["HALLEY_JAVA_URL"]
    "http://localhost:" * get(ENV, "HALLEY_JAVA_PORT", "8080")
end

function main()
    puerto = parse(Int, get(ENV, "HALLEY_JULIA_PORT", "8083"))
    host   = get(ENV, "HALLEY_JULIA_HOST", "127.0.0.1")
    dir    = get(ENV, "HALLEY_COLA_DIR", joinpath(RAIZ, "data", "queue"))

    cola = abrir_cola(dir)
    e = estado_cola(cola)
    @info "Cola durable en $dir" pendientes = e["pendientes"] confirmadas = e["confirmadas"]

    reenvio = Reenviador(cola = cola, url = url_java() * "/evidencia")
    iniciar_reenvio!(reenvio)

    servicio = Servicio(cola, DetectorAnomalias(), reenvio)
    iniciar_receptor(servicio, host, puerto)
    @info "Receptor Julia escuchando en http://$host:$puerto (reenvía a $(reenvio.url))"

    try
        wait(servicio.servidor)
    catch e
        e isa InterruptException || rethrow()
    finally
        detener_receptor(servicio)
        detener_reenvio!(reenvio)
        cerrar!(cola)
        @info "Receptor Julia detenido"
    end
end

if abspath(PROGRAM_FILE) == @__FILE__
    main()
end
