module GreeksModule

using ..Engines
using ..Instruments
using ..MarketData
using ..MarketData: AbstractMarketData, roll, shift
using ..Models: Model, LognormalModel, growth_rate, log_variance
using ..Payoffs: BinaryPayoff, CustomPayoff, Payoff, SmoothedPayoff, has_one_kink, smoothed
using Random: RandomDevice, Xoshiro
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

"""
Half-width of the ramp in the place of a jump of the payoff, as a fraction of `σ √t`.

A wide ramp increases the bias of the Greeks, and a narrow ramp increases their noise.
"""
const RAMP_WIDTH = 0.5

"""
Shift of the finite differences of a rough price, as a fraction of `σ √t`.

A large shift increases the bias of the Greeks. With a small shift, the jumps are more than
the change of the price.
"""
const ROUGH_SHIFT = 0.1

"Return a copy of `engine` that gives each price the same random numbers."
function same_draws((; num_paths, num_steps, rng)::MonteCarloEngine)
    return MonteCarloEngine(num_paths, num_steps, copy(rng))
end
same_draws(engine::PricingEngine) = engine

"""
Return `engine` with a generator that `copy` can reproduce.

A `RandomDevice` has no state to copy. Thus one number from it seeds a new `Xoshiro`
generator.
"""
reproducible(engine::PricingEngine) = engine
function reproducible((; num_paths, num_steps, rng)::MonteCarloEngine{RandomDevice})
    return MonteCarloEngine(num_paths, num_steps, Xoshiro(rand(rng, UInt64)))
end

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

"Return delta, with the spot price shift `ds`."
spot_delta(V::PriceFunction, ds) = ad_derivative(x -> V((x, 0, 0, 0)), ds)

"Shape of a price as a function of the shifts of the market data."
abstract type Smoothness end

"The price has a second derivative. Automatic differentiation gives each Greek."
struct Smooth <: Smoothness end

"The price has kinks. Automatic differentiation gives each Greek, but not gamma."
struct Kinked <: Smoothness end

"The price has jumps or many kinks. Only finite differences of the price give the Greeks."
struct Rough <: Smoothness end

"Return the `Smoothness` of `payoff` as a function of the price of the underlying."
smoothness(::Payoff) = Kinked()
smoothness(::Union{BinaryPayoff,CustomPayoff}) = Rough()
smoothness(::SmoothedPayoff) = Smooth()

"""
Return the `Smoothness` of the price that `V` returns.

A closed-form price is smooth. If the strike is the only kink of the payoff, the price has
kinks. For the other payoffs, the price is rough with early exercise, because the holder
exercises the option at the cap or at the jump.
"""
smoothness(::PriceFunction{AnalyticEngine}) = Smooth()
function smoothness((; engine, option)::PriceFunction)
    has_one_kink(option.payoff) && return Kinked()
    isamerican(option) && return Rough()
    return smoothness(engine, option.payoff)
end

"""
Return the `Smoothness` of the price of `engine` for a European option with `payoff`.

The price of a simulation has the smoothness of the payoff. In a tree, a shift of the market
data moves the nodes. If a node crosses a kink of the payoff, the price is rough. The last
nodes of a Leisen-Reimer tree do not cross the strike, thus a jump at the strike has no effect.
"""
smoothness(::PricingEngine, payoff::Payoff) = smoothness(payoff)
smoothness(::BinomialEngine, ::Payoff) = Rough()
smoothness(::BinomialEngine, ::BinaryPayoff) = Kinked()

"""
Return the `PriceFunction` that gives the Greeks of `V`.

The default is `V`. On a simulated path, the derivative of a payoff with a jump is zero at
almost each price. Thus the function for a `MonteCarloEngine` has a ramp in the place of the
jump. With early exercise, a ramp changes the exercise time. Thus an option that `isamerican`
keeps its payoff.
"""
differentiable(V::PriceFunction) = V
function differentiable(V::PriceFunction{<:MonteCarloEngine})
    (; engine, option, model, md) = V
    isamerican(option) && return V
    w = RAMP_WIDTH * √log_variance(md, zero(option.t), option.t)
    return PriceFunction(engine, smoothed(option, w), model, md)
end

"Return delta, vega, theta and rho with the method for the smoothness of the price."
first_order_greeks(V::PriceFunction) = first_order_greeks(smoothness(V), V)

"Return delta, vega, theta and rho: the gradient of `V` at zero shifts."
function first_order_greeks(::Smoothness, V::PriceFunction)
    delta, vega, theta, rho = ad_gradient(V, zeros(4))
    return (; delta, vega, theta, rho)
end

"Return delta, vega, theta and rho as finite differences of the price."
function first_order_greeks(::Rough, V::PriceFunction)
    (; option, md) = V
    (; t) = option
    deviation = √log_variance(md, zero(t), t)
    ds = ROUGH_SHIFT * spot(md) * deviation
    dσ = ROUGH_SHIFT * volatility(md, t)
    dr = ROUGH_SHIFT * deviation / t

    delta = (V((ds, 0, 0, 0)) - V((-ds, 0, 0, 0))) / 2ds
    vega = (V((0, dσ, 0, 0)) - V((0, -dσ, 0, 0))) / 2dσ
    rho = (V((0, 0, 0, dr)) - V((0, 0, 0, -dr))) / 2dr
    return (; delta, vega, theta=rough_theta(V, delta), rho)
end

"Return theta as a finite difference of the price."
function rough_theta(V::PriceFunction, delta)
    dt = ROUGH_SHIFT * V.option.t
    # The curves of the market data start at the horizon zero, thus `dt` cannot be negative.
    return (4V((0, 0, dt, 0)) - V((0, 0, 2dt, 0)) - 3V()) / 2dt
end

"Return theta of an [`AsianOption`](@ref) from the Black-Scholes equation."
function rough_theta(V::PriceFunction{<:PricingEngine,<:AsianOption}, delta)
    (; option, model, md) = V
    now = zero(option.t)
    s = spot(md)
    diffusion = (volatility(md, now) * s)^2 * spot_gamma(Rough(), V) / 2
    return discount_rate(md, now) * V() - growth_rate(model, md, now) * s * delta -
           diffusion
end

# TODO(#87): give `FiniteDifferenceEngine` a `greeks` method that reads delta, gamma and
# theta from the grid, as the tree reads them from its nodes. Automatic differentiation
# then gives only vega and rho.

"Return gamma with the method for the smoothness of the price."
spot_gamma(V::PriceFunction) = spot_gamma(smoothness(V), V)

"Return gamma, by automatic differentiation of delta."
function spot_gamma(::Smooth, V::PriceFunction)
    return ad_derivative(ds -> spot_delta(V, ds), zero(spot(V.md)))
end

"Return gamma as a central difference of delta."
function spot_gamma(::Kinked, V::PriceFunction)
    (; option, md) = V
    h = GAMMA_SHIFT * spot(md) * √log_variance(md, zero(option.t), option.t)
    return (spot_delta(V, h) - spot_delta(V, -h)) / 2h
end

"Return gamma as a second difference of the price."
function spot_gamma(::Rough, V::PriceFunction)
    (; option, md) = V
    # A second difference has more noise than a first difference, thus the shift is larger.
    h = 3ROUGH_SHIFT * spot(md) * √log_variance(md, zero(option.t), option.t)
    return (V((h, 0, 0, 0)) - 2V() + V((-h, 0, 0, 0))) / h^2
end

"""
Return `vega`, or `NaN` if `model` does not read the volatility of the market data.

A `LognormalModel` reads that volatility. The other models, for example `HestonModel`, get
the volatility from their parameters.
"""
market_vega(::Model, vega) = oftype(vega, NaN)
market_vega(::LognormalModel, vega) = vega

function greeks(engine::PricingEngine, option::Option, model::Model, md::AbstractMarketData)
    V = PriceFunction(reproducible(engine), option, model, md)
    W = differentiable(V)
    (; delta, vega, theta, rho) = first_order_greeks(W)
    return PricingResult(V(), delta, spot_gamma(W), market_vega(model, vega), theta, rho)
end

end # module GreeksModule
