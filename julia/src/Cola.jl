#  ====================================================================
#  Halley-7 · Cola.jl — cola DURABLE en disco
#  Responsable: Integrante 3 (Julia, capacidad C3)
#
#  Garantía: una lectura que el receptor aceptó (respondió 202) NO se
#  pierde aunque Julia se caiga, Java esté apagado o se reinicie el
#  equipo. Para eso, antes de responder 202:
#
#    1. la lectura se escribe en data/queue/lecturas.log
#       (una línea JSON por lectura, solo se AGREGA, nunca se reescribe);
#    2. se hace flush + fsync, para que quede en el disco y no en un
#       búfer de memoria.
#
#  Cuando Java confirma (HTTP 200), el id se agrega a confirmados.log.
#  Si Java rechaza el dato (HTTP 400: dato inválido, reintentar no
#  sirve), va a rechazados.log con el motivo: se aparta, no se borra.
#
#  Al arrancar, la cola relee los tres archivos:
#      pendientes = lecturas.log − confirmados − rechazados
#  y el reenvío continúa justo donde quedó.
#
#  Alternativas descartadas (docs/BITACORA.md):
#    - cola solo en memoria (Channel): se pierde todo si Julia se cae;
#    - guardar solo "el último id enviado": falla si los envíos se
#      confirman en desorden; un conjunto de ids confirmados no.
#  ====================================================================
module Cola

using JSON3
using Dates

export ColaDurable, abrir_cola, cerrar!, encolar!, proximos, confirmar!,
       rechazar!, estado_cola, pendientes

mutable struct ColaDurable
    dir::String
    log::IOStream                     # lecturas.log     (agregar)
    conf::IOStream                    # confirmados.log  (agregar)
    rech::IOStream                    # rechazados.log   (agregar)
    candado::ReentrantLock            # el receptor y el reenvío la usan a la vez
    pendientes::Vector{Dict{String,Any}}
    vistos::Set{String}               # todos los ids que alguna vez entraron
    confirmados::Set{String}
    rechazados::Set{String}
    lineas_danadas::Int               # líneas cortadas por una caída a mitad de escritura
end

"""
    abrir_cola(dir) -> ColaDurable

Abre (o crea) la cola en `dir` y recupera lo pendiente de una ejecución
anterior.
"""
function abrir_cola(dir::AbstractString)
    mkpath(dir)
    rlog, rconf, rrech = (joinpath(dir, f) for f in
                          ("lecturas.log", "confirmados.log", "rechazados.log"))

    confirmados = Set{String}(leer_ids(rconf))
    rechazados  = Set{String}(leer_ids(rrech))
    vistos = Set{String}()
    pend = Dict{String,Any}[]
    danadas = 0
    if isfile(rlog)
        for linea in eachline(rlog)
            isempty(strip(linea)) && continue
            item = try
                JSON3.read(linea, Dict{String,Any})
            catch
                danadas += 1          # se conserva en el archivo; solo no se usa
                continue
            end
            id = get(item, "id", nothing)
            (id isa AbstractString && !(id in vistos)) || continue
            push!(vistos, id)
            (id in confirmados || id in rechazados) || push!(pend, item)
        end
    end
    archivos = map((rlog, rconf, rrech)) do ruta
        io = open(ruta, "a")
        # Si una caída dejó la última línea a medias, se cierra con un
        # salto de línea: así lo nuevo no se pega a la línea dañada.
        termina_sin_salto(ruta) && escribir_durable(io, "")
        io
    end
    ColaDurable(dir, archivos..., ReentrantLock(), pend, vistos,
                confirmados, rechazados, danadas)
end

function termina_sin_salto(ruta)
    filesize(ruta) == 0 && return false
    open(ruta) do io
        seekend(io); skip(io, -1)
        read(io, UInt8) != UInt8('\n')
    end
end

#  Primer campo de cada línea "id<TAB>..." (o la línea completa).
leer_ids(ruta) = isfile(ruta) ?
    [first(split(l, '\t')) for l in eachline(ruta) if !isempty(strip(l))] : String[]

function cerrar!(c::ColaDurable)
    lock(c.candado) do
        close(c.log); close(c.conf); close(c.rech)
    end
    nothing
end

"""
    encolar!(c, item) -> Bool

Guarda `item` (un Dict con "id") en disco ANTES de devolver.
Devuelve `false` si ese id ya había entrado (no lo duplica).
"""
function encolar!(c::ColaDurable, item::AbstractDict)
    id = string(item["id"])
    lock(c.candado) do
        id in c.vistos && return false
        escribir_durable(c.log, JSON3.write(item))
        push!(c.vistos, id)
        push!(c.pendientes, Dict{String,Any}(item))
        true
    end
end

"Hasta `n` elementos pendientes, en orden de llegada (no los saca de la cola)."
proximos(c::ColaDurable, n::Integer = 50) =
    lock(() -> c.pendientes[1:min(n, length(c.pendientes))], c.candado)

pendientes(c::ColaDurable) = lock(() -> length(c.pendientes), c.candado)

"Java guardó estos ids (HTTP 200): ya no están pendientes."
function confirmar!(c::ColaDurable, ids)
    lock(c.candado) do
        nuevos = [string(i) for i in ids if !(string(i) in c.confirmados)]
        isempty(nuevos) && return 0
        escribir_durable(c.conf, join(nuevos, '\n'))
        union!(c.confirmados, nuevos)
        filter!(it -> !(string(it["id"]) in c.confirmados), c.pendientes)
        length(nuevos)
    end
end

"Java rechazó el dato (HTTP 400). Se aparta con su motivo; nunca se borra."
function rechazar!(c::ColaDurable, ids, motivo::AbstractString)
    lock(c.candado) do
        m = replace(motivo, r"[\t\r\n]+" => " ")
        nuevos = [string(i) for i in ids if !(string(i) in c.rechazados)]
        isempty(nuevos) && return 0
        escribir_durable(c.rech, join(("$i\t$(now(UTC))\t$m" for i in nuevos), '\n'))
        union!(c.rechazados, nuevos)
        filter!(it -> !(string(it["id"]) in c.rechazados), c.pendientes)
        length(nuevos)
    end
end

estado_cola(c::ColaDurable) = lock(c.candado) do
    Dict{String,Any}(
        "recibidas"      => length(c.vistos),
        "pendientes"     => length(c.pendientes),
        "confirmadas"    => length(c.confirmados),
        "rechazadas"     => length(c.rechazados),
        "lineas_danadas" => c.lineas_danadas)
end

# --------------------------------------------------------------------
# Escritura que sobrevive a una caída: línea + flush + fsync.
# --------------------------------------------------------------------
function escribir_durable(io::IOStream, texto::AbstractString)
    write(io, texto, '\n')
    flush(io)                       # del búfer de Julia al sistema operativo
    sincronizar_disco(io)           # del sistema operativo al disco
end

function sincronizar_disco(io::IOStream)
    try
        f = fd(io)
        n = f isa Integer ? Cint(f) : reinterpret(Cint, f)
        if Sys.iswindows()
            ccall(:_commit, Cint, (Cint,), n)
        else
            ccall(:fsync, Cint, (Cint,), n)
        end
    catch
        # Si el sistema no permite fsync, el flush ya dejó el dato en
        # el sistema operativo (sobrevive a una caída de Julia).
    end
    nothing
end

end # module
