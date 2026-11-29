item(i) = Dict{String,Any}("id" => "vivo-prueba-$i", "valor" => i)

@testset "Cola durable" begin
    dir = mktempdir()

    c = abrir_cola(dir)
    @test encolar!(c, item(1))
    @test encolar!(c, item(2))
    @test encolar!(c, item(3))
    @test !encolar!(c, item(2))                  # mismo id: no se duplica
    @test pendientes(c) == 3
    @test [x["id"] for x in proximos(c, 2)] == ["vivo-prueba-1", "vivo-prueba-2"]

    @test confirmar!(c, ["vivo-prueba-1"]) == 1
    @test confirmar!(c, ["vivo-prueba-1"]) == 0  # confirmar dos veces no pasa nada
    @test rechazar!(c, ["vivo-prueba-3"], "400: tarjeta desconocida") == 1
    @test pendientes(c) == 1
    e = estado_cola(c)
    @test e["recibidas"] == 3 && e["confirmadas"] == 1 && e["rechazadas"] == 1
    cerrar!(c)

    # Reabrir: recupera exactamente lo pendiente
    c2 = abrir_cola(dir)
    @test [x["id"] for x in proximos(c2)] == ["vivo-prueba-2"]
    @test !encolar!(c2, item(1))                 # recuerda los ids ya vistos
    cerrar!(c2)

    # Nada se borra: el archivo de lecturas conserva las 3
    @test count(!isempty, readlines(joinpath(dir, "lecturas.log"))) == 3
    @test occursin("tarjeta desconocida", read(joinpath(dir, "rechazados.log"), String))
end

@testset "Cola sobrevive a matar el proceso" begin
    dir = mktempdir()
    src = joinpath(@__DIR__, "..", "src", "Cola.jl")
    # Otro proceso Julia encola 20 lecturas y muere de golpe (sin cerrar
    # archivos, como un kill -9): _exit no vacía búferes ni avisa a nadie.
    codigo = """
        include($(repr(src))); using .Cola
        c = abrir_cola($(repr(dir)))
        for i in 1:20
            encolar!(c, Dict("id" => "vivo-k-\$i", "valor" => i))
        end
        ccall(:_exit, Cvoid, (Cint,), 9)
    """
    p = run(ignorestatus(`$(Base.julia_cmd()) --startup-file=no --project=$(dirname(Base.active_project())) -e $codigo`))
    @test p.exitcode == 9
    c = abrir_cola(dir)
    @test pendientes(c) == 20                    # no se perdió ninguna
    cerrar!(c)
end

@testset "Línea cortada por una caída" begin
    dir = mktempdir()
    open(joinpath(dir, "lecturas.log"), "w") do io
        println(io, """{"id":"vivo-a","valor":1}""")
        print(io, """{"id":"vivo-b","val""")    # se cortó a mitad de escritura
    end
    c = abrir_cola(dir)
    @test pendientes(c) == 1
    @test estado_cola(c)["lineas_danadas"] == 1
    @test encolar!(c, Dict("id" => "vivo-c", "valor" => 3))
    cerrar!(c)
    # Lo que entró después de la línea dañada no se pega a ella.
    c = abrir_cola(dir)
    @test sort([x["id"] for x in proximos(c)]) == ["vivo-a", "vivo-c"]
    cerrar!(c)
end
