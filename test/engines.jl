using Test
using Random
using FinancialDerivatives

eu_md = EquityMarketData(; spot_price=100.0, risk_free_rate=0.05, dividend_yield=0.01,
                         volatility=0.3)
eu_put = EuropeanOption(90.0, 180 / 365, false)

fx_md = FXMarketData(; spot_price=100.0, domestic_rate=0.05, foreign_rate=0.025,
                     volatility=0.3)
fxp = FXOption(90.0, 180 / 365, false)

@testset "Engines agree" begin
    # A European option has one value, for each engine and for each asset class.
    exact = price(AnalyticEngine(), eu_put, BlackScholes(), eu_md)
    monte_carlo = MonteCarloEngine(; num_paths=100_000, rng=Xoshiro(59))
    @test price(BinomialEngine(), eu_put, BlackScholes(), eu_md) ≈ exact atol = 0.01
    @test price(monte_carlo, eu_put, BlackScholes(), eu_md) ≈ exact atol = 0.1
    @test price(FiniteDifferenceEngine(), eu_put, BlackScholes(), eu_md) ≈ exact atol = 1e-4
    # The type of the option does not select the asset class.
    @test price(BinomialEngine(), eu_put, GarmanKohlhagen(), fx_md) ≈
          price(AnalyticEngine(), fxp, GarmanKohlhagen(), fx_md) atol = 0.01

    # The dividend yield is more than the rate, thus the early exercise of the call has value.
    call = AmericanOption(100.0, 1.0, true)
    high_dividend = EquityMarketData(; spot_price=100.0, risk_free_rate=0.03,
                                     dividend_yield=0.08, volatility=0.3)
    @test price(FiniteDifferenceEngine(), call, BlackScholes(), high_dividend) ≈
          price(BinomialEngine(; scheme=LeisenReimer()), call, BlackScholes(),
                high_dividend) atol = 0.002
end

@testset "Extreme inputs of the finite-difference grid" begin
    # The growth is ten standard deviations of the logarithm of the price.
    call = EuropeanOption(100.0, 1.0, true)
    low_vol = EquityMarketData(; spot_price=100.0, risk_free_rate=0.1, dividend_yield=0.0,
                               volatility=0.01)
    @test price(FiniteDifferenceEngine(; num_nodes=51), call, BlackScholes(), low_vol) ≈
          price(AnalyticEngine(), call, BlackScholes(), low_vol) rtol = 1e-5

    # With a high variance, the step between two nodes is large.
    long_call = EuropeanOption(100.0, 5.0, true)
    high_vol = EquityMarketData(; spot_price=100.0, risk_free_rate=0.03, dividend_yield=0.0,
                                volatility=2.0)
    @test price(FiniteDifferenceEngine(), long_call, BlackScholes(), high_vol) ≈
          price(AnalyticEngine(), long_call, BlackScholes(), high_vol) rtol = 2e-4

    # A call with a strike of zero is the underlying without its dividends.
    zero_strike = EuropeanOption(0.0, 180 / 365, true)
    @test price(FiniteDifferenceEngine(), zero_strike, BlackScholes(), eu_md) ≈
          100exp(-0.01 * 180 / 365) rtol = 1e-6
end

@testset "Term structure" begin
    # Each curve fails outside the horizons from zero to the expiry.
    t = 2.0
    strict(curve) = h -> 0 ≤ h ≤ t ? curve(h) : throw(DomainError(h))
    rate = strict(h -> 0.02 + 0.01h)
    vol = strict(h -> 0.25 + 0.05h)
    put = EuropeanOption(100.0, t, false)
    american_put = AmericanOption(100.0, t, false)

    # A European option has the value of the flat market data at the expiry.
    curve_md = EquityMarketData(; spot_price=100.0, risk_free_rate=rate,
                                dividend_yield=0.01,
                                volatility=vol)
    flat_md = EquityMarketData(; spot_price=100.0, risk_free_rate=rate(t),
                               dividend_yield=0.01, volatility=vol(t))
    exact = price(AnalyticEngine(), put, BlackScholes(), flat_md)
    @test price(AnalyticEngine(), put, BlackScholes(), curve_md) ≈ exact
    @test price(BinomialEngine(), put, BlackScholes(), curve_md) ≈ exact atol = 0.01

    # An American option depends on the forward rate of each step. The reference value is
    # from a tree that reads the forward rate of each step.
    rate_md = EquityMarketData(; spot_price=100.0, risk_free_rate=rate, dividend_yield=0.0,
                               volatility=0.3)
    @test price(BinomialEngine(), american_put, BlackScholes(), rate_md) ≈ 13.84 atol = 0.01
    @test price(FiniteDifferenceEngine(), american_put, BlackScholes(), rate_md) ≈ 13.84 atol = 0.01
    monte_carlo = MonteCarloEngine(; num_paths=100_000, num_steps=100, rng=Xoshiro(59))
    @test price(monte_carlo, american_put, BlackScholes(), curve_md) ≈
          price(BinomialEngine(), american_put, BlackScholes(), curve_md) atol = 0.2
end

@testset "Invalid inputs" begin
    @test_throws ArgumentError BinomialEngine(; steps=0)
    @test_throws ArgumentError MonteCarloEngine(; num_steps=0)
    @test_throws ArgumentError FiniteDifferenceEngine(; num_nodes=2)
    @test_throws ArgumentError AsianOption(90.0, 1.0, true, [0.5, 0.25])
    @test_throws ArgumentError EquityMarketData(; spot_price=100.0, risk_free_rate="5%",
                                                dividend_yield=0.0, volatility=0.3)

    # With too few steps for the rate, a probability of the tree is more than 1.
    call = EuropeanOption(100.0, 1.0, true)
    low_vol = EquityMarketData(; spot_price=100.0, risk_free_rate=0.1, dividend_yield=0.0,
                               volatility=0.01)
    @test_throws ArgumentError price(BinomialEngine(; steps=10), call, BlackScholes(),
                                     low_vol)

    # The total variance of this volatility decreases.
    falling = EquityMarketData(; spot_price=100.0, risk_free_rate=0.05, dividend_yield=0.0,
                               volatility=h -> 0.4 - 0.3h)
    @test_throws ArgumentError price(MonteCarloEngine(; num_steps=10),
                                     AmericanOption(90.0, 1.0, false), BlackScholes(),
                                     falling)

    # The Monte Carlo engine has no method for a model with two factors.
    heston = HestonModel(; v=0.09, v̄=0.09, κ=2.0, σ=0.3, ρ=-0.7)
    @test_throws MethodError price(MonteCarloEngine(), eu_put, heston, eu_md)
end
