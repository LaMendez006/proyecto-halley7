#  ====================================================================
#  Halley-7 · Informe.jl — informe del caso (C6)
#  Responsable: Integrante 1
#
#  Lee la evidencia desde Java y genera un HTML con:
#    1. resumen;
#    2. línea de tiempo, con los intervalos sin datos;
#    3. problemas de las fuentes;
#    4. preguntas y respuestas con su evidencia;
#    5. verificación de integridad y snapshot usado.
#
#  El despacho múltiple está en describir(::Evidencia): cada tipo de
#  evidencia tiene su propio método y agregar uno nuevo no toca los demás.
#  ====================================================================
module Informe

using Dates
using HTTP
using JSON3

export Evidencia, EvTarjeta, EvPresencia, EvTemperatura, EvEnergia
export EvRadio, EvBitacora, EvAnomalia, EvOtra
export describir, citar, fuente, instante
export DatosInforme, cargar_desde_java, cargar_desde_archivos
export generar_html, generar_informe, intervalos_sin_datos, a_evidencia

abstract type Evidencia end

struct EvTarjeta <: Evidencia
    id::String
    ts::Union{DateTime,Nothing}
    persona::Union{String,Nothing}
    modulo::Union{String,Nothing}
    puerta::Union{String,Nothing}
    tarjeta::Union{String,Nothing}
    resultado::String
    estado::String
end

struct EvPresencia <: Evidencia
    id::String
    ts::Union{DateTime,Nothing}
    modulo::Union{String,Nothing}
    personas::Union{Int,Nothing}
    sin_energia::Bool
    estado::String
end

struct EvTemperatura <: Evidencia
    id::String
    ts::Union{DateTime,Nothing}
    sensor::String
    celsius::Union{Float64,Nothing}
    modulo::Union{String,Nothing}
    estado::String
end

struct EvEnergia <: Evidencia
    id::String
    ts::Union{DateTime,Nothing}
    tipo::String                 # consumo | corte | restablecido
    modulos::Vector{String}
    consumo::Dict{String,Float64}
    nota::Union{String,Nothing}
    estado::String
end

struct EvRadio <: Evidencia
    id::String
    ts::Union{DateTime,Nothing}
    hablante::String
    mensaje::String
    estado::String
end

struct EvBitacora <: Evidencia
    id::String
    ts::Union{DateTime,Nothing}
    texto::String
    estado::String
end

struct EvAnomalia <: Evidencia
    id::String
    ts::Union{DateTime,Nothing}
    sensor::String
    modulo::Union{String,Nothing}
    valor_nuevo::Union{Float64,Nothing}
    valor_anterior::Union{Float64,Nothing}
    regla::String
    estado::String
end

struct EvOtra <: Evidencia
    id::String
    ts::Union{DateTime,Nothing}
    tipo::String
    estado::String
end

Base.@kwdef struct DatosInforme
    snapshot_version::Union{Int,Nothing} = nothing
    vista::String = "corregida"
    eventos::Vector{Evidencia} = Evidencia[]
    problemas::Vector{Any} = Any[]
    consultas::Vector{Any} = Any[]
    integridad::Dict{String,Any} = Dict{String,Any}()
    sin_datos::Vector{Any} = Any[]
end

# --------------------------------------------------------------------
# Utilidades de lectura
# --------------------------------------------------------------------
texto(v) = v === nothing ? nothing : String(v)
texto(d::AbstractDict, k) = texto(get(d, k, nothing))

entero(d::AbstractDict, k) =
    (v = get(d, k, nothing); v isa Real ? Int(v) : nothing)

flotante(d::AbstractDict, k) =
    (v = get(d, k, nothing); v isa Real ? Float64(v) : nothing)

function diccionario(v)
    v isa AbstractDict || return Dict{String,Any}()
    Dict{String,Any}(String(k) => valor for (k, valor) in v)
end

function lista(v)
    v === nothing && return Any[]
    try
        return collect(v)
    catch
        return Any[]
    end
end

function campo_lista(valor, clave)
    valor === nothing && return Any[]
    if valor isa AbstractDict && haskey(valor, clave)
        return lista(valor[clave])
    elseif valor isa AbstractVector
        return collect(valor)
    end
    Any[]
end

function hora_utc(v)
    v isa AbstractString || return nothing
    s = replace(String(v), r"Z$" => "")
    try
        return DateTime(s)
    catch
        try
            return DateTime(first(s, min(19, length(s))))
        catch
            return nothing
        end
    end
end

iso(t) = t === nothing ? "sin hora" :
    Dates.format(t, dateformat"yyyy-mm-ddTHH:MM:SS") * "Z"

algo(v, defecto = "?") = v === nothing ? defecto : string(v)

function num(v)
    v === nothing && return "?"
    v isa Integer && return string(v)
    v isa Real && return string(round(Float64(v); digits = 2))
    string(v)
end

# --------------------------------------------------------------------
# JSON de Java -> tipos de evidencia
# --------------------------------------------------------------------
function a_evidencia(d::AbstractDict)
    tipo = something(texto(d, "tipo"), "")
    id = something(texto(d, "id"), "")
    ts = hora_utc(get(d, "ts_utc", nothing))
    estado = something(texto(d, "estado"), "")
    datos = diccionario(get(d, "datos", nothing))
    persona = texto(d, "persona_id")
    persona === nothing && (persona = texto(d, "persona_texto"))
    modulo = texto(d, "modulo")

    if tipo == "acceso_tarjeta"
        EvTarjeta(id, ts, persona, modulo, texto(d, "puerta"),
                  texto(d, "tarjeta"), something(texto(datos, "resultado"), ""), estado)
    elseif tipo == "conteo_personas"
        EvPresencia(id, ts, modulo, entero(datos, "personas"), false, estado)
    elseif tipo == "presencia_sin_energia"
        EvPresencia(id, ts, modulo, 0, true, estado)
    elseif tipo == "lectura_temperatura"
        EvTemperatura(id, ts, something(texto(datos, "sensor"), ""),
                      flotante(datos, "celsius"), modulo, estado)
    elseif tipo == "consumo_electrico"
        consumo = Dict{String,Float64}()
        for (clave, valor) in datos
            valor isa Real && (consumo[String(clave)] = Float64(valor))
        end
        EvEnergia(id, ts, "consumo", sort(collect(keys(consumo))),
                  consumo, nothing, estado)
    elseif tipo == "corte_energia"
        modulos = String[String(m) for m in lista(get(datos, "afecta", nothing))]
        EvEnergia(id, ts, "corte", modulos, Dict{String,Float64}(),
                  texto(datos, "nota"), estado)
    elseif tipo == "energia_restablecida"
        EvEnergia(id, ts, "restablecido", String[], Dict{String,Float64}(),
                  nothing, estado)
    elseif tipo == "mensaje_radio"
        hablante = texto(d, "persona_texto")
        hablante === nothing && (hablante = texto(d, "persona_id"))
        EvRadio(id, ts, something(hablante, ""),
                something(texto(datos, "texto"), ""), estado)
    elseif tipo == "nota_bitacora"
        EvBitacora(id, ts, something(texto(datos, "texto"), ""), estado)
    elseif tipo == "anomalia_temperatura"
        reglas = lista(get(datos, "reglas", nothing))
        principal = nothing
        for regla in reglas
            if String(get(regla, "regla", "")) == "caida"
                principal = regla
                break
            end
        end
        principal === nothing && !isempty(reglas) && (principal = reglas[1])
        regla = principal === nothing ? "" : String(get(principal, "regla", ""))
        anterior = principal === nothing ? flotante(datos, "valor_anterior") :
                   flotante(principal, "valor_anterior")
        EvAnomalia(id, ts, something(texto(datos, "sensor"), ""), modulo,
                   flotante(datos, "valor_nuevo"), anterior, regla, estado)
    else
        EvOtra(id, ts, tipo, estado)
    end
end

# --------------------------------------------------------------------
# Descripción y cita: despacho múltiple por tipo
# --------------------------------------------------------------------
fuente(::EvTarjeta) = "tarjeta"
fuente(::EvPresencia) = "presencia"
fuente(::EvTemperatura) = "temperatura"
fuente(::EvEnergia) = "energía"
fuente(::EvRadio) = "radio"
fuente(::EvBitacora) = "bitácora"
fuente(::EvAnomalia) = "anomalía"
fuente(::EvOtra) = "otra"

instante(e::Evidencia) = getfield(e, :ts)

function citar(e::Evidencia)
    "$(e.id) · $(fuente(e)) · $(iso(instante(e)))"
end

function describir(e::EvTarjeta)
    quien = e.persona === nothing ? "persona no identificada" : e.persona
    "Acceso con tarjeta $(algo(e.tarjeta)) de $quien por $(algo(e.puerta)): " *
    "$(algo(e.modulo)) ($(e.resultado))."
end

function describir(e::EvPresencia)
    if e.sin_energia
        return "Presencia sin energía: los sensores dejaron de reportar."
    end
    "Presencia en $(algo(e.modulo)): $(algo(e.personas)) persona(s)."
end

function describir(e::EvTemperatura)
    "Temperatura $(e.sensor) en $(algo(e.modulo)): $(num(e.celsius)) °C."
end

function describir(e::EvEnergia)
    if e.tipo == "consumo"
        pares = join(["$k=$(num(v)) kW" for (k, v) in sort(collect(e.consumo))], ", ")
        return isempty(pares) ? "Consumo eléctrico sin módulos." :
               "Consumo eléctrico: $pares."
    elseif e.tipo == "corte"
        nota = e.nota === nothing ? "" : " ($(e.nota))"
        return "Corte de energía en $(join(e.modulos, ", "))$nota."
    end
    "Energía restablecida."
end

function describir(e::EvRadio)
    "Radio · $(e.hablante): $(e.mensaje)"
end

function describir(e::EvBitacora)
    "Bitácora: $(e.texto)"
end

function describir(e::EvAnomalia)
    regla = isempty(e.regla) ? "" : " (regla $(e.regla))"
    "Anomalía en $(algo(e.modulo)): $(num(e.valor_nuevo)) °C$regla."
end

function describir(e::EvOtra)
    "Evento $(e.tipo)."
end

# --------------------------------------------------------------------
# Carga de datos
# --------------------------------------------------------------------
function pedir_json(url)
    try
        respuesta = HTTP.get(url)
        respuesta.status == 200 || return nothing
        JSON3.read(String(respuesta.body))
    catch
        nothing
    end
end

function cargar_desde_java(base::AbstractString)
    base = rstrip(base, '/')
    evidencia = pedir_json(base * "/evidencia?vista=corregida")
    evidencia === nothing && error("Java no respondió en $base/evidencia")

    eventos = Evidencia[a_evidencia(d) for d in campo_lista(evidencia, "evidencia")]
    problemas = campo_lista(pedir_json(base * "/problemas"), "problemas")
    consultas = campo_lista(pedir_json(base * "/consultas"), "consultas")
    integridad = diccionario(pedir_json(base * "/integridad"))

    version = get(evidencia, "snapshot_version", nothing)
    DatosInforme(
        snapshot_version = version isa Real ? Int(version) : nothing,
        vista = something(texto(evidencia, "vista"), "corregida"),
        eventos = eventos,
        problemas = problemas,
        consultas = consultas,
        integridad = integridad,
        sin_datos = intervalos_sin_datos(eventos)
    )
end

function cargar_desde_archivos(directorio::AbstractString)
    timeline = JSON3.read(read(joinpath(directorio, "timeline.json"), String))
    problemas = JSON3.read(read(joinpath(directorio, "problemas.json"), String))
    ruta_consultas = joinpath(directorio, "consultas.json")
    consultas = isfile(ruta_consultas) ?
        campo_lista(JSON3.read(read(ruta_consultas, String)), "consultas") : Any[]

    DatosInforme(
        eventos = Evidencia[a_evidencia(d) for d in campo_lista(timeline, "eventos")],
        problemas = campo_lista(problemas, "problemas"),
        consultas = consultas,
        sin_datos = campo_lista(timeline, "sin_datos")
    )
end

function intervalos_sin_datos(eventos)
    cortes = sort(
        [e for e in eventos if e isa EvEnergia && e.tipo == "corte" && e.ts !== nothing];
        by = e -> e.ts)
    isempty(cortes) && return Any[]

    desde = cortes[1].ts
    restablecimientos = sort(
        [e for e in eventos
         if e isa EvEnergia && e.tipo == "restablecido" && e.ts !== nothing && e.ts > desde];
        by = e -> e.ts)
    isempty(restablecimientos) && return Any[]

    [Dict(
        "desde" => iso(desde),
        "hasta" => iso(restablecimientos[1].ts),
        "motivo" => "Corte de energía: sin tarjetas ni presencia. Energía reporta restablecimiento a las 02:15; radio a las 02:23."
    )]
end

# --------------------------------------------------------------------
# HTML
# --------------------------------------------------------------------
esc(v) = replace(string(v),
    "&" => "&amp;", "<" => "&lt;", ">" => "&gt;", "\"" => "&quot;")

function mostrar(v)
    v === nothing && return ""
    v isa AbstractString && return String(v)
    v isa Real && return num(v)
    JSON3.write(v)
end

function clave_tiempo(e::Evidencia)
    t = instante(e)
    t === nothing ? DateTime(9999, 12, 31) : t
end

function generar_html(datos::DatosInforme)
    eventos = sort(datos.eventos; by = e -> (clave_tiempo(e), e.id))
    problemas = sort(datos.problemas; by = p -> String(get(p, "id", "")))
    consultas = sort(datos.consultas; by = c -> String(get(c, "id", "")))
    sin_datos = sort(datos.sin_datos; by = i -> String(get(i, "desde", "")))

    conteo = Dict{String,Int}()
    for e in eventos
        conteo[fuente(e)] = get(conteo, fuente(e), 0) + 1
    end
    resumen = join(["$(k): $(v)" for (k, v) in sort(collect(conteo))], " · ")

    io = IOBuffer()
    print(io, """<!doctype html>
<html lang="es">
<head>
<meta charset="utf-8">
<title>Informe Halley-7</title>
<style>
body { font-family: system-ui, sans-serif; margin: 2rem; color: #222; }
h1, h2 { border-bottom: 2px solid #ddd; padding-bottom: .3rem; }
table { border-collapse: collapse; width: 100%; margin-bottom: 1.5rem; }
th, td { border: 1px solid #ccc; padding: .35rem .5rem; text-align: left; vertical-align: top; }
th { background: #f3f3f3; }
.sin-datos { background: #fff3cd; }
.mono { font-family: ui-monospace, monospace; font-size: .9em; }
</style>
</head>
<body>
<h1>Halley-7 · Informe del caso</h1>
""")

    print(io, "<h2>1. Resumen</h2>")
    print(io, "<p><strong>Snapshot:</strong> ", esc(something(datos.snapshot_version, "no disponible")),
              " · <strong>Vista:</strong> ", esc(datos.vista), "</p>")
    print(io, "<p><strong>Eventos:</strong> ", length(eventos), " (", esc(resumen), ")</p>")
    print(io, "<p><strong>Problemas:</strong> ", length(problemas),
              " · <strong>Consultas:</strong> ", length(consultas), "</p>")

    print(io, "<h2>2. Línea de tiempo</h2>")
    if isempty(sin_datos)
        print(io, "<p>No se registraron intervalos sin datos.</p>")
    else
        print(io, "<table><thead><tr><th>Desde</th><th>Hasta</th><th>Motivo</th></tr></thead><tbody>")
        for i in sin_datos
            print(io, "<tr class=\"sin-datos\"><td>", esc(mostrar(get(i, "desde", ""))),
                      "</td><td>", esc(mostrar(get(i, "hasta", ""))),
                      "</td><td>", esc(mostrar(get(i, "motivo", ""))), "</td></tr>")
        end
        print(io, "</tbody></table>")
    end

    print(io, "<table><thead><tr><th>Hora UTC</th><th>Evidencia</th><th>Descripción</th><th>Estado</th></tr></thead><tbody>")
    for e in eventos
        print(io, "<tr><td>", esc(iso(instante(e))), "</td><td class=\"mono\">",
                  esc(citar(e)), "</td><td>", esc(describir(e)), "</td><td>",
                  esc(getfield(e, :estado)), "</td></tr>")
    end
    print(io, "</tbody></table>")

    print(io, "<h2>3. Problemas de las fuentes</h2>")
    if isempty(problemas)
        print(io, "<p>No hay problemas registrados.</p>")
    else
        print(io, "<table><thead><tr><th>Id</th><th>Fuente</th><th>Tipo</th><th>Descripción</th><th>Severidad</th><th>Evidencia</th></tr></thead><tbody>")
        for p in problemas
            ids = join(String.(get(p, "evidencia", [])), ", ")
            print(io, "<tr><td class=\"mono\">", esc(mostrar(get(p, "id", ""))),
                      "</td><td>", esc(mostrar(get(p, "fuente", ""))),
                      "</td><td>", esc(mostrar(get(p, "tipo", ""))),
                      "</td><td>", esc(mostrar(get(p, "descripcion", ""))),
                      "</td><td>", esc(mostrar(get(p, "severidad", ""))),
                      "</td><td class=\"mono\">", esc(ids), "</td></tr>")
        end
        print(io, "</tbody></table>")
    end

    print(io, "<h2>4. Preguntas y respuestas</h2>")
    if isempty(consultas)
        print(io, "<p>No hay consultas registradas.</p>")
    else
        print(io, "<table><thead><tr><th>Consulta</th><th>Investigador</th><th>Pregunta</th><th>Resultado</th><th>Razón</th><th>Evidencia</th></tr></thead><tbody>")
        for c in consultas
            respuesta = get(c, "respuesta", nothing)
            resultado = respuesta === nothing ? "" : mostrar(get(respuesta, "resultado", ""))
            razon = respuesta === nothing ? "" : mostrar(get(respuesta, "razon", ""))
            ids = respuesta === nothing ? "" : join(String.(get(respuesta, "evidencia", [])), ", ")
            print(io, "<tr><td class=\"mono\">", esc(mostrar(get(c, "id", ""))),
                      "</td><td>", esc(mostrar(get(c, "investigador", ""))),
                      "</td><td>", esc(mostrar(get(c, "pregunta", ""))),
                      "</td><td>", esc(resultado), "</td><td>", esc(razon),
                      "</td><td class=\"mono\">", esc(ids), "</td></tr>")
        end
        print(io, "</tbody></table>")
    end

    print(io, "<h2>5. Integridad</h2>")
    if isempty(datos.integridad)
        print(io, "<p>No se pudo consultar la integridad.</p>")
    else
        print(io, "<p><strong>Cadena:</strong> ",
                  get(datos.integridad, "ok", false) ? "íntegra" : "alterada",
                  " · <strong>Eslabones:</strong> ",
                  esc(mostrar(get(datos.integridad, "eslabones_revisados", ""))),
                  " · <strong>Último hash:</strong> <span class=\"mono\">",
                  esc(mostrar(get(datos.integridad, "ultimo_hash_valido", ""))),
                  "</span></p>")
        if haskey(datos.integridad, "roto")
            print(io, "<p class=\"sin-datos\"><strong>Primer registro roto:</strong> ",
                      esc(mostrar(datos.integridad["roto"])), "</p>")
        end
    end

    print(io, "</body></html>")
    String(take!(io))
end

function generar_informe(datos::DatosInforme; salida::AbstractString)
    mkpath(dirname(salida))
    write(salida, generar_html(datos))
    datos
end

end # module
