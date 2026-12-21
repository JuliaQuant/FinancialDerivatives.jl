# Getting Started

## Installation

`FinancialDerivatives` is a registered package. To add it to your Julia packages, simply do the following in REPL:

```julia
pkg> add FinancialDerivatives
```

## Usage

To price a European option, create an `EuropeanOption`, an `EquityMarketData` with the current
market observables, and call `price` with the desired engine and model:

```julia
julia> using FinancialDerivatives

julia> md = EquityMarketData(spot_price=100.0, risk_free_rate=0.05, dividend_yield=0.0, volatility=0.3)

julia> opt = EuropeanOption(90.0, 180/365, false)

julia> price(AnalyticEngine(), opt, BlackScholes(), md)
3.228193652590808
```

`price` reads the spot price, the rates, and the volatility from the market data. The instrument holds only the terms of the contract: the payoff and the expiry.

The engine selects the numerical method. The model stays the same:

```julia
julia> price(BinomialEngine(), opt, BlackScholes(), md)
3.227574163612332

julia> american = AmericanOption(90.0, 180/365, false)

julia> price(BinomialEngine(; scheme=JarrowRudd()), american, BlackScholes(), md)
3.3074954524117497
```

To get the Greeks, load ForwardDiff.jl and call `greeks` with the arguments of `price`. The result holds the price and the Greeks:

```julia
julia> using ForwardDiff

julia> result = greeks(AnalyticEngine(), opt, BlackScholes(), md)
PricingResult{Float64}:
  price = 3.228193652590808
  delta = -0.23499674426950679
  gamma = 0.014586463932749608
  vega  = 21.579974037492583
  theta = -5.227515365760252
  rho   = -13.180866450184842

julia> result.delta
-0.23499674426950679
```

## Payoffs

An option type tells when the holder gets the money. A [`Payoff`](@ref) tells how much.
`EuropeanOption(90.0, 180/365, false)` is the short form for a [`VanillaPayoff`](@ref). To use a
different payoff, give it to the option as the first argument:

```julia
julia> digital = EuropeanOption(CashOrNothingPayoff(90.0, 10.0, true), 180/365)

julia> price(AnalyticEngine(), digital, BlackScholes(), md)
6.786676674773369

julia> average_strike = AsianOption(FloatingStrikePayoff(true), 180/365, (30:30:180) ./ 365)
```

For a payoff that is not in the package, give a function to a [`CustomPayoff`](@ref). The
second argument is the price at which the payoff changes, for example the strike:

```julia
julia> straddle = CustomPayoff(x -> abs(x - 90.0), 90.0)

julia> price(AnalyticEngine(), EuropeanOption(straddle, 180/365), BlackScholes(), md)
18.64842915267981

julia> price(BinomialEngine(), AmericanOption(straddle, 180/365), BlackScholes(), md)
18.710169473920942
```

The function can have a jump. `AnalyticEngine` integrates the payoff numerically. The
function gets one price, or the mean of the fixings for an `AsianOption`. It does not get
the full path.

To add a payoff with a name and its own fields, define a subtype of `Payoff`. The analytic
engine, the binomial tree, the finite-difference grid and the Monte Carlo engine then accept
it:

```julia
julia> struct Straddle <: Payoff
           k::Float64
       end

julia> (p::Straddle)(x) = abs(x - p.k)

julia> price(BinomialEngine(), EuropeanOption(Straddle(90.0), 180/365), BlackScholes(), md)
18.647190174732916
```

## Simulation

A model holds its parameters. To get the paths of a model, call `simulate`.
Each column of the result is one path:

```julia
julia> model = Vasicek(; k=1.0, θ=0.05, σ=0.02)

julia> rates = InterestRateMarketData(; short_rate=0.03)

julia> paths = simulate(MonteCarloEngine(; num_paths=1_000, num_steps=250), model, rates, 1.0)

julia> size(paths)
(251, 1000)
```

## Dates and day counts

An option can also take an issue date `t0` and an expiry date `t1`. A day count converts the two dates to the time to expiration. The default day count is [`Actual365Fixed`](@ref).

Integration with buisness days is supported: 

```julia
julia> using BusinessDays, Dates

julia> opt = EuropeanOption(; k=90.0, t0=Date(2024, 11, 25), t1=Date(2024, 12, 2), call=false,
                            daycount=Business252(:USNYSE))

julia> opt.t  # 4 trading days: the NYSE is closed on Thanksgiving
0.015873015873015872
```