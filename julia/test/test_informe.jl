#  Pruebas del informe C6.
#  No consultan Java: usan eventos de ejemplo y la salida local.

@testset "Informe C6" begin
    tarjeta = Informe.a_evidencia(Dict(
        "id" => "tarj-1", "tipo" => "acceso_tarjeta",
        "ts_utc" => "2041-06-14T01:20:33Z", "estado" => "valido",
        "persona_id" => "valcarcel", "tarjeta" => "IV-07",
        "modulo" => "GEN", "puerta" => "P4",
        "datos" => Dict("resultado" => "OK")))

    presencia = Informe.a_evidencia(Dict(
        "id" => "pres-1", "tipo" => "conteo_personas",
        "ts_utc" => "2041-06-14T01:30:00Z", "estado" => "valido",
        "modulo" => "COM", "datos" => Dict("personas" => 1)))

    temperatura = Informe.a_evidencia(Dict(
        "id" => "temp-1", "tipo" => "lectura_temperatura",
        "ts_utc" => "2041-06-14T01:50:00Z", "estado" => "valido",
        "modulo" => "ALM",
        "datos" => Dict("sensor" => "T-ALM", "celsius" => 11.8)))

    corte = Informe.a_evidencia(Dict(
        "id" => "ene-1", "tipo" => "corte_energia",
        "ts_utc" => "2041-06-14T01:40:00Z", "estado" => "valido",
        "datos" => Dict("afecta" => ["COM", "DOR"], "nota" => "RAD con baterías")))

    restablecido = Informe.a_evidencia(Dict(
        "id" => "ene-2", "tipo" => "energia_restablecida",
        "ts_utc" => "2041-06-14T02:15:00Z", "estado" => "valido",
        "datos" => Dict()))

    radio = Informe.a_evidencia(Dict(
        "id" => "rad-1", "tipo" => "mensaje_radio",
        "ts_utc" => "2041-06-14T02:00:00Z", "estado" => "valido",
        "persona_texto" => "Petrov",
        "datos" => Dict("texto" => "Sigo sin luz")))

    bitacora = Informe.a_evidencia(Dict(
        "id" => "bit-1", "tipo" => "nota_bitacora",
        "ts_utc" => "2041-06-14T01:50:00Z", "estado" => "valido",
        "datos" => Dict("texto" => "Sin luz otra vez")))

    anomalia = Informe.a_evidencia(Dict(
        "id" => "anom-1", "tipo" => "anomalia_temperatura",
        "ts_utc" => "2041-06-14T02:00:00Z", "estado" => "valido",
        "modulo" => "ALM",
        "datos" => Dict(
            "sensor" => "T-ALM", "valor_nuevo" => -6.3, "valor_anterior" => 11.8,
            "reglas" => [Dict("regla" => "caida", "valor_anterior" => 11.8)])))

    otra = Informe.a_evidencia(Dict(
        "id" => "otra-1", "tipo" => "evento_raro",
        "ts_utc" => nothing, "estado" => "corrupto", "datos" => Dict()))

    @test tarjeta isa Informe.EvTarjeta
    @test presencia isa Informe.EvPresencia
    @test temperatura isa Informe.EvTemperatura
    @test corte isa Informe.EvEnergia
    @test radio isa Informe.EvRadio
    @test bitacora isa Informe.EvBitacora
    @test anomalia isa Informe.EvAnomalia
    @test otra isa Informe.EvOtra

    @test occursin("IV-07", Informe.describir(tarjeta))
    @test occursin("Presencia en COM", Informe.describir(presencia))
    @test occursin("11.8", Informe.describir(temperatura))
    @test occursin("Corte de energía", Informe.describir(corte))
    @test occursin("Energía restablecida", Informe.describir(restablecido))
    @test occursin("Petrov", Informe.describir(radio))
    @test occursin("Bitácora", Informe.describir(bitacora))
    @test occursin("Anomalía", Informe.describir(anomalia))
    @test occursin("evento_raro", Informe.describir(otra))

    @test occursin("tarj-1", Informe.citar(tarjeta))
    @test occursin("tarjeta", Informe.citar(tarjeta))
    @test Informe.instante(tarjeta) isa DateTime
    @test Informe.instante(otra) === nothing

    @test Informe.fuente(corte) == "energía"
    @test Informe.fuente(radio) == "radio"

    intervalos = Informe.intervalos_sin_datos([corte, restablecido])
    @test length(intervalos) == 1
    @test intervalos[1]["desde"] == "2041-06-14T01:40:00Z"
    @test intervalos[1]["hasta"] == "2041-06-14T02:15:00Z"

    datos = Informe.DatosInforme(
        snapshot_version = 42,
        vista = "corregida",
        eventos = Informe.Evidencia[
            tarjeta, presencia, temperatura, corte, restablecido, radio, bitacora, anomalia],
        problemas = [Dict(
            "id" => "prob-1", "fuente" => "tarjetas", "tipo" => "duplicado",
            "descripcion" => "fila repetida", "severidad" => "media",
            "evidencia" => ["tarj-1"])],
        consultas = [Dict(
            "id" => "cons-1", "investigador" => "ana",
            "pregunta" => Dict("pregunta" => "quien_pudo_estar", "modulo" => "ALM"),
            "snapshot_version" => 42, "vista" => "corregida",
            "respuesta" => Dict(
                "resultado" => "posible", "razon" => "evidencia compatible",
                "evidencia" => ["tarj-1"]))],
        integridad = Dict{String,Any}(
            "ok" => true, "eslabones_revisados" => 7,
            "ultimo_hash_valido" => "abc123"),
        sin_datos = intervalos)

    html = Informe.generar_html(datos)
    @test occursin("Halley-7 · Informe del caso", html)
    @test occursin("Línea de tiempo", html)
    @test occursin("Problemas de las fuentes", html)
    @test occursin("Preguntas y respuestas", html)
    @test occursin("Integridad", html)
    @test occursin("sin-datos", html)
    @test occursin("tarj-1", html)
    @test occursin("prob-1", html)
    @test occursin("cons-1", html)
    @test occursin("abc123", html)
    @test html == Informe.generar_html(datos)

    ruta_salida = joinpath(@__DIR__, "..", "..", "salida")
    if isdir(ruta_salida)
        desde_archivos = Informe.cargar_desde_archivos(ruta_salida)
        @test length(desde_archivos.eventos) == 56
        @test !isempty(desde_archivos.problemas)
        @test length(desde_archivos.sin_datos) == 1
    end
end
