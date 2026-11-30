using HTTP, JSON3

#  Un "Java falso" para probar sin la base: guarda los ids que recibe,
#  puede responder 503 (base caída) y rechaza con 400 la tarjeta XX-99.
const RECIBIDOS = Set{String}()
const PROBLEMAS = Set{String}()
const MODO = Ref(:ok)
function java_falso(req)
    MODO[] == :s503 && return HTTP.Response(503, "{\"error\":\"base caída\"}")
    lote = JSON3.read(String(req.body))
    if any(e -> get(e, :tarjeta, "") == "XX-99", lote.eventos)
        return HTTP.Response(400, "{\"error\":\"tarjeta desconocida XX-99\"}")
    end
    foreach(e -> push!(RECIBIDOS, String(e.id)), lote.eventos)
    foreach(p -> push!(PROBLEMAS, String(p.id)), get(lote, :problemas, []))
    HTTP.Response(200, "{\"nuevos\":$(length(lote.eventos))}")
end

function esperar(cond; seg = 15)
    t0 = time()
    while !cond() && time() - t0 < seg
        sleep(0.05)
    end
    cond()
end

post_lectura(d) = HTTP.post("http://127.0.0.1:18183/lectura", ["Content-Type" => "application/json"],
                            JSON3.write(d); status_exception = false, retry = false)

@testset "Receptor y reenvío" begin
    cola = abrir_cola(mktempdir())
    r = Reenviador(cola = cola, url = "http://127.0.0.1:18180/evidencia",
                   espera_inicial = 0.05, espera_maxima = 0.2)
    iniciar_reenvio!(r)
    s = Servicio(cola, DetectorAnomalias(), r)
    iniciar_receptor(s, "127.0.0.1", 18183)

    # ping y estado
    p = HTTP.get("http://127.0.0.1:18183/ping")
    @test JSON3.read(String(p.body)).servicio == "julia"

    # Lectura mal formada -> 400 con mensaje
    m = post_lectura(Dict("sensor" => "T-ALM", "valor" => 1))
    @test m.status == 400
    @test occursin("ts_utc", String(m.body))

    # 1) Java APAGADO: las 14 lecturas históricas se aceptan (202) y quedan en disco.
    ruta = joinpath(@__DIR__, "..", "..", "data", "entrada", "temperatura.csv")
    for linea in Iterators.drop(eachline(ruta), 1)
        epoch, sensor, c = split(strip(linea), ',')
        resp = post_lectura(Dict("epoch" => parse(Int, epoch), "sensor" => sensor, "valor" => parse(Float64, c)))
        @test resp.status == 202
    end
    # En Windows, conectar a un puerto cerrado tarda ~2 s en fallar
    # (reintenta la conexión antes de rendirse); por eso se ESPERA a que
    # haya al menos un intento fallido en vez de dormir un tiempo fijo.
    @test esperar(() -> r.intentos_fallidos > 0)
    @test pendientes(cola) == 16                 # 14 lecturas + 2 anomalías
    @test !r.java_disponible
    @test length(s.anomalias) == 2

    # 2) Java SE LEVANTA: llegan todas, ninguna se pierde ni se duplica.
    java = HTTP.serve!(java_falso, "127.0.0.1", 18180)
    @test esperar(() -> pendientes(cola) == 0)
    @test length(RECIBIDOS) == 16
    @test "deriv-anom-T-ALM-20410614T020000" in RECIBIDOS
    @test r.java_disponible

    # 3) La base se cae (503): la lectura espera; vuelve y se confirma.
    MODO[] = :s503
    @test post_lectura(Dict("tipo" => "presencia", "modulo" => "GEN",
                            "ts_utc" => "2041-06-14T03:00:00Z", "personas" => 0)).status == 202
    sleep(0.4)
    @test pendientes(cola) == 1
    # mientras tanto llegan una tarjeta inválida y otra válida
    post_lectura(Dict("tipo" => "tarjeta", "tarjeta" => "XX-99", "puerta" => "P5", "desde" => "RAD",
                      "hacia" => "GEN", "resultado" => "OK", "ts_utc" => "2041-06-14T03:01:00Z"))
    post_lectura(Dict("tipo" => "tarjeta", "tarjeta" => "MR-03", "puerta" => "P5", "desde" => "RAD",
                      "hacia" => "GEN", "resultado" => "OK", "ts_utc" => "2041-06-14T03:02:00Z"))
    MODO[] = :ok
    # 4) 400 en el lote: se aísla la mala (rechazada) y las demás se confirman.
    @test esperar(() -> pendientes(cola) == 0)
    @test "vivo-pres-GEN-20410614T030000" in RECIBIDOS
    @test "vivo-tarj-MR-03-P5-20410614T030200" in RECIBIDOS
    @test !("vivo-tarj-XX-99-P5-20410614T030100" in RECIBIDOS)
    e = estado_cola(cola)
    @test e["rechazadas"] == 1 && e["confirmadas"] == 18
    @test r.ultimo_error_en != ""

    # Con la lista de personal.csv, una tarjeta desconocida ya NO se
    # rechaza: entra como sospechosa junto con su problema.
    s.tarjetas = tarjetas_de_personal(joinpath(@__DIR__, "..", "..", "data", "entrada", "personal.csv"))
    rs = post_lectura(Dict("tipo" => "tarjeta", "tarjeta" => "ZZ-01", "puerta" => "P8", "desde" => "ALM",
                           "hacia" => "EXT", "resultado" => "OK", "ts_utc" => "2041-06-14T03:10:00Z"))
    @test JSON3.read(String(rs.body)).estado == "sospechoso"
    @test esperar(() -> pendientes(cola) == 0)
    @test "vivo-tarj-ZZ-01-P8-20410614T031000" in RECIBIDOS
    @test "prob-vivo-tarj-ZZ-01-P8-20410614T031000" in PROBLEMAS

    # Reenviar la misma lectura: 202, pero no se duplica.
    d = post_lectura(Dict("tipo" => "presencia", "modulo" => "GEN",
                          "ts_utc" => "2041-06-14T03:00:00Z", "personas" => 0))
    @test d.status == 202 && JSON3.read(String(d.body)).nueva == false

    est = JSON3.read(String(HTTP.get("http://127.0.0.1:18183/estado").body))
    @test est.cola.pendientes == 0 && est.anomalias_detectadas == 2
    @test est.cola.confirmadas == 20 && est.cola.rechazadas == 1

    detener_receptor(s); detener_reenvio!(r); close(java); cerrar!(cola)
end
