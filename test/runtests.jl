using Test
using SafeTestsets

@testset "FinancialDerivatives.jl" begin
    @safetestset "Instruments" include("instruments.jl")
    @safetestset "Payoffs" include("payoffs.jl")
    @safetestset "Analytic engine" include("analytic.jl")
    @safetestset "Binomial tree" include("binomial_tree.jl")
    @safetestset "Monte Carlo" include("monte_carlo.jl")
    @safetestset "Engines" include("engines.jl")
    @safetestset "Greeks" include("greeks.jl")
    @safetestset "Aqua" include("aqua.jl")
end
