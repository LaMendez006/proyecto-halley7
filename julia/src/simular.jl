#  ====================================================================
#  Halley-7 · simular.jl — el simulador desde la terminal
#  Responsable: Integrante 3 (Julia, capacidad C3)
#
#  Transmite las lecturas al receptor que ya está corriendo (main.jl).
#  Desde la raíz del repositorio:
#      julia --project=julia julia/src/simular.jl --velocidad=60
#      julia --project=julia julia/src/simular.jl --velocidad=600 --continuo
#
#  Opciones:
#      --velocidad=N   60 = un minuto de la estación por segundo real
#      --continuo      al terminar el histórico sigue generando lecturas
#      --url=URL       receptor (por defecto http://127.0.0.1:$HALLEY_JULIA_PORT)
#
#  Teclas mientras corre (escribir y Enter):  p = pausar · r = reanudar · q = salir
#
#  (También se puede controlar el simulador que trae main.jl, sin esta
#   terminal, con POST /simulador/iniciar, /pausar, /reanudar, /detener.)
#  ====================================================================

include(joinpath(@__DIR__, "Simulador.jl"))
using .Simulador

const RAIZ = normpath(joinpath(@__DIR__, "..", ".."))

function opcion(nombre, defecto)
    for a in ARGS
        startswith(a, "--$nombre=") && return split(a, "="; limit = 2)[2]
    end
    defecto
end

function main()
    velocidad = parse(Float64, opcion("velocidad", get(ENV, "HALLEY_SIM_VELOCIDAD", "60")))
    url = opcion("url", "http://127.0.0.1:" * get(ENV, "HALLEY_JULIA_PORT", "8083"))
    sim = Sim(emitir = emisor_http(url * "/lectura"),
              historico = lecturas_historicas(joinpath(RAIZ, "data", "entrada", "temperatura.csv")),
              velocidad = velocidad, continuo = "--continuo" in ARGS)

    println("Simulador -> $url/lectura · velocidad x$velocidad · ",
            sim.continuo ? "continuo" : "solo histórico", "  (p = pausar, r = reanudar, q = salir)")
    iniciar_sim!(sim)

    # Teclado en otra tarea: no frena la transmisión.
    @async while sim.estado in (:corriendo, :pausado)
        tecla = strip(readline())
        tecla == "p" && (pausar_sim!(sim);   println("  [pausado]"))
        tecla == "r" && (reanudar_sim!(sim); println("  [reanudado]"))
        tecla == "q" && (detener_sim!(sim);  println("  [detenido]"))
    end

    ultimo = -1
    while sim.estado in (:corriendo, :pausado)
        if sim.enviadas != ultimo
            ultimo = sim.enviadas
            println("  enviadas: $(sim.enviadas)  hora simulada: $(sim.hora_simulada)",
                    sim.reintentos > 0 ? "  reintentos: $(sim.reintentos)" : "")
        end
        sleep(0.2)
    end
    e = estado_sim(sim)
    println("Fin: $(e["estado"]) · enviadas $(e["enviadas"]) · rechazadas $(e["rechazadas"])")
end

if abspath(PROGRAM_FILE) == @__FILE__
    main()
end
