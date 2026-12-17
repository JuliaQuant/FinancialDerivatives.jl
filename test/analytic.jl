using Test
using Dates
using FinancialDerivatives

eu_md = EquityMarketData(; spot_price=100.0, risk_free_rate=0.05, dividend_yield=0.01,
                         volatility=0.3)
eu_put = EuropeanOption(90.0, 180 / 365, false)
eu_call = EuropeanOption(90.0, 180 / 365, true)

fx_md = FXMarketData(; spot_price=100.0, domestic_rate=0.05, foreign_rate=0.025,
                     volatility=0.3)
fxp = FXOption(90.0, 180 / 365, false)
fxc = FXOption(90.0, 180 / 365, true)

@testset "Black-Scholes" begin
    @test price(AnalyticEngine(), eu_put, BlackScholes(), eu_md) ≈ 3.34 atol = 0.1
    @test price(AnalyticEngine(), eu_call, BlackScholes(), eu_md) ≈ 15.04 atol = 0.1
    # put-call parity
    k, t = eu_call.payoff.k, eu_call.t
    r, q, S = discount_rate(eu_md, t), dividend_yield(eu_md), spot(eu_md)
    @test price(AnalyticEngine(), eu_call, BlackScholes(), eu_md) + k * exp(-r * t) ≈
          price(AnalyticEngine(), eu_put, BlackScholes(), eu_md) + S * exp(-q * t)
end

@testset "Garman-Kohlhagen" begin
    @test price(AnalyticEngine(), fxp, GarmanKohlhagen(), fx_md) ≈ 3.51 atol = 0.25
    @test price(AnalyticEngine(), fxc, GarmanKohlhagen(), fx_md) ≈ 14.48 atol = 0.25
end

@testset "Heston" begin
    s, r, σ, q, k = 56371, 0.05078, 0.86, 0.005, 58000
    t0 = Date(2024, 5, 11)
    t1 = t0 + Month(3)
    heston_md = EquityMarketData(spot_price=float(s), risk_free_rate=r,
                                 dividend_yield=q, volatility=σ)
    m = HestonModel(v=σ^2, v̄=σ^2, κ=2, σ=σ, ρ=-0.7)
    eu_put_h = EuropeanOption(; k, t0, t1, call=false)
    eu_call_h = EuropeanOption(; k, t0, t1, call=true)

    # The time between the two dates has the Actual/365 Fixed day count.
    @test eu_call_h.t == 92 / 365
    @test price(AnalyticEngine(), eu_call_h, m, heston_md) ≈ 8982 atol = 1
    # put-call parity
    @test price(AnalyticEngine(), eu_call_h, m, heston_md) + k * exp(-r * eu_call_h.t) ≈
          price(AnalyticEngine(), eu_put_h, m, heston_md) + s * exp(-q * eu_put_h.t)
end
