#  Halley-7 · pruebas del componente Julia
#  Ejecutar desde la raíz del repositorio:
#      julia --project=julia julia/test/runtests.jl
using Test

include(joinpath(@__DIR__, "..", "src", "Lecturas.jl"))
include(joinpath(@__DIR__, "..", "src", "Cola.jl"))
using .Lecturas, .Cola

@testset "Halley-7 · Julia" begin
    include("test_lecturas.jl")
    include("test_cola.jl")
end
