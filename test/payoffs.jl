using Test
using Random
using ForwardDiff
using FinancialDerivatives

# test/quantlib/payoff_reference.py gives the reference values, with QuantLib-Python 1.44.
# The tolerance of a simulation is its bias and four standard deviations of the estimate.
t = 180 / 365
md = EquityMarketData(; spot_price=100.0, risk_free_rate=0.05, dividend_yield=0.01,
                      volatility=0.3)

@testset "Binary options" begin
    cash_call = (price=6.706277508112389, delta=0.16398030077523804,
                 gamma=-0.005441371298866539, vega=-8.050247949008032,
                 theta=2.128009756794613, rho=4.77949441779193)
    option = EuropeanOption(CashOrNothingPayoff(90.0, 10.0, true), t)
    analytic = greeks(AnalyticEngine(), option, BlackScholes(), md)
    @test analytic.price ≈ cash_call.price rtol = 1e-10
    @test analytic.delta ≈ cash_call.delta rtol = 1e-10
    @test analytic.gamma ≈ cash_call.gamma rtol = 1e-10
    @test analytic.vega ≈ cash_call.vega rtol = 1e-10
    @test analytic.theta ≈ cash_call.theta rtol = 1e-10
    @test analytic.rho ≈ cash_call.rho rtol = 1e-10

    # Without the ramp in the place of the jump, delta, gamma and vega are zero.
    mc = greeks(MonteCarloEngine(; num_paths=400_000, rng=Xoshiro(59)), option,
                BlackScholes(), md)
    @test mc.price ≈ cash_call.price rtol = 0.005
    @test mc.delta ≈ cash_call.delta rtol = 0.02
    @test mc.gamma ≈ cash_call.gamma rtol = 0.125
    @test mc.vega ≈ cash_call.vega rtol = 0.02
    @test mc.theta ≈ cash_call.theta rtol = 0.018
    @test mc.rho ≈ cash_call.rho rtol = 0.034

    asset_put = EuropeanOption(AssetOrNothingPayoff(90.0, false), t)
    @test price(AnalyticEngine(), asset_put, BlackScholes(), md) ≈ 24.105885606746156 rtol = 1e-10
    @test price(BinomialEngine(; scheme=LeisenReimer()), asset_put, BlackScholes(), md) ≈
          24.105885606746156 rtol = 1e-4
end

@testset "American binary option" begin
    # The holder exercises at the jump. Automatic differentiation of the tree gives a vega
    # that is 48 % too low.
    put = AmericanOption(CashOrNothingPayoff(90.0, 10.0, false), t)
    tree = greeks(BinomialEngine(), put, BlackScholes(), md)
    @test tree.price ≈ 6.157298667419502 rtol = 0.01
    @test tree.delta ≈ -0.3337617933017789 rtol = 0.01
    @test tree.vega ≈ 13.748838539147101 rtol = 0.01
    @test tree.rho ≈ -8.123284279011322 rtol = 0.015

    mc = greeks(MonteCarloEngine(; num_paths=40_000, num_steps=100, rng=Xoshiro(59)), put,
                BlackScholes(), md)
    @test mc.price ≈ 6.157298667419502 rtol = 0.09
    @test mc.delta ≈ -0.3337617933017789 rtol = 0.085
    @test mc.vega ≈ 13.748838539147101 rtol = 0.105
end

@testset "Capped payoff" begin
    tree = BinomialEngine(; scheme=LeisenReimer())
    capped = EuropeanOption(CappedPayoff(90.0, 15.0, true), t)
    exact = greeks(AnalyticEngine(), capped, BlackScholes(), md)
    result = greeks(tree, capped, BlackScholes(), md)
    @test result.price ≈ exact.price rtol = 1e-3
    @test result.vega ≈ exact.vega rtol = 0.01

    # With a regression on a cubic polynomial only, this price is 33 % too low.
    american = AmericanOption(CappedPayoff(90.0, 15.0, false), t)
    monte_carlo = MonteCarloEngine(; num_paths=20_000, num_steps=400, rng=Xoshiro(59))
    @test price(monte_carlo, american, BlackScholes(), md) ≈
          price(tree, american, BlackScholes(), md) rtol = 0.04
    @test price(FiniteDifferenceEngine(), american, BlackScholes(), md) ≈
          price(tree, american, BlackScholes(), md) rtol = 1e-3
end

@testset "Custom payoff" begin
    # The jump is at 90 and `k` is 100, thus the integration does not know the jump.
    custom = CustomPayoff(x -> x > 90 ? 10.0 : 0.0, 100.0)
    binary = CashOrNothingPayoff(90.0, 10.0, true)
    result = greeks(AnalyticEngine(), EuropeanOption(custom, t), BlackScholes(), md)
    exact = greeks(AnalyticEngine(), EuropeanOption(binary, t), BlackScholes(), md)
    @test result.price ≈ exact.price rtol = 1e-9
    @test result.delta ≈ exact.delta rtol = 1e-9
    @test result.gamma ≈ exact.gamma rtol = 1e-9
    @test result.vega ≈ exact.vega rtol = 1e-9
    @test result.theta ≈ exact.theta rtol = 1e-9
    @test result.rho ≈ exact.rho rtol = 1e-9

    grid = greeks(FiniteDifferenceEngine(), EuropeanOption(custom, t), BlackScholes(), md)
    @test grid.price ≈ exact.price rtol = 1e-3
    @test grid.vega ≈ exact.vega rtol = 0.01

    # The first fixing is one day after the start, thus theta cannot use a time step.
    fixings = [1; 30:30:180] ./ 365
    simulated = greeks(MonteCarloEngine(; num_paths=200_000, rng=Xoshiro(59)),
                       AsianOption(custom, t, fixings), BlackScholes(), md)
    smooth = greeks(MonteCarloEngine(; num_paths=200_000, rng=Xoshiro(59)),
                    AsianOption(binary, t, fixings), BlackScholes(), md)
    @test simulated.price ≈ smooth.price
    @test simulated.delta ≈ smooth.delta rtol = 0.015
    @test simulated.gamma ≈ smooth.gamma rtol = 0.09
    @test simulated.vega ≈ smooth.vega rtol = 0.04
    @test simulated.theta ≈ smooth.theta rtol = 0.19
end

@testset "Average-strike Asian option" begin
    # The last fixing is 30 days before the expiry.
    option = AsianOption(FloatingStrikePayoff(true), t, (30:30:150) ./ 365)
    result = greeks(MonteCarloEngine(; num_paths=400_000, rng=Xoshiro(59)), option,
                    BlackScholes(), md)
    @test result.price ≈ 5.533271465431229 rtol = 0.009
    # The price is proportional to the spot price.
    @test result.delta ≈ result.price / spot(md)
    @test result.gamma ≈ 0 atol = 1e-12
    # A European option does not supply the strike.
    @test_throws MethodError price(MonteCarloEngine(),
                                   EuropeanOption(FloatingStrikePayoff(true), t),
                                   BlackScholes(), md)
end
