#  ====================================================================
#  Halley-7 · Lecturas.jl
#  Responsable: Integrante 3 (Julia, capacidad C3)
#
#  Qué es una lectura en vivo y cómo se convierte en un EVENTO para
#  Java (POST /evidencia). Todo aquí son funciones puras: no tocan
#  disco ni red, así se prueban fácil.
#
#  Una lectura llega al receptor (POST /lectura) como JSON. Hay tres
#  clases, según "tipo" (si falta, se asume temperatura):
#
#    temperatura  {"sensor":"T-ALM", "ts_utc":"2041-06-14T03:00:05Z", "valor":-7.5}
#    presencia    {"tipo":"presencia", "modulo":"GEN", "ts_utc":"...", "personas":1}
#    tarjeta      {"tipo":"tarjeta", "tarjeta":"MR-03", "puerta":"P5",
#                  "desde":"RAD", "hacia":"GEN", "resultado":"OK", "ts_utc":"..."}
#
#  Despacho múltiple: cada clase es un TIPO de Julia, y las funciones
#  `clave`, `tipo_evento` y `campos_evento` tienen un método por tipo.
#  Agregar una clase nueva de lectura = un struct y tres métodos, sin
#  tocar ningún if/else del resto del código.
#  ====================================================================
module Lecturas

using Dates
using JSON3

export Lectura, LecturaTemperatura, LecturaPresencia, LecturaTarjeta,
       leer_lectura, id_lectura, a_evento, a_registros, a_dict, ErrorLectura,
       es_problema, tarjetas_de_personal

abstract type Lectura end

struct LecturaTemperatura <: Lectura
    sensor::String          # "T-ALM" o "T-EXT"
    ts::DateTime            # UTC
    valor::Float64          # grados Celsius
end

struct LecturaPresencia <: Lectura
    modulo::String
    ts::DateTime
    personas::Int
end

struct LecturaTarjeta <: Lectura
    tarjeta::String
    puerta::String
    desde::String
    hacia::String
    resultado::String       # "OK" o "DENEGADO"
    ts::DateTime
end

"Error de una lectura mal formada; el receptor responde 400 con este mensaje."
struct ErrorLectura <: Exception
    mensaje::String
end
Base.showerror(io::IO, e::ErrorLectura) = print(io, e.mensaje)

#  Módulo de la estación que mide cada sensor de temperatura.
const MODULO_SENSOR = Dict("T-ALM" => "ALM", "T-EXT" => "EXT")
const MODULOS = Set(["COM", "DOR", "LAB-A", "LAB-B", "GEN", "RAD", "ALM", "EXT"])

# --------------------------------------------------------------------
# 1. JSON -> Lectura (con validación; nunca lanza otra cosa que ErrorLectura)
# --------------------------------------------------------------------
"""
    leer_lectura(json) -> Lectura

Convierte el JSON recibido (texto o diccionario) en una lectura tipada.
Si falta algo, lanza `ErrorLectura` diciendo exactamente qué.
"""
function leer_lectura(texto::AbstractString)
    d = try
        JSON3.read(texto, Dict{String,Any})
    catch
        throw(ErrorLectura("el cuerpo no es JSON válido"))
    end
    leer_lectura(d)
end

function leer_lectura(d::AbstractDict)
    tipo = string(get(d, "tipo", "temperatura"))
    ts = hora(d)
    if tipo == "temperatura"
        sensor = texto(d, "sensor")
        haskey(MODULO_SENSOR, sensor) ||
            throw(ErrorLectura("sensor desconocido: $sensor (se esperaba T-ALM o T-EXT)"))
        return LecturaTemperatura(sensor, ts, numero(d, "valor"))
    elseif tipo == "presencia"
        modulo = texto(d, "modulo")
        modulo in MODULOS || throw(ErrorLectura("módulo desconocido: $modulo"))
        n = numero(d, "personas")
        (isinteger(n) && n >= 0) || throw(ErrorLectura("'personas' debe ser un entero >= 0"))
        return LecturaPresencia(modulo, ts, Int(n))
    elseif tipo == "tarjeta"
        r = uppercase(texto(d, "resultado"))
        r in ("OK", "DENEGADO") || throw(ErrorLectura("'resultado' debe ser OK o DENEGADO"))
        return LecturaTarjeta(texto(d, "tarjeta"), texto(d, "puerta"),
                              texto(d, "desde"), texto(d, "hacia"), r, ts)
    else
        throw(ErrorLectura("tipo de lectura desconocido: $tipo"))
    end
end

function texto(d, k)
    v = get(d, k, nothing)
    (v isa AbstractString && !isempty(v)) || throw(ErrorLectura("falta '$k'"))
    String(v)
end

function numero(d, k)
    v = get(d, k, nothing)
    v isa Real || throw(ErrorLectura("falta '$k' o no es un número"))
    Float64(v)
end

#  Hora UTC: ISO 8601 ("2041-06-14T03:00:05Z") o epoch en segundos
#  (como temperatura.csv).
function hora(d)
    if haskey(d, "epoch") && d["epoch"] isa Real
        return unix2datetime(d["epoch"])
    end
    v = get(d, "ts_utc", nothing)
    v isa AbstractString || throw(ErrorLectura("falta 'ts_utc' (o 'epoch')"))
    s = replace(String(v), r"Z$" => "")
    try
        return DateTime(s, dateformat"yyyy-mm-ddTHH:MM:SS")
    catch
        throw(ErrorLectura("'ts_utc' no es una hora ISO 8601 UTC: $v"))
    end
end

iso(ts::DateTime) = Dates.format(ts, dateformat"yyyy-mm-ddTHH:MM:SS") * "Z"

# --------------------------------------------------------------------
# 2. Identificador ÚNICO y DETERMINISTA
#    La misma lectura siempre da el mismo id. Si Julia reenvía una
#    lectura que Java ya guardó, Java la ignora (ON CONFLICT DO NOTHING):
#    así un reintento nunca duplica evidencia.
# --------------------------------------------------------------------
clave(l::LecturaTemperatura) = "temp-$(l.sensor)"
clave(l::LecturaPresencia)   = "pres-$(l.modulo)"
clave(l::LecturaTarjeta)     = "tarj-$(l.tarjeta)-$(l.puerta)"

id_lectura(l::Lectura) =
    "vivo-" * clave(l) * "-" * Dates.format(l.ts, dateformat"yyyymmddTHHMMSS")

# --------------------------------------------------------------------
# 3. Lectura -> evento con el formato que espera Java (Lote.java)
# --------------------------------------------------------------------
tipo_evento(::LecturaTemperatura) = "lectura_temperatura"
tipo_evento(::LecturaPresencia)   = "conteo_personas"
tipo_evento(::LecturaTarjeta)     = "acceso_tarjeta"

campos_evento(l::LecturaTemperatura) = Dict{String,Any}(
    "modulo" => MODULO_SENSOR[l.sensor],
    "datos"  => Dict("sensor" => l.sensor, "celsius" => l.valor))
campos_evento(l::LecturaPresencia) = Dict{String,Any}(
    "modulo" => l.modulo,
    "datos"  => Dict("personas" => l.personas))
campos_evento(l::LecturaTarjeta) = Dict{String,Any}(
    "tarjeta" => l.tarjeta, "puerta" => l.puerta,
    "datos"   => Dict("desde" => l.desde, "hacia" => l.hacia, "resultado" => l.resultado))

"Los campos de la lectura como diccionario (para guardarla en la cola)."
a_dict(l::LecturaTemperatura) = Dict{String,Any}("tipo" => "temperatura",
    "sensor" => l.sensor, "ts_utc" => iso(l.ts), "valor" => l.valor)
a_dict(l::LecturaPresencia) = Dict{String,Any}("tipo" => "presencia",
    "modulo" => l.modulo, "ts_utc" => iso(l.ts), "personas" => l.personas)
a_dict(l::LecturaTarjeta) = Dict{String,Any}("tipo" => "tarjeta",
    "tarjeta" => l.tarjeta, "puerta" => l.puerta, "desde" => l.desde,
    "hacia" => l.hacia, "resultado" => l.resultado, "ts_utc" => iso(l.ts))

"""
    a_evento(lectura) -> Dict

Evento listo para `{"eventos":[...]}` de POST /evidencia. Las lecturas
en vivo llevan fuente "vivo" y origen "vivo"; el texto crudo es el JSON
de la lectura (se conserva intacto, como pide C1/C5).
"""
function a_evento(l::Lectura)
    ev = Dict{String,Any}(
        "id"           => id_lectura(l),
        "fuente"       => "vivo",
        "origen"       => "vivo",
        "tipo"         => tipo_evento(l),
        "ts_utc"       => iso(l.ts),
        "ts_precision" => "exacta",
        "estado"       => "valido",
        "crudo"        => JSON3.write(a_dict(l)))
    merge!(ev, campos_evento(l))
end

# --------------------------------------------------------------------
# 4. Lectura -> registros para la cola (evento y, si hace falta, problema)
#
#  Una tarjeta que no está en personal.csv NO se descarta ni se deja que
#  la base la rechace: se guarda como evento SOSPECHOSO, con la tarjeta
#  leída en datos.tarjeta_leida (la columna tarjeta queda null, porque
#  tiene llave foránea a la tabla tarjetas) y un PROBLEMA
#  "tarjeta_sospechosa" que apunta a ese evento. Así queda en la cadena
#  de custodia y Prolog la ve (acordado con Integrante 2).
# --------------------------------------------------------------------
"""
    a_registros(lectura, tarjetas_conocidas) -> Vector{Dict}

Lo que entra a la cola por una lectura: su evento y, si la tarjeta es
desconocida, también un problema. `nothing` = no se validan tarjetas.
"""
a_registros(l::Lectura, _) = [a_evento(l)]

function a_registros(l::LecturaTarjeta, conocidas)
    ev = a_evento(l)
    (conocidas === nothing || l.tarjeta in conocidas) && return [ev]
    ev["tarjeta"] = nothing
    ev["estado"] = "sospechoso"
    ev["datos"]["tarjeta_leida"] = l.tarjeta
    problema = Dict{String,Any}(
        "registro"    => "problema",          # marca interna; Reenvio la quita
        "id"          => "prob-" * ev["id"],
        "fuente"      => "vivo",
        "tipo"        => "tarjeta_sospechosa",
        "descripcion" => "Tarjeta $(l.tarjeta) leída en $(l.puerta) no está en personal.csv",
        "crudo"       => ev["crudo"],
        "severidad"   => "media",
        "evidencia"   => [ev["id"]])
    [ev, problema]
end

"¿Es un problema (y no un evento)? Lo usa Reenvio para armar el lote."
es_problema(r::AbstractDict) = get(r, "registro", nothing) == "problema"

"Los códigos de tarjeta de personal.csv (primera columna)."
function tarjetas_de_personal(ruta::AbstractString)
    Set{String}(String(strip(first(split(l, ',')))) for l in Iterators.drop(eachline(ruta), 1)
                if !isempty(strip(l)))
end

end # module
