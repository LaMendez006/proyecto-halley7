#  Halley-7 · pruebas del componente Julia
#  Ejecutar desde la raíz del repositorio:
#      julia --project=julia julia/test/runtests.jl
using Test
using Dates

include(joinpath(@__DIR__, "..", "src", "Lecturas.jl"))
include(joinpath(@__DIR__, "..", "src", "Cola.jl"))
include(joinpath(@__DIR__, "..", "src", "Anomalias.jl"))
include(joinpath(@__DIR__, "..", "src", "Reenvio.jl"))
include(joinpath(@__DIR__, "..", "src", "Simulador.jl"))
include(joinpath(@__DIR__, "..", "src", "Receptor.jl"))
include(joinpath(@__DIR__, "..", "src", "Informe.jl"))
using .Lecturas, .Cola, .Anomalias, .Reenvio, .Simulador, .Receptor, .Informe

@testset "Halley-7 · Julia" begin
    include("test_lecturas.jl")
    include("test_cola.jl")
    include("test_anomalias.jl")
    include("test_receptor.jl")
    include("test_simulador.jl")
    include("test_informe.jl")
end
