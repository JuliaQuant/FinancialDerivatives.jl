using Test
using JET
using FinancialDerivatives

md = EquityMarketData(; spot_price=100.0, risk_free_rate=0.05, dividend_yield=0.01,
                      volatility=0.3)
eu_call = EuropeanOption(90.0, 180 / 365, true)
am_put = AmericanOption(90.0, 180 / 365, false)
asian_call = AsianOption(90.0, 180 / 365, true, (30:30:180) ./ 365)
capped_put = AmericanOption(CappedPayoff(90.0, 15.0, false), 180 / 365)
custom_straddle = EuropeanOption(CustomPayoff(x -> abs(x - 90.0), 90.0), 180 / 365)
average_strike_call = AsianOption(FloatingStrikePayoff(true), 180 / 365, (30:30:150) ./ 365)
heston = HestonModel(; v=0.09, v̄=0.09, κ=2.0, σ=0.3, ρ=-0.7)

@testset "JET" begin
    ours = (FinancialDerivatives,)

    @test_call target_modules=ours price(AnalyticEngine(), eu_call, BlackScholes(), md)
    @test_opt target_modules=ours price(AnalyticEngine(), eu_call, BlackScholes(), md)

    @test_call target_modules=ours price(AnalyticEngine(), custom_straddle, BlackScholes(),
                                         md)
    @test_opt target_modules=ours price(AnalyticEngine(), custom_straddle, BlackScholes(),
                                        md)

    @test_call target_modules=ours price(AnalyticEngine(), eu_call, heston, md)
    @test_opt target_modules=ours price(AnalyticEngine(), eu_call, heston, md)

    @test_call target_modules=ours price(BinomialEngine(), am_put, BlackScholes(), md)
    @test_opt target_modules=ours price(BinomialEngine(), am_put, BlackScholes(), md)

    @test_call target_modules=ours price(FiniteDifferenceEngine(), eu_call, BlackScholes(),
                                         md)
    @test_opt target_modules=ours price(FiniteDifferenceEngine(), eu_call, BlackScholes(),
                                        md)

    @test_call target_modules=ours price(FiniteDifferenceEngine(), am_put, BlackScholes(),
                                         md)
    @test_opt target_modules=ours price(FiniteDifferenceEngine(), am_put, BlackScholes(),
                                        md)

    @test_call target_modules=ours price(MonteCarloEngine(), eu_call, BlackScholes(), md)
    @test_opt target_modules=ours price(MonteCarloEngine(), eu_call, BlackScholes(), md)

    @test_call target_modules=ours price(MonteCarloEngine(), am_put, BlackScholes(), md)
    @test_opt target_modules=ours price(MonteCarloEngine(), am_put, BlackScholes(), md)

    @test_call target_modules=ours price(MonteCarloEngine(), asian_call, BlackScholes(), md)
    @test_opt target_modules=ours price(MonteCarloEngine(), asian_call, BlackScholes(), md)

    @test_call target_modules=ours price(MonteCarloEngine(), capped_put, BlackScholes(), md)
    @test_opt target_modules=ours price(MonteCarloEngine(), capped_put, BlackScholes(), md)

    @test_call target_modules=ours price(MonteCarloEngine(), average_strike_call,
                                         BlackScholes(), md)
    @test_opt target_modules=ours price(MonteCarloEngine(), average_strike_call,
                                        BlackScholes(), md)
end
