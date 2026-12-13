module GreeksModule

using ..Engines
using ..Instruments
using ..MarketData
using ..MarketData: AbstractMarketData, roll, shift
using ..Models: Model, LognormalModel, log_variance
using Random: Xoshiro
import ..Engines: greeks

const NO_BACKEND = "Load ForwardDiff.jl before you call `greeks`"

"Return the derivative of `f` at `x` with the method of the ForwardDiff extension."
ad_derivative(f, x) = throw(ArgumentError(NO_BACKEND))

"Return the gradient of `f` at `x` with the method of the ForwardDiff extension."
ad_gradient(f, x) = throw(ArgumentError(NO_BACKEND))

"""
Spot price shift of the central difference of gamma, as a fraction of `s σ √t`.

`s` is the spot price, `σ` is the volatility and `t` is the time to expiration. `s σ √t` is
approximately the standard deviation of the spot price at the expiry. Thus the relative bias
of gamma does not increase when the time to expiration decreases.
"""
const GAMMA_SHIFT = 0.05

"Return a copy of `engine` that gives each price the same random numbers."
function same_draws((; num_paths, num_steps, rng)::MonteCarloEngine)
    return MonteCarloEngine(num_paths, num_steps, copy(rng))
end
same_draws(engine::PricingEngine) = engine

"""
Return `engine` with a random number generator that `copy` accepts.

If `copy` does not accept the generator of `engine`, for example `RandomDevice`, one number
from that generator seeds a new `Xoshiro` generator.
"""
function with_copyable_rng(engine::MonteCarloEngine)
    (; num_paths, num_steps, rng) = engine
    applicable(copy, rng) && return engine
    return MonteCarloEngine(num_paths, num_steps, Xoshiro(rand(rng, UInt64)))
end
with_copyable_rng(engine::PricingEngine) = engine

"""
Price of `option` as a function of the shifts of the market data `md`.

`V()` returns the price. `V((ds, dσ, dt, dr))` returns the price after the time `dt`, with
the shifts `ds`, `dσ` and `dr` of the spot price, the volatility and the discount rate. Each
call uses the same random numbers. A Greek is a derivative of `V` at zero shifts.
"""
struct PriceFunction{E<:PricingEngine,O<:Option,M<:Model,D<:AbstractMarketData}
    engine::E
    option::O
    model::M
    md::D
end

(V::PriceFunction)() = price(same_draws(V.engine), V.option, V.model, V.md)

function (V::PriceFunction)((ds, dσ, dt, dr))
    (; engine, option, model, md) = V
    return price(same_draws(engine), roll(option, dt), model,
                 shift(roll(md, dt); spot=ds, volatility=dσ, discount_rate=dr))
end

"Return delta, vega, theta and rho: the gradient of `V` at zero shifts."
function first_order_greeks(V::PriceFunction)
    delta, vega, theta, rho = ad_gradient(V, zeros(4))
    return (; delta, vega, theta, rho)
end

"Return delta, with the spot price shift `ds`."
spot_delta(V::PriceFunction, ds) = ad_derivative(x -> V((x, 0, 0, 0)), ds)

"Shape of the price of an engine as a function of the spot price."
abstract type Smoothness end

"The price has a second derivative with respect to the spot price."
struct Smooth <: Smoothness end

"The price is a piecewise linear function of the spot price. Its second derivative is zero."
struct PiecewiseLinear <: Smoothness end

"""
Return the `Smoothness` of the price of `engine` as a function of the spot price.

The default is `PiecewiseLinear()`. A central difference of delta gives gamma for each
price. Automatic differentiation of delta gives gamma only for a smooth price.
"""
smoothness(::PricingEngine) = PiecewiseLinear()
smoothness(::AnalyticEngine) = Smooth()
# TODO(#87): give `FiniteDifferenceEngine` a `greeks` method that reads delta, gamma and
# theta from the grid, as the tree reads them from its nodes. Automatic differentiation
# then gives only vega and rho.

"Return gamma with the method for the smoothness of the price of the engine."
spot_gamma(V::PriceFunction) = spot_gamma(smoothness(V.engine), V)

"Return gamma, by automatic differentiation of delta."
function spot_gamma(::Smooth, V::PriceFunction)
    return ad_derivative(ds -> spot_delta(V, ds), zero(spot(V.md)))
end

"Return gamma as a central difference of delta."
function spot_gamma(::PiecewiseLinear, V::PriceFunction)
    (; option, md) = V
    h = GAMMA_SHIFT * spot(md) * √log_variance(md, zero(option.t), option.t)
    return (spot_delta(V, h) - spot_delta(V, -h)) / 2h
end

"""
Return `vega`, or `NaN` if `model` does not read the volatility of the market data.

A `LognormalModel` reads that volatility. The other models, for example `HestonModel`, get
the volatility from their parameters.
"""
market_vega(::Model, vega) = oftype(vega, NaN)
market_vega(::LognormalModel, vega) = vega

function greeks(engine::PricingEngine, option::Option, model::Model, md::AbstractMarketData)
    V = PriceFunction(with_copyable_rng(engine), option, model, md)
    (; delta, vega, theta, rho) = first_order_greeks(V)
    return PricingResult(V(), delta, spot_gamma(V), market_vega(model, vega), theta, rho)
end

end # module GreeksModule
