using HTTP, JSON3

const CSV_TEMP = joinpath(@__DIR__, "..", "..", "data", "entrada", "temperatura.csv")

#  Un emisor falso que guarda lo que recibe (y puede fallar a propósito).
function emisor_falso(destino; fallos = Ref(0))
    function (l)
        if fallos[] > 0
            fallos[] -= 1
            return :error
        end
        push!(destino, l)
        :ok
    end
end

function esperar_fin(sim; seg = 20)
    t0 = time()
    while sim.estado in (:corriendo, :pausado) && time() - t0 < seg
        sleep(0.02)
    end
end

@testset "Simulador" begin
    hist = lecturas_historicas(CSV_TEMP)
    @test length(hist) == 14
    @test issorted([l["epoch"] for l in hist])

    # Transmite las 14, en orden.
    rec = Dict{String,Any}[]
    sim = Sim(emitir = emisor_falso(rec), historico = hist, velocidad = 60_000)
    iniciar_sim!(sim); esperar_fin(sim)
    @test sim.estado == :terminado
    @test length(rec) == 14 && rec == hist
    @test sim.hora_simulada == "2041-06-14T02:20:00Z"

    # Respeta la velocidad: 50 min simulados a x3000 = ~1 s real.
    sim2 = Sim(emitir = emisor_falso(Dict{String,Any}[]), historico = hist, velocidad = 3000)
    t = @elapsed (iniciar_sim!(sim2); esperar_fin(sim2))
    @test 0.8 < t < 5

    # Pausa y reanuda: en pausa no se envía nada.
    rec3 = Dict{String,Any}[]
    sim3 = Sim(emitir = emisor_falso(rec3), historico = hist, velocidad = 600)   # ~5 s en total
    iniciar_sim!(sim3); sleep(0.6)
    pausar_sim!(sim3); sleep(0.1)
    n = length(rec3)
    sleep(0.8)
    @test sim3.estado == :pausado && length(rec3) == n
    reanudar_sim!(sim3)
    detener_sim!(sim3)                                # detener también funciona
    @test sim3.estado == :detenido

    # Si el receptor falla, reintenta: no se salta ninguna lectura.
    rec4 = Dict{String,Any}[]
    sim4 = Sim(emitir = emisor_falso(rec4; fallos = Ref(2)), historico = hist[1:3], velocidad = 60_000)
    iniciar_sim!(sim4); esperar_fin(sim4)
    @test sim4.reintentos == 2 && length(rec4) == 3

    # Modo continuo: sigue después del histórico, con ruido reproducible.
    rec5 = Dict{String,Any}[]
    sim5 = Sim(emitir = emisor_falso(rec5), historico = hist, velocidad = 600_000,
               continuo = true, max_generadas = 3)
    iniciar_sim!(sim5); esperar_fin(sim5)
    @test length(rec5) == 14 + 3 * 2                  # 3 rondas x 2 sensores
    @test rec5[end]["epoch"] == hist[end]["epoch"] + 3 * 60
    rec6 = Dict{String,Any}[]
    sim6 = Sim(emitir = emisor_falso(rec6), historico = hist, velocidad = 600_000,
               continuo = true, max_generadas = 3)
    iniciar_sim!(sim6); esperar_fin(sim6)
    @test rec6 == rec5                                # misma semilla, mismas lecturas
end

@testset "Simulador por HTTP de punta a punta" begin
    cola = abrir_cola(mktempdir())
    r = Reenviador(cola = cola, url = "http://127.0.0.1:18190/evidencia",   # Java apagado
                   espera_inicial = 0.05, espera_maxima = 0.2)
    iniciar_reenvio!(r)
    sim = Sim(emitir = emisor_http("http://127.0.0.1:18193/lectura"),
              historico = lecturas_historicas(CSV_TEMP), velocidad = 60_000)
    s = Servicio(cola, DetectorAnomalias(), r; simulador = sim)
    iniciar_receptor(s, "127.0.0.1", 18193)

    url = "http://127.0.0.1:18193/simulador"
    @test JSON3.read(String(HTTP.get(url).body)).estado == "detenido"
    mala = HTTP.post(url * "/iniciar", [], """{"velocidad":-1}"""; status_exception = false)
    @test mala.status == 400
    @test HTTP.post(url * "/iniciar", [], "'{velocidad:60}'"; status_exception = false).status == 400
    ok = HTTP.post(url * "/iniciar", [], """{"velocidad":60000}""")
    @test JSON3.read(String(ok.body)).estado == "corriendo"
    esperar_fin(sim)
    e = JSON3.read(String(HTTP.get("http://127.0.0.1:18193/estado").body))
    @test e.simulador.enviadas == 14
    @test e.cola.recibidas == 16                      # 14 lecturas + 2 anomalías, en disco
    @test e.anomalias_detectadas == 2

    # Repetir la simulación no duplica nada (ids deterministas).
    HTTP.post(url * "/iniciar", [], "")
    esperar_fin(sim)
    @test estado_cola(cola)["recibidas"] == 16

    detener_receptor(s); detener_reenvio!(r); cerrar!(cola)
end
