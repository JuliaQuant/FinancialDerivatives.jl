module AnalyticModule

using Distributions: cdf, Normal
using ..Engines
using ..Instruments
using ..MarketData
using ..Models: LognormalModel, growth_rate
using ..Payoffs
import ..Engines: price

"""
    expected_payoff(payoff, forward, deviation)

Return the mean of `payoff` for a lognormal price of the underlying at the expiry.

`forward` is the mean of the price. `deviation` is the standard deviation of the logarithm
of the price.
"""
function expected_payoff end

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
with the closed-form Black-Scholes-Merton formula.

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
