using Test
using Random
using Statistics
using FinancialDerivatives

am_md = EquityMarketData(; spot_price=100.0, risk_free_rate=0.05, dividend_yield=0.0,
                         volatility=0.3)
am_put = AmericanOption(90.0, 180 / 365, false)
am_call = AmericanOption(90.0, 180 / 365, true)

@testset "Longstaff-Schwartz" begin
    engine = MonteCarloEngine(; rng=Xoshiro(59))
    @test price(engine, am_put, BlackScholes(), am_md) ≈ 3.22 atol = 0.4
    @test price(engine, am_call, BlackScholes(), am_md) ≈ 15.42 atol = 1.0
end

@testset "Short-rate paths" begin
    k, r, σ, θ, t = 1.0, 0.1, 0.2, 0.05, 1.0
    steps, paths = 200, 5_000
    md = InterestRateMarketData(; short_rate=r)
    engine = MonteCarloEngine(; num_paths=paths, num_steps=steps, rng=Xoshiro(60))

    # Exact mean and standard deviation at expiry, of the rate or of its logarithm.
    decay = exp(-k * t)
    rate_mean = θ + (r - θ) * decay
    ou_std = σ * √((1 - decay^2) / (2k))
    a = 2k - σ^2
    decay2 = exp(-a * t)
    bs_integral = θ * (1 - decay2) / a + (r - θ) * (decay - decay2) / (a - k)
    bs_second_moment = r^2 * decay2 + 2k * θ * bs_integral
    cir_var = r * σ^2 / k * (decay - decay^2) + θ * σ^2 / (2k) * (1 - decay)^2
    cases = [(Vasicek(; k, θ, σ), identity, rate_mean, ou_std),
             (BrennanSchwartz(; k, θ, σ), identity, rate_mean,
              √(bs_second_moment - rate_mean^2)),
             (CoxIngersollRoss(; k, θ, σ), identity, rate_mean, √cir_var),
             (BlackKarasinski(; k, θ, σ), log, log(θ) + (log(r) - log(θ)) * decay, ou_std),
             (RendlemanBartter(; θ, σ), log, log(r) + (θ - σ^2 / 2) * t, σ * √t)]

    for (model, scale, μ, s) in cases
        sims = simulate(engine, model, md, t)
        @test size(sims) == (steps + 1, paths)
        final = scale.(sims[end, :])
        @test mean(final) ≈ μ atol = 5s / √paths
        @test std(final) ≈ s rtol = 0.1
    end

    # Shocks this large push the simulated rate below zero.
    wild = CoxIngersollRoss(; k, θ=0.01, σ=2.0)
    wild_md = InterestRateMarketData(; short_rate=0.01)
    @test all(isfinite, simulate(engine, wild, wild_md, t))
end
