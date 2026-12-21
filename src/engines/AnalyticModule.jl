module AnalyticModule

using Distributions: cdf, Normal, pdf
using QuadGK: quadgk
using ..Engines
using ..Instruments
using ..MarketData
using ..Models: LognormalModel, growth_rate
using ..Payoffs
import ..Engines: price

"Number of integration panels on each side of the center. They must include the tails."
const PANELS_PER_SIDE = 12

"Relative tolerance of the numerical integration of a payoff."
const INTEGRAL_RTOL = 1e-10

"Maximum number of payoff evaluations in one numerical integration."
const MAX_EVALUATIONS = 10^5

"""
    expected_payoff(payoff, forward, deviation)

Return the mean of `payoff` for a lognormal price of the underlying at the expiry.

`forward` is the mean of the price. `deviation` is the standard deviation of the logarithm
of the price.

The method for a [`Payoff`](@ref) is a numerical integration. The other methods are closed
forms.
"""
function expected_payoff(payoff::Payoff, forward, deviation)
    (; k) = payoff
    center = log(forward / k) - deviation^2 / 2
    density(u) = pdf(Normal(), (u - center) / deviation) / deviation

    # `round` has a derivative of zero, thus the points do not move with the inputs. The
    # density alone gives the Greeks, and a jump of the payoff has no effect on them. One
    # point is at `k`, which helps the integration to find a narrow payoff near `k`.
    width = exp2(round(log2(deviation)))
    middle = round(center / width)
    points = ntuple(i -> width * (middle + i - PANELS_PER_SIDE - 1),
                    Val(2PANELS_PER_SIDE + 1))
    integral, _ = quadgk(u -> payoff(k * exp(u)) * density(u), points...;
                         rtol=INTEGRAL_RTOL, maxevals=MAX_EVALUATIONS)
    return integral
end

function expected_payoff((; k, cash, call)::CashOrNothingPayoff, forward, deviation)
    d2 = log(forward / k) / deviation - deviation / 2
    return cash * cdf(Normal(), call ? d2 : -d2)
end

function expected_payoff((; k, call)::AssetOrNothingPayoff, forward, deviation)
    d1 = log(forward / k) / deviation + deviation / 2
    return forward * cdf(Normal(), call ? d1 : -d1)
end

function expected_payoff((; k, call)::VanillaPayoff, forward, deviation)
    asset = expected_payoff(AssetOrNothingPayoff(k, call), forward, deviation)
    strike = expected_payoff(CashOrNothingPayoff(k, k, call), forward, deviation)
    return call ? asset - strike : strike - asset
end

function expected_payoff((; k, cap, call)::CappedPayoff, forward, deviation)
    vanilla = expected_payoff(VanillaPayoff(k, call), forward, deviation)
    cap_level = call ? k + cap : k - cap
    # The price cannot go below zero, thus a put does not get to this cap.
    cap_level > 0 || return vanilla
    return vanilla - expected_payoff(VanillaPayoff(cap_level, call), forward, deviation)
end

"""
Price a [`EuropeanOption`](@ref) or an [`FXOption`](@ref) under a [`LognormalModel`](@ref)
with the closed-form Black-Scholes-Merton formula. If the payoff has no closed form, the
method integrates the payoff.

The type of the payoff selects the method of
[`expected_payoff`](@ref FinancialDerivatives.AnalyticModule.expected_payoff).
"""
function price(::AnalyticEngine, option::Union{EuropeanOption,FXOption},
               model::LognormalModel, md::AbstractMarketData)
    (; t) = option
    forward = spot(md) * exp(growth_rate(model, md, t) * t)
    deviation = volatility(md, t) * √t
    return discount_factor(md, zero(t), t) *
           expected_payoff(option.payoff, forward, deviation)
end

end # module AnalyticModule
