using Test
using ForwardDiff
using FinancialDerivatives

eu_md = EquityMarketData(; spot_price=100.0, risk_free_rate=0.05, dividend_yield=0.01,
                         volatility=0.3)
eu_put = EuropeanOption(90.0, 180 / 365, false)
eu_call = EuropeanOption(90.0, 180 / 365, true)

am_md = EquityMarketData(; spot_price=100.0, risk_free_rate=0.05, dividend_yield=0.0,
                         volatility=0.3)
am_put = AmericanOption(90.0, 180 / 365, false)
am_call = AmericanOption(90.0, 180 / 365, true)

@testset "Cox-Ross-Rubinstein" begin
    engine = BinomialEngine(; scheme=CoxRossRubinstein())
    @test price(engine, am_put, BlackScholes(), am_md) ≈ 3.22 atol = 0.1
    @test price(engine, am_call, BlackScholes(), am_md) ≈ 15.42 atol = 0.1
    # Without dividends, the early exercise of a call has no value.
    @test greeks(engine, am_call, BlackScholes(), am_md) ==
          greeks(engine, eu_call, BlackScholes(), am_md)
end

@testset "Jarrow-Rudd" begin
    engine = BinomialEngine(; scheme=JarrowRudd())
    @test price(engine, am_put, BlackScholes(), am_md) ≈ 3.22 atol = 0.25
    @test price(engine, am_call, BlackScholes(), am_md) ≈ 15.42 atol = 0.25
end

@testset "Tian" begin
    engine = BinomialEngine(; scheme=Tian())
    @test price(engine, am_put, BlackScholes(), am_md) ≈ 3.22 atol = 0.25
    @test price(engine, am_call, BlackScholes(), am_md) ≈ 15.42 atol = 0.25
end

@testset "Leisen-Reimer" begin
    # The default number of steps is even. The tree must then use one more step.
    engine = BinomialEngine(; scheme=LeisenReimer())
    @test price(engine, eu_put, BlackScholes(), eu_md) ≈
          price(AnalyticEngine(), eu_put, BlackScholes(), eu_md) atol = 1e-5
    @test price(engine, am_put, BlackScholes(), am_md) ≈ 3.22 atol = 0.25
end

@testset "Rendleman-Bartter" begin
    engine = BinomialEngine(; scheme=RendlemanBartterTree())
    @test price(engine, am_put, BlackScholes(), am_md) ≈ 3.22 atol = 0.25
    @test price(engine, am_call, BlackScholes(), am_md) ≈ 15.42 atol = 0.25
end
