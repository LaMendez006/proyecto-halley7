using Dates

@testset "Lecturas" begin
    # Temperatura con hora ISO
    l = leer_lectura("""{"sensor":"T-ALM","ts_utc":"2041-06-14T01:55:00Z","valor":2.9}""")
    @test l isa LecturaTemperatura
    @test l.ts == DateTime(2041, 6, 14, 1, 55, 0)

    # Epoch de temperatura.csv: 2254786200 = 01:30 UTC del 14/06/2041
    l2 = leer_lectura(Dict("sensor" => "T-EXT", "epoch" => 2254786200, "valor" => -38.2))
    @test l2.ts == DateTime(2041, 6, 14, 1, 30, 0)

    # Id determinista: la misma lectura da siempre el mismo id
    @test id_lectura(l) == "vivo-temp-T-ALM-20410614T015500"
    @test id_lectura(l) == id_lectura(leer_lectura(Lecturas.a_dict(l)))

    # Evento con el formato de Java (Lote.java)
    ev = a_evento(l)
    @test ev["fuente"] == "vivo" && ev["origen"] == "vivo"
    @test ev["tipo"] == "lectura_temperatura"
    @test ev["modulo"] == "ALM"
    @test ev["datos"]["celsius"] == 2.9
    @test ev["ts_utc"] == "2041-06-14T01:55:00Z"
    @test all(k -> haskey(ev, k), ("id", "fuente", "tipo", "estado", "crudo"))

    # Presencia y tarjeta (despacho múltiple: un método por tipo)
    p = leer_lectura("""{"tipo":"presencia","modulo":"GEN","ts_utc":"2041-06-14T03:00:00Z","personas":0}""")
    @test a_evento(p)["tipo"] == "conteo_personas"
    @test a_evento(p)["datos"]["personas"] == 0
    t = leer_lectura("""{"tipo":"tarjeta","tarjeta":"MR-03","puerta":"P5","desde":"RAD","hacia":"GEN","resultado":"ok","ts_utc":"2041-06-14T03:01:00Z"}""")
    et = a_evento(t)
    @test et["tipo"] == "acceso_tarjeta" && et["tarjeta"] == "MR-03"
    @test et["datos"]["desde"] == "RAD" && et["datos"]["resultado"] == "OK"

    # Tarjeta desconocida: evento sospechoso + problema que lo cita
    conocidas = tarjetas_de_personal(joinpath(@__DIR__, "..", "..", "data", "entrada", "personal.csv"))
    @test "IV-07" in conocidas && length(conocidas) == 6
    @test length(a_registros(t, conocidas)) == 1                 # MR-03 sí existe
    x = leer_lectura(Dict("tipo" => "tarjeta", "tarjeta" => "XX-99", "puerta" => "P8", "desde" => "ALM",
                          "hacia" => "EXT", "resultado" => "OK", "ts_utc" => "2041-06-14T03:05:00Z"))
    evx, prx = a_registros(x, conocidas)
    @test evx["tarjeta"] === nothing && evx["estado"] == "sospechoso"
    @test evx["datos"]["tarjeta_leida"] == "XX-99"
    @test es_problema(prx) && !es_problema(evx)
    @test prx["tipo"] == "tarjeta_sospechosa" && prx["evidencia"] == [evx["id"]]
    @test length(a_registros(x, nothing)) == 1                   # sin validar

    # Lecturas mal formadas: error claro, nunca una excepción rara
    @test_throws ErrorLectura leer_lectura("esto no es json")
    @test_throws ErrorLectura leer_lectura("""{"sensor":"T-XYZ","ts_utc":"2041-06-14T01:55:00Z","valor":1}""")
    @test_throws ErrorLectura leer_lectura("""{"sensor":"T-ALM","valor":1}""")
    @test_throws ErrorLectura leer_lectura("""{"sensor":"T-ALM","ts_utc":"ayer","valor":1}""")
    @test_throws ErrorLectura leer_lectura("""{"tipo":"presencia","modulo":"LAB_B","ts_utc":"2041-06-14T03:00:00Z","personas":1}""")
    @test_throws ErrorLectura leer_lectura("""{"tipo":"presencia","modulo":"GEN","ts_utc":"2041-06-14T03:00:00Z","personas":-1}""")
    @test_throws ErrorLectura leer_lectura("""{"tipo":"radio"}""")
end
