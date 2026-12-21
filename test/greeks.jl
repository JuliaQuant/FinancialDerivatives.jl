using Test
using Dates
using Random
using Statistics
using ForwardDiff
using FinancialDerivatives

eu_md = EquityMarketData(; spot_price=100.0, risk_free_rate=0.05, dividend_yield=0.01,
                         volatility=0.3)
eu_put = EuropeanOption(90.0, 180 / 365, false)
eu_call = EuropeanOption(90.0, 180 / 365, true)

am_put = AmericanOption(90.0, 180 / 365, false)

fx_md = FXMarketData(; spot_price=100.0, domestic_rate=0.05, foreign_rate=0.025,
                     volatility=0.3)
fxc = FXOption(90.0, 180 / 365, true)

"Model of a forward price. Its growth does not depend on the discount rate."
struct ForwardPrice <: LognormalModel end
FinancialDerivatives.growth_rate(::ForwardPrice, md, t) = 0.0

@testset "Derivative of the discount factor only" begin
    # The growth and the variance do not depend on the rate. The derivative is `-t * price`.
    value(r) = price(FiniteDifferenceEngine(), eu_put, ForwardPrice(),
                     EquityMarketData(; spot_price=100.0, risk_free_rate=r,
                                      dividend_yield=0.0, volatility=0.3))
    @test ForwardDiff.derivative(value, 0.05) ≈ -180 / 365 * value(0.05) rtol = 1e-4
end

@testset "European options against QuantLib" begin
    # test/quantlib/european_reference.py gives the reference values, with QuantLib-Python 1.44.
    bs_put = (price=3.34557497274416, delta=-0.24105885606746155,
              gamma=0.014758227069771427, vega=21.83408936349745,
              theta=-5.509688008490092, rho=-13.53770658714591)
    analytic = greeks(AnalyticEngine(), eu_put, BlackScholes(), eu_md)
    @test analytic.price ≈ bs_put.price rtol = 1e-10
    @test analytic.delta ≈ bs_put.delta rtol = 1e-10
    @test analytic.gamma ≈ bs_put.gamma rtol = 1e-10
    @test analytic.vega ≈ bs_put.vega rtol = 1e-10
    @test analytic.theta ≈ bs_put.theta rtol = 1e-10
    @test analytic.rho ≈ bs_put.rho rtol = 1e-10

    # Each tolerance is four standard deviations of the estimate, from 100 seeds.
    mc = greeks(MonteCarloEngine(; num_paths=100_000, rng=Xoshiro(59)), eu_put,
                BlackScholes(), eu_md)
    @test mc.price ≈ bs_put.price rtol = 0.025
    @test mc.delta ≈ bs_put.delta rtol = 0.02
    @test mc.gamma ≈ bs_put.gamma rtol = 0.07
    @test mc.vega ≈ bs_put.vega rtol = 0.021
    @test mc.theta ≈ bs_put.theta rtol = 0.021
    @test mc.rho ≈ bs_put.rho rtol = 0.02

    fd = greeks(FiniteDifferenceEngine(), eu_put, BlackScholes(), eu_md)
    @test fd.price ≈ bs_put.price rtol = 5e-4
    @test fd.delta ≈ bs_put.delta rtol = 5e-4
    @test fd.gamma ≈ bs_put.gamma rtol = 5e-4
    @test fd.vega ≈ bs_put.vega rtol = 5e-4
    @test fd.theta ≈ bs_put.theta rtol = 5e-4
    @test fd.rho ≈ bs_put.rho rtol = 5e-4

    lr_call = (price=15.045679936878148, delta=0.7539332975207942,
               gamma=0.014775570925776502, vega=21.83408720418889,
               theta=-8.91245610987515, rho=29.76484943032709)
    tree = greeks(BinomialEngine(; scheme=LeisenReimer()), eu_call, BlackScholes(), eu_md)
    @test tree.price ≈ lr_call.price rtol = 1e-6
    @test tree.delta ≈ lr_call.delta rtol = 1e-6
    @test tree.gamma ≈ lr_call.gamma rtol = 1e-6
    @test tree.vega ≈ lr_call.vega rtol = 1e-6
    # QuantLib gets theta from the price, delta and gamma with the Black-Scholes equation.
    # The theta of the nodes has half the error of that value.
    @test tree.theta ≈ lr_call.theta rtol = 1e-3
    @test tree.rho ≈ lr_call.rho rtol = 1e-6

    gk_call = (price=14.494019091892891, delta=0.7374962475271192,
               gamma=0.01500424833620849, vega=22.198066031650914,
               theta=-7.870951415516993, rho=29.221942517664193)
    fx = greeks(AnalyticEngine(), fxc, GarmanKohlhagen(), fx_md)
    @test fx.price ≈ gk_call.price rtol = 1e-10
    @test fx.delta ≈ gk_call.delta rtol = 1e-10
    @test fx.gamma ≈ gk_call.gamma rtol = 1e-10
    @test fx.vega ≈ gk_call.vega rtol = 1e-10
    @test fx.theta ≈ gk_call.theta rtol = 1e-10
    @test fx.rho ≈ gk_call.rho rtol = 1e-10

    heston_call = (price=14.99755937766442, delta=0.7929627921804538,
                   gamma=0.012613969353836295, theta=-8.041385112369897,
                   rho=31.709019350500963)
    heston = greeks(AnalyticEngine(), eu_call,
                    HestonModel(; v=0.09, v̄=0.0625, κ=1.5, σ=0.4, ρ=-0.6), eu_md)
    @test heston.price ≈ heston_call.price rtol = 1e-4
    @test heston.delta ≈ heston_call.delta rtol = 1e-4
    @test heston.gamma ≈ heston_call.gamma rtol = 1e-4
    # The Heston model does not read the volatility of the market data.
    @test isnan(heston.vega)
    @test heston.theta ≈ heston_call.theta rtol = 1e-4
    @test heston.rho ≈ heston_call.rho rtol = 1e-4
end

@testset "American options against QuantLib" begin
    # test/quantlib/american_reference.py gives the reference values, with QuantLib-Python 1.44.
    crr_put = (price=3.4104758570946734, delta=-0.24721640215035992,
               gamma=0.015324637702868456, vega=22.314208903786437,
               theta=-5.736697564821597, rho=-11.731479870091821)
    lr_put = (price=3.4108004295503163, delta=-0.2472810939296119,
              gamma=0.015326269820309118, vega=22.06512334201438,
              theta=-5.737157021930102, rho=-11.737180870237118)
    tree = greeks(BinomialEngine(), am_put, BlackScholes(), eu_md)
    @test tree.price ≈ crr_put.price rtol = 1e-4
    @test tree.delta ≈ crr_put.delta rtol = 1e-4
    @test tree.gamma ≈ crr_put.gamma rtol = 1e-4
    # A Leisen-Reimer tree gives vega and rho. The vega of the QuantLib CRR tree has an
    # error of 1 %.
    @test tree.vega ≈ lr_put.vega rtol = 1e-4
    @test tree.theta ≈ crr_put.theta rtol = 1e-4
    @test tree.rho ≈ lr_put.rho rtol = 1e-4

    fd_put = (price=3.4105903164898477, delta=-0.24722378262827216,
              gamma=0.015317060772474935, vega=22.06447772411302,
              theta=-5.741104355740362, rho=-11.73879312875492)
    fd = greeks(FiniteDifferenceEngine(), am_put, BlackScholes(), eu_md)
    @test fd.price ≈ fd_put.price rtol = 5e-4
    @test fd.delta ≈ fd_put.delta rtol = 5e-4
    @test fd.gamma ≈ fd_put.gamma rtol = 5e-4
    @test fd.vega ≈ fd_put.vega rtol = 5e-4
    # The theta of QuantLib is the change of the price over one day, not the derivative.
    @test fd.theta ≈ fd_put.theta rtol = 2e-3
    @test fd.rho ≈ fd_put.rho rtol = 1e-3

    # The spot price is near the exercise boundary. Without the position of the boundary
    # between two nodes, vega and rho have an error of more than 20 %.
    qd_put = (price=22.513363305484354, delta=-0.9712807454659966, vega=4.165624917398247,
              rho=-5.200581926416703)
    near_md = EquityMarketData(; spot_price=100.0, risk_free_rate=0.05, dividend_yield=0.0,
                               volatility=0.2)
    near = greeks(FiniteDifferenceEngine(), AmericanOption(122.5, 1.0, false),
                  BlackScholes(), near_md)
    @test near.price ≈ qd_put.price rtol = 1e-4
    @test near.delta ≈ qd_put.delta rtol = 1e-3
    @test near.vega ≈ qd_put.vega rtol = 5e-3
    @test near.rho ≈ qd_put.rho rtol = 5e-3

    # The tree of 2001 steps gives the reference of the simulation. Each tolerance is the bias
    # of the least-squares method and four standard deviations of the estimate, from 60 seeds.
    mc = greeks(MonteCarloEngine(; num_paths=40_000, num_steps=100, rng=Xoshiro(59)),
                am_put, BlackScholes(), eu_md)
    @test mc.price ≈ lr_put.price rtol = 0.039
    @test mc.delta ≈ lr_put.delta rtol = 0.048
    @test mc.gamma ≈ lr_put.gamma rtol = 0.17
    @test mc.vega ≈ lr_put.vega rtol = 0.036
    @test mc.theta ≈ lr_put.theta rtol = 0.041
    @test mc.rho ≈ lr_put.rho rtol = 0.06
end

@testset "Asian options against QuantLib" begin
    # test/quantlib/asian_reference.py gives the reference values, with QuantLib-Python 1.44.
    engine = MonteCarloEngine(; num_paths=400_000, rng=Xoshiro(59))
    fixings = (30:30:180) ./ 365
    call = AsianOption(90.0, 180 / 365, true, fixings)
    put = AsianOption(90.0, 180 / 365, false, fixings)
    # Each tolerance is four standard deviations of the estimate, from 100 seeds.
    result = greeks(engine, call, BlackScholes(), eu_md)
    @test result.price ≈ 12.253714474329584 rtol = 0.0067
    @test result.delta ≈ 0.8102373440621715 rtol = 0.004
    @test result.gamma ≈ 0.01910641969436 rtol = 0.032
    @test result.vega ≈ 11.604818502730652 rtol = 0.021
    @test result.theta ≈ -11.224078354076545 rtol = 0.026
    @test result.rho ≈ 17.49667302493485 rtol = 0.004
    # The put has the same random numbers as the call. Thus put-call parity gives each
    # difference of the Greeks with little noise.
    put_result = greeks(engine, put, BlackScholes(), eu_md)
    @test put_result.price ≈ 1.3668070521900226 rtol = 0.019
    k, t = call.payoff.k, call.t
    r, q, s = discount_rate(eu_md, t), dividend_yield(eu_md), spot(eu_md)
    df, m = exp(-r * t), mean(exp.((r - q) .* fixings))
    @test result.delta - put_result.delta ≈ df * m rtol = 0.001
    @test put_result.gamma ≈ result.gamma rtol = 1e-10
    @test put_result.vega ≈ result.vega rtol = 0.027
    @test result.theta - put_result.theta ≈ df * (q * s * m - r * k) rtol = 0.1
    @test result.rho - put_result.rho ≈
          df * (s * mean(fixings .* exp.((r - q) .* fixings)) - t * (s * m - k)) rtol = 7e-4
    # The tree must not price an Asian option as a European option.
    @test_throws MethodError price(BinomialEngine(), call, BlackScholes(), eu_md)
    daily = AsianOption(; k=90.0, t0=Date(2025, 1, 2), t1=Date(2025, 7, 1), call=true)
    @test daily.fixings == (1:180) ./ 365
end

@testset "Monte Carlo gamma near the expiry" begin
    # A spot price shift of 1 % gives a gamma 13 % too low for this option. The tolerance is
    # four standard deviations of the estimate, from 100 seeds.
    one_day = EuropeanOption(100.0, 1 / 365, false)
    mc = greeks(MonteCarloEngine(; num_paths=100_000, rng=Xoshiro(59)), one_day,
                BlackScholes(), eu_md)
    @test mc.gamma ≈ greeks(AnalyticEngine(), one_day, BlackScholes(), eu_md).gamma rtol = 0.061
    # `copy` does not accept a `RandomDevice`.
    @test greeks(MonteCarloEngine(; num_paths=1000, rng=RandomDevice()), eu_put,
                 BlackScholes(), eu_md) isa PricingResult
end
