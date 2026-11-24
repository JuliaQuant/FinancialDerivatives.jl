module GreeksModule

using ..Engines
using ..Instruments
using ..Instruments: with_expiry
using ..MarketData
using ..MarketData: AbstractMarketData
using ..Models: Model
import ..Engines: greeks
import ..MarketData: spot, discount_rate, dividend_yield, foreign_rate, volatility,
                     short_rate

"""
Market data `md` after the time `elapsed`, with a shift of the spot price, the volatility and
the discount rate.

A rate and a volatility are the forward values from the time `elapsed` in `md`. The shift of
a rate or of a volatility is the same for each horizon. A derivative with respect to a shift
or to `elapsed` is a Greek.
"""
struct ShiftedMarketData{M<:AbstractMarketData,S,V,T,R} <: AbstractMarketData
    md::M
    spot_shift::S
    volatility_shift::V
    elapsed::T
    rate_shift::R
end

# Forward rate from the horizon `start` to the horizon `start + t`.
function forward(rate, start, t)
    # The engines multiply a rate at the horizon zero by zero. Any finite value is correct.
    iszero(t) && return rate(start)
    return (rate(start + t) * (start + t) - rate(start) * start) / t
end

spot((; md, spot_shift)::ShiftedMarketData) = spot(md) + spot_shift

function volatility((; md, volatility_shift, elapsed)::ShiftedMarketData, t)
    return √forward(h -> volatility(md, h)^2, elapsed, t) + volatility_shift
end

function discount_rate((; md, elapsed, rate_shift)::ShiftedMarketData, t)
    return forward(h -> discount_rate(md, h), elapsed, t) + rate_shift
end

dividend_yield((; md)::ShiftedMarketData) = dividend_yield(md)
function foreign_rate((; md, elapsed)::ShiftedMarketData, t)
    return forward(h -> foreign_rate(md, h), elapsed, t)
end
short_rate((; md)::ShiftedMarketData) = short_rate(md)

# The ForwardDiff extension adds the methods for a real point.
const NO_BACKEND = "Load ForwardDiff.jl before you call `greeks`"
ad_derivative(_, _) = throw(ArgumentError(NO_BACKEND))
ad_gradient(_, _) = throw(ArgumentError(NO_BACKEND))

# Spot price shift of the central difference of gamma, as a fraction of the spot price.
const GAMMA_SHIFT = 0.01

# Each price reads the same random numbers. Thus the difference of two prices has no noise
# from different draws.
function same_draws((; num_paths, num_steps, rng)::MonteCarloEngine)
    return MonteCarloEngine(num_paths, num_steps, copy(rng))
end
same_draws(engine::PricingEngine) = engine

# Price after the time `dt`, with the shifts of the spot price, the volatility and the
# discount rate.
function shifted_price(engine, option, model, md, (ds, dσ, dt, dr))
    return price(same_draws(engine), with_expiry(option, option.t - dt), model,
                 ShiftedMarketData(md, ds, dσ, dt, dr))
end

# Gradient of the price with respect to the spot price, the volatility, the time that
# passes and the discount rate.
function price_gradient(engine, option, model, md)
    return ad_gradient(x -> shifted_price(engine, option, model, md, x), zeros(4))
end

function spot_delta(engine, option, model, md, ds)
    return ad_derivative(x -> shifted_price(engine, option, model, md, (x, 0, 0, 0)), ds)
end

function spot_gamma(engine::AnalyticEngine, option, model, md)
    return ad_derivative(ds -> spot_delta(engine, option, model, md, ds), zero(spot(md)))
end

# The second derivative of a piecewise linear price is zero, thus gamma is a difference.
function spot_gamma(engine::PricingEngine, option, model, md)
    h = GAMMA_SHIFT * spot(md)
    return (spot_delta(engine, option, model, md, h) -
            spot_delta(engine, option, model, md, -h)) / 2h
end

function greeks(engine::PricingEngine, option::Option, model::Model, md::AbstractMarketData)
    delta, vega, theta, rho = price_gradient(engine, option, model, md)
    gamma = spot_gamma(engine, option, model, md)
    value = price(same_draws(engine), option, model, md)
    return PricingResult(value, delta, gamma, vega, theta, rho)
end

end # module GreeksModule
