#  ====================================================================
#  Halley-7 · generar_informe.jl — genera informe/informe.html (C6)
#  Responsable: Integrante 1
#
#  Uso desde la raíz del repositorio:
#      julia --project=julia julia/src/generar_informe.jl
#      julia --project=julia julia/src/generar_informe.jl --java http://127.0.0.1:8080
#      julia --project=julia julia/src/generar_informe.jl --offline
#
#  Si Java no responde, usa salida/timeline.json y salida/problemas.json.
#  Si /problemas o /consultas todavía no existen, el informe se genera
#  igual y esas secciones quedan vacías o con el respaldo local.
#  ====================================================================

include(joinpath(@__DIR__, "Informe.jl"))
using .Informe

const RAIZ = normpath(joinpath(@__DIR__, "..", ".."))

function ayuda()
    println("""
Uso: julia --project=julia julia/src/generar_informe.jl [opciones]

  --java URL      URL base de Java (por defecto HALLEY_JAVA_URL o http://127.0.0.1:8080)
  --salida RUTA   archivo HTML de salida (por defecto informe/informe.html)
  --offline       no consulta Java; usa salida/timeline.json y salida/problemas.json
  --ayuda, -h     muestra esta ayuda
""")
end

function main()
    base = get(ENV, "HALLEY_JAVA_URL", "http://127.0.0.1:8080")
    salida = joinpath(RAIZ, "informe", "informe.html")
    offline = joinpath(RAIZ, "salida")
    forzar_offline = false

    i = 1
    while i <= length(ARGS)
        arg = ARGS[i]
        if arg == "--java" && i < length(ARGS)
            i += 1
            base = ARGS[i]
        elseif arg == "--salida" && i < length(ARGS)
            i += 1
            salida = ARGS[i]
        elseif arg == "--offline"
            forzar_offline = true
        elseif arg in ("--ayuda", "-h")
            ayuda()
            return
        else
            error("opción desconocida: $arg (usa --ayuda)")
        end
        i += 1
    end

    datos = if forzar_offline
        cargar_desde_archivos(offline)
    else
        try
            cargar_desde_java(base)
        catch e
            @warn "Java no respondió; se usa la salida local" exception = e
            cargar_desde_archivos(offline)
        end
    end

    # Respaldo útil mientras Java todavía no expone /problemas.
    if !forzar_offline && isempty(datos.problemas) && isfile(joinpath(offline, "problemas.json"))
        respaldo = try
            cargar_desde_archivos(offline)
        catch
            nothing
        end
        if respaldo !== nothing
            datos = DatosInforme(
                snapshot_version = datos.snapshot_version,
                vista = datos.vista,
                eventos = datos.eventos,
                problemas = respaldo.problemas,
                consultas = datos.consultas,
                integridad = datos.integridad,
                sin_datos = datos.sin_datos
            )
        end
    end

    generar_informe(datos; salida = salida)
    println("Informe generado: $salida")
    println("Eventos: $(length(datos.eventos)) · Problemas: $(length(datos.problemas)) · Consultas: $(length(datos.consultas))")
end

if abspath(PROGRAM_FILE) == @__FILE__
    main()
end
