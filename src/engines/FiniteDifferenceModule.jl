module FiniteDifferenceModule

using LinearAlgebra: Tridiagonal
using Statistics: mean
using ..Engines
using ..Instruments
using ..MarketData
using ..Models: LognormalModel, log_growth, log_variance
using ..GreeksModule: PriceFunction, first_order_greeks
import ..Engines: greeks, price

"Uniform grid in the logarithm of the spot price. The middle node is the spot price."
struct SpotGrid{T<:Real}
    "Spot price of each node, from out of the money to in the money"
    nodes::Vector{T}
    "Step between the logarithms of two adjacent nodes. The step is negative for a put"
    dx::T
end

"Values of an option at the nodes of a [`SpotGrid`](@ref), for each time of the grid."
struct GridSolution{S<:AbstractVector{<:Real},T<:Real}
    "Times in years, from zero to the expiry"
    times::S
    "Values at the nodes: `values[j]` holds the values at the time `times[j]`"
    values::Vector{Vector{T}}
end

"Return the [`SpotGrid`](@ref) of `option`."
function build_grid((; num_nodes)::FiniteDifferenceEngine, option, model, md)
    (; k, t) = option
    s = spot(md)
    half = num_nodes ÷ 2
    # The grid holds the strike, the forward price and five standard deviations.
    width = 5 * √log_variance(md, zero(t), t) + abs(log(k / s)) +
            abs(log_growth(model, md, zero(t), t))
    # The Brennan-Schwartz algorithm needs the nodes in the money at the end of the grid.
    # Thus `dx` is negative for a put.
    dx = (iscall(option) ? width : -width) / half
    return SpotGrid([s * exp(i * dx) for i in (-half):half], dx)
end

"""
Return the mean payoff on the cell around the node `s`.

If the strike is between two nodes, the payoff at the nodes alone gives an error that
changes with the position of the strike.
"""
function cell_payoff(option, s, dx)
    # With fewer points, the error of vega increases when the strike is not on a node.
    n = 64
    return mean(payoff(option, s * exp(dx * (2i - 1 - n) / 2n)) for i in 1:n)
end

"""
Return the value of `option` at the time `t` for the spot price `s` of an edge of the grid.

The value is the discounted payoff of the forward price. If the option is American and its
exercise value is larger, the value is the exercise value.
"""
function edge_value(option, model, md, t, s)
    forward = s * exp(log_growth(model, md, t, option.t))
    value = discount_factor(md, t, option.t) * payoff(option, forward)
    return isamerican(option) ? max(value, payoff(option, s)) : value
end

"""
Solve `A * x = b` with the condition that `x` is not less than `exercise`.

The method is the Brennan-Schwartz algorithm. The nodes at which the holder exercises must be
the last nodes.
"""
function solve_american(A::Tridiagonal, b, exercise)
    (; dl, d, du) = A
    d, x = copy(d), copy(b)
    for i in 2:length(x)
        ratio = dl[i - 1] / d[i - 1]
        d[i] -= ratio * du[i - 1]
        x[i] -= ratio * x[i - 1]
    end
    x[end] = max(x[end] / d[end], exercise[end])
    for i in (length(x) - 1):-1:1
        x[i] = max((x[i] - du[i] * x[i + 1]) / d[i], exercise[i])
    end
    return x
end

"""
Return the values at the time `t1` from the `values` at the time `t2`.

`θ` is the weight of the time `t1` in the scheme: 1 for the implicit scheme, and 1/2 for the
Crank-Nicolson scheme.
"""
function step_back(values, (; nodes, dx)::SpotGrid, option, model, md, t1, t2, θ)
    variance = log_variance(md, t1, t2)
    diffusion = variance / 2dx^2
    convection = (log_growth(model, md, t1, t2) - variance / 2) / 2dx
    # Without this condition, the values can oscillate.
    abs(convection) ≤ diffusion ||
        throw(ArgumentError("The grid is too coarse for the growth of the underlying. " *
                            "Increase `num_nodes`, or examine the rates and the volatility."))
    decay = -log(discount_factor(md, t1, t2))

    # The first row and the last row keep the value of the edge.
    inner = length(values) - 2
    function matrix(weight)
        return Tridiagonal([fill(weight * (diffusion - convection), inner); 0],
                           [1; fill(1 - weight * (2diffusion + decay), inner); 1],
                           [0; fill(weight * (diffusion + convection), inner)])
    end
    b = matrix(1 - θ) * values
    b[1] = edge_value(option, model, md, t1, nodes[1])
    b[end] = edge_value(option, model, md, t1, nodes[end])

    A = matrix(-θ)
    return isamerican(option) ? solve_american(A, b, [payoff(option, s) for s in nodes]) :
           A \ b
end

"Return the [`GridSolution`](@ref) of `option`, from its payoff at the expiry."
function rollback((; num_steps)::FiniteDifferenceEngine, grid::SpotGrid, option, model, md)
    (; t) = option
    times = range(zero(t), t; length=num_steps + 1)
    values = [cell_payoff(option, s, grid.dx) for s in grid.nodes]
    history = [values]
    for j in num_steps:-1:1
        t1, t2 = times[j], times[j + 1]
        if j > num_steps - 2
            # Crank-Nicolson keeps the error of the kink of the payoff. Four implicit half
            # steps remove it.
            middle = (t1 + t2) / 2
            values = step_back(values, grid, option, model, md, middle, t2, 1)
            values = step_back(values, grid, option, model, md, t1, middle, 1)
        else
            values = step_back(values, grid, option, model, md, t1, t2, one(t2) / 2)
        end
        push!(history, values)
    end
    return GridSolution(times, reverse!(history))
end

"""
Price an option under a [`LognormalModel`](@ref) with finite differences.

The method accepts a [`EuropeanOption`](@ref), an [`AmericanOption`](@ref), and an
[`FXOption`](@ref). It solves the Black-Scholes equation on a uniform grid in the logarithm
of the spot price, from the expiry to the time zero. The first two time steps are implicit.
The other time steps use the Crank-Nicolson scheme.

If [`isamerican`](@ref) is `true` for the option, the Brennan-Schwartz algorithm applies the
early exercise at each time step.

The method reads the growth, the variance and the discount factor of each time step from the
market data.

# References
- Brennan, M. J., and Schwartz, E. S. (1977). The valuation of American put options. *The
  Journal of Finance*, 32(2), 449-462.
  [doi:10.1111/j.1540-6261.1977.tb03284.x](https://doi.org/10.1111/j.1540-6261.1977.tb03284.x)
- Giles, M. B., and Carter, R. (2006). Convergence analysis of Crank-Nicolson and Rannacher
  time-marching. *Journal of Computational Finance*, 9(4), 89-112.
  [doi:10.21314/JCF.2006.152](https://doi.org/10.21314/JCF.2006.152)
"""
function price(engine::FiniteDifferenceEngine, option::Option, model::LognormalModel,
               md::AbstractMarketData)
    grid = build_grid(engine, option, model, md)
    (; values) = rollback(engine, grid, option, model, md)
    return values[1][end ÷ 2 + 1]
end

function greeks(engine::FiniteDifferenceEngine, option::Option, model::LognormalModel,
                md::AbstractMarketData)
    engine.num_steps ≥ 2 ||
        throw(ArgumentError("The grid must have 2 time steps or more to compute theta"))
    grid = build_grid(engine, option, model, md)
    (; times, values) = rollback(engine, grid, option, model, md)
    middle = length(grid.nodes) ÷ 2 + 1
    s1, s2, s3 = grid.nodes[(middle - 1):(middle + 1)]
    v1, v2, v3 = values[1][(middle - 1):(middle + 1)]

    left, right = (v2 - v1) / (s2 - s1), (v3 - v2) / (s3 - s2)
    delta = (left * (s3 - s2) + right * (s2 - s1)) / (s3 - s1)
    gamma = (right - left) / ((s3 - s1) / 2)
    theta = (4 * values[2][middle] - values[3][middle] - 3v2) / times[3]

    (; vega, rho) = first_order_greeks(PriceFunction(engine, option, model, md))
    return PricingResult(v2, delta, gamma, vega, theta, rho)
end

end # module FiniteDifferenceModule
