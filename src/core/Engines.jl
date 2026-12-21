module Engines

using Random: default_rng

export PricingEngine
export AnalyticEngine, BinomialEngine, MonteCarloEngine, FiniteDifferenceEngine
export BinomialScheme
export CoxRossRubinstein, JarrowRudd, LeisenReimer, RendlemanBartterTree, Tian
export price, simulate
export PricingResult, greeks

"""
Abstract supertype for the numerical pricing methods: analytic, binomial tree, Monte Carlo, and finite difference.

Each subtype is a strategy of the Strategy pattern. A subtype holds the settings of its
numerical method, for example the number of tree steps.

To add an engine, define a subtype and the [`price`](@ref) methods that take the subtype
as the first argument.
"""
abstract type PricingEngine end

"Pricing engine for instruments with closed-form or semi-analytic solutions."
struct AnalyticEngine <: PricingEngine end

"""
Abstract supertype for the schemes of the [`BinomialEngine`](@ref).

A scheme sets the two moves of the tree and the probability of the up move. Each subtype
is a strategy of the Strategy pattern.

To add a scheme, define a subtype and a [`tree_parameters`](@ref) method for that subtype.
If the scheme needs a special number of steps, also define a [`tree_steps`](@ref) method.
"""
abstract type BinomialScheme end

"""
[Cox-Ross-Rubinstein binomial model (aka Binomial options pricing model)](https://en.wikipedia.org/wiki/Binomial_options_pricing_model).
"""
struct CoxRossRubinstein <: BinomialScheme end

"""
[Jarrow-Rudd model](http://simulations.lpsm.paris/binomial_trees/jr).
"""
struct JarrowRudd <: BinomialScheme end

"""
[Leisen-Reimer binomial model](http://www.goddardconsulting.ca/option-pricing-binomial-alts.html#lr).

The tree must have an odd number of steps. If `steps` is even, the tree has `steps + 1` steps.
"""
struct LeisenReimer <: BinomialScheme end

"""
Binomial tree of Rendleman and Bartter. The two moves have the same probability.

# References
- Rendleman, R. J., and Bartter, B. J. (1979). Two-state option pricing. *The Journal of
  Finance*, 34(5), 1093-1110.
  [doi:10.1111/j.1540-6261.1979.tb00058.x](https://doi.org/10.1111/j.1540-6261.1979.tb00058.x)
"""
struct RendlemanBartterTree <: BinomialScheme end

"""
[Tian binomial model](http://simulations.lpsm.paris/binomial_trees/tian).
"""
struct Tian <: BinomialScheme end

"""
    tree_parameters(scheme, m, w, x, steps) -> (u, d, p)

Return the up factor `u`, the down factor `d`, and the probability `p` of the up move for
one step of the tree.

The ratio `u / d` must not depend on `m`. If the ratio depends on `m`, the tree does not
recombine.

# Arguments
- `scheme`: the [`BinomialScheme`](@ref) of the tree.
- `m`: the growth factor of the underlying on the step, in the risk-neutral measure.
- `w`: the variance of the logarithm of the underlying on the step.
- `x`: the logarithm of the ratio of the forward value of the underlying at the last step
  to a reference level. A scheme can put the centre of the tree at this level. For an
  option, the engine uses the strike as the reference level.
- `steps`: the number of time steps in the tree.
"""
function tree_parameters end

"""
    tree_steps(scheme, steps)

Return the number of time steps in the tree of `scheme` for the engine setting `steps`.

The method for a [`BinomialScheme`](@ref) returns `steps`.
"""
function tree_steps end

"Pricing engine based on recombining binomial tree methods."
Base.@kwdef struct BinomialEngine{S<:BinomialScheme} <: PricingEngine
    "Number of time steps in the tree"
    steps::Int = 1000
    "Scheme that sets the moves of the tree and their probabilities"
    scheme::S = CoxRossRubinstein()

    function BinomialEngine{S}(steps, scheme) where {S<:BinomialScheme}
        steps > 0 || throw(ArgumentError("`steps` must be positive, got $steps"))
        return new{S}(steps, scheme)
    end
end

function BinomialEngine(steps, scheme::S) where {S<:BinomialScheme}
    return BinomialEngine{S}(steps, scheme)
end

"Pricing engine based on Monte Carlo simulation."
Base.@kwdef struct MonteCarloEngine{R} <: PricingEngine
    "Number of simulated paths"
    num_paths::Int = 10_000
    "Number of time steps per path"
    num_steps::Int = 1_000
    "Source of the random numbers"
    rng::R = default_rng()

    function MonteCarloEngine{R}(num_paths, num_steps, rng) where {R}
        num_paths > 0 ||
            throw(ArgumentError("`num_paths` must be positive, got $num_paths"))
        num_steps > 0 ||
            throw(ArgumentError("`num_steps` must be positive, got $num_steps"))
        return new{R}(num_paths, num_steps, rng)
    end
end

function MonteCarloEngine(num_paths, num_steps, rng::R) where {R}
    return MonteCarloEngine{R}(num_paths, num_steps, rng)
end

"""
Pricing engine based on finite-difference PDE methods.
"""
Base.@kwdef struct FiniteDifferenceEngine <: PricingEngine
    "Number of time steps"
    num_steps::Int = 200
    "Number of nodes for the spot price"
    num_nodes::Int = 401

    function FiniteDifferenceEngine(num_steps, num_nodes)
        num_steps > 0 ||
            throw(ArgumentError("`num_steps` must be positive, got $num_steps"))
        num_nodes > 2 ||
            throw(ArgumentError("`num_nodes` must be 3 or more, got $num_nodes"))
        return new(num_steps, num_nodes)
    end
end

"""
    price(engine, instrument, model, market_data) -> Real

Compute the fair value of `instrument` under `model` with `engine` and `market_data`.

This declaration has no methods. It is the abstract interface of the package (dependency
inversion). The model modules and the engine modules depend on this declaration and add
the methods.

Multiple dispatch selects the method from the types of the four arguments.
Each of these engines has one generic method for the subtypes of
[`LognormalModel`](@ref FinancialDerivatives.Models.LognormalModel):

- [`AnalyticEngine`](@ref)
- [`BinomialEngine`](@ref)
- [`FiniteDifferenceEngine`](@ref)
- [`MonteCarloEngine`](@ref)

There are also methods for special combinations:

- A closed-form formula of one model has one method for its combination of types.
- The [`MonteCarloEngine`](@ref) has a method for the path-dependent
  [`AsianOption`](@ref FinancialDerivatives.Instruments.AsianOption).

If a combination has no method, `price` throws a `MethodError`.
"""
function price end

"Price and Greeks of an option."
struct PricingResult{T<:Real}
    "Fair value of the option"
    price::T
    "Derivative of the price with respect to the spot price"
    delta::T
    "Second derivative of the price with respect to the spot price"
    gamma::T
    "Derivative of the price with respect to the volatility"
    vega::T
    "Derivative of the price with respect to the time that passes"
    theta::T
    "Derivative of the price with respect to the discount rate"
    rho::T
end

function PricingResult(price::Real, delta::Real, gamma::Real, vega::Real, theta::Real,
                       rho::Real)
    return PricingResult(promote(price, delta, gamma, vega, theta, rho)...)
end

function Base.show(io::IO, ::MIME"text/plain", result::PricingResult)
    print(io, typeof(result), ":")
    for name in fieldnames(PricingResult)
        print(io, "\n  ", rpad(name, 5), " = ", getfield(result, name))
    end
end

"""
    greeks(engine, instrument, model, market_data) -> PricingResult

Compute the price and the Greeks of `instrument` under `model` with `engine` and `market_data`.

`greeks` accepts the arguments that [`price`](@ref) accepts. Load ForwardDiff.jl before you
call `greeks`. If ForwardDiff.jl is not loaded, `greeks` throws `ArgumentError`.

Each Greek is the derivative with respect to one input:

- Delta and gamma: the spot price.
- Vega: the volatility of `market_data`. If `model` does not read that volatility, vega is
  `NaN`.
- Theta: the time that passes. The time to expiration decreases by the same time.
- Rho: the discount rate of `market_data`. For an FX option, this rate is the domestic rate.

Clarification of greek units:

- Vega is per 1.00 of volatility, not per 1 %. Divide vega by 100 to get it per 1 %.
- Rho is per 1.00 of rate, not per 1 %. Divide rho by 100 to get it per 1 %, and by 10 000
  to get it per basis point.
- Theta is per year of the day count of `instrument`. For Actual/365 Fixed, divide theta by
  365 to get it per day. For Business/252, divide theta by 252 to get it per business day.
  A negative theta means that the price decreases when time passes.

If a rate or a volatility is a function of the horizon, the shift of vega or of rho is the
same for each horizon. For theta, the forward rates and the forward volatility between two
dates do not change. If the rates and the volatility are constant, theta is minus the
derivative with respect to the time to expiration.

If a payoff has a jump or a cap, some Greeks come from a different method:

- For a European or an Asian option, the [`MonteCarloEngine`](@ref) uses a ramp in the place
  of a jump. The price does not use the ramp.
- For an American option, the Greeks are finite differences of the price. If the spot price is
  near the cap or the jump, gamma and theta are not accurate.
"""
function greeks end

"""
    simulate(engine, model, market_data, t) -> Matrix
    simulate(engine, model, market_data, times) -> Matrix

Simulate paths of the state of `model` from the time zero to the time `t`, in years.

Each column of the result is one path. The first row holds the initial state. The last row
holds the state at the time `t`.

If the last argument is a vector `times`, row `n` of the result holds the state at the time
`times[n]`. The first time must be zero.
"""
function simulate end

end # module
