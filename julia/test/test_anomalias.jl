using Dates

#  Las 14 lecturas de data/entrada/temperatura.csv, en orden.
function lecturas_historicas()
    ruta = joinpath(@__DIR__, "..", "..", "data", "entrada", "temperatura.csv")
    ls = Lectura[]
    for linea in Iterators.drop(eachline(ruta), 1)
        isempty(strip(linea)) && continue
        epoch, sensor, celsius = split(strip(linea), ',')
        push!(ls, leer_lectura(Dict("epoch" => parse(Int, epoch), "sensor" => String(sensor),
                                    "valor" => parse(Float64, celsius))))
    end
    ls
end

@testset "Anomalías" begin
    d = DetectorAnomalias()
    anomalias = filter(!isnothing, [observar!(d, l) for l in lecturas_historicas()])

    # Solo el almacén; el exterior baja poco a poco y no es anomalía.
    @test !isempty(anomalias)
    @test all(a -> a["datos"]["sensor"] == "T-ALM", anomalias)

    # La caída de unos 18 °C entre 01:50 y 02:00 queda detectada.
    a2 = only(filter(a -> a["ts_utc"] == "2041-06-14T02:00:00Z", anomalias))
    caida = only(filter(r -> r["regla"] == "caida", a2["datos"]["reglas"]))
    @test caida["valor_anterior"] == 11.8
    @test caida["ts_anterior"] == "2041-06-14T01:50:00Z"
    @test caida["variacion"] ≈ -18.1
    @test a2["datos"]["valor_anterior"] == 11.8   # el resumen usa la caída acumulada

    # Todas las anomalías caen entre 01:50 y 02:00.
    @test all(a -> "2041-06-14T01:50:00Z" < a["ts_utc"] <= "2041-06-14T02:00:00Z", anomalias)

    # Evento derivado, marcado como tal y con el formato de Java.
    @test a2["origen"] == "derivada"
    @test a2["tipo"] == "anomalia_temperatura"
    @test a2["modulo"] == "ALM"
    @test "vivo-temp-T-ALM-20410614T020000" in a2["datos"]["basada_en"]
    @test all(k -> haskey(a2, k), ("id", "fuente", "tipo", "estado", "crudo"))

    # Ruido normal: no dispara.
    d2 = DetectorAnomalias()
    t0 = DateTime(2041, 6, 14, 3, 0, 0)
    ruido = [12.0, 12.1, 11.8, 12.2, 11.9, 12.0, 12.3, 11.7]
    @test all(isnothing, [observar!(d2, LecturaTemperatura("T-ALM", t0 + Minute(5i), x))
                          for (i, x) in enumerate(ruido)])

    # Una lectura repetida (reintento) no genera otra anomalía.
    d3 = DetectorAnomalias()
    l1 = LecturaTemperatura("T-ALM", t0, 12.0)
    l2 = LecturaTemperatura("T-ALM", t0 + Minute(5), 2.0)
    @test observar!(d3, l1) === nothing
    @test observar!(d3, l2) !== nothing
    @test observar!(d3, l2) === nothing

    # Otras lecturas (presencia, tarjeta) no se analizan.
    @test observar!(d3, LecturaPresencia("GEN", t0, 1)) === nothing

    # Umbrales configurables: con un salto de 20 °C, la lectura de 01:55
    # (-8.9 °C) ya no basta por sí sola, pero la caída acumulada sí.
    d4 = DetectorAnomalias(umbral_salto = 20.0, k = 100.0)
    an4 = filter(!isnothing, [observar!(d4, l) for l in lecturas_historicas()])
    @test [a["ts_utc"] for a in an4] == ["2041-06-14T02:00:00Z"]
end
