module FiniteDifferenceModule

using LinearAlgebra: Tridiagonal
using ..Engines
using ..Instruments
using ..MarketData
using ..Models: LognormalModel, log_growth, log_variance
using ..GreeksModule: Kinked, PriceFunction, Smooth
import ..Engines: greeks, price
import ..GreeksModule: first_order_greeks

"""
Uniform grid in the logarithm of the spot price. The grid moves with the forward price.

At each time, the middle node is the forward price from the time zero. Thus the growth of the
underlying is not in the equation on the grid, and it cannot make the values oscillate.
"""
struct SpotGrid{T<:Real}
    "Logarithm of the ratio of each node to the forward price"
    offsets::Vector{T}
    "Step between two adjacent offsets"
    dx::T
end

"Values of an option at the nodes of a [`SpotGrid`](@ref), from the expiry to the time zero."
struct GridSolution{S<:Real,T<:Real}
    "Times in years, from the expiry to zero"
    times::Vector{S}
    "Values at the nodes: `values[j]` holds the values at the time `times[j]`"
    values::Vector{Vector{T}}
end

"Return the [`SpotGrid`](@ref) of `option`."
function build_grid((; num_nodes)::FiniteDifferenceEngine, option, model, md)
    (; t) = option
    half = num_nodes ÷ 2
    reach = 5 * √log_variance(md, zero(t), t)
    reach > 0 || throw(ArgumentError("The variance of the underlying must be positive"))
    strike = log(option.payoff.k / spot(md)) - log_growth(model, md, zero(t), t)
    # The price almost never gets to a strike outside `reach`. Such a strike, for example
    # zero, must not make the grid too wide.
    dx = (reach + abs(clamp(strike, -reach, reach))) / half
    return SpotGrid([i * dx for i in (-half):half], dx)
end

"Return the spot price of each node of the grid at the time `t`."
function node_prices((; offsets)::SpotGrid, model, md, t)
    forward = spot(md) * exp(log_growth(model, md, zero(t), t))
    return forward .* exp.(offsets)
end

"Return the exercise value of `option` at each node of the grid at the time `t`."
function exercise_values(grid::SpotGrid, option, model, md, t)
    return [payoff(option, s) for s in node_prices(grid, model, md, t)]
end

"""
Return the mean payoff on the cell around the node `s`.

If the strike is between two nodes, the payoff at the nodes alone gives an error that
changes with the position of the strike.
"""
function cell_payoff(option, s, dx)
    # With fewer points, the error of vega increases when the strike is not on a node.
    n = 64
    shifts = [dx * (2i - 1 - n) / 2n for i in 1:n]
    # With these weights, the mean of the spot price on the cell is `s`.
    weights = exp.(-shifts ./ 2)
    return sum(w * payoff(option, s * exp(x)) for (w, x) in zip(weights, shifts)) /
           sum(weights)
end

"Return the value of `option` at each node of the grid at the expiry."
function expiry_values(grid::SpotGrid, option, model, md)
    (; t) = option
    nodes = node_prices(grid, model, md, t)
    # The first element has the number type of all the inputs, for example a dual number.
    T = typeof(discount_factor(md, zero(t), t) * log_variance(md, zero(t), t) *
               payoff(option, first(nodes)))
    return T[cell_payoff(option, s, grid.dx) for s in nodes]
end

"""
Return the steps `(t1, t2, θ)` of the grid, from the expiry `t` to zero.

`θ` is the weight of the time `t1` in the scheme: 1 for the implicit scheme, and 1/2 for the
Crank-Nicolson scheme.
"""
function time_steps((; num_steps)::FiniteDifferenceEngine, t)
    times = range(zero(t), t; length=num_steps + 1)
    steps = NTuple{3,eltype(times)}[]
    for j in num_steps:-1:1
        t1, t2 = times[j], times[j + 1]
        if j > num_steps - 2
            # Crank-Nicolson keeps the error of the kink of the payoff. Four implicit half
            # steps remove it.
            middle = (t1 + t2) / 2
            push!(steps, (middle, t2, 1), (t1, middle, 1))
        else
            push!(steps, (t1, t2, 1 / 2))
        end
    end
    return steps
end

"""
Return `A` and `b` of the system `A * x = b` for the values `x` at the time `t1`.

`values` holds the values at the time `t2`. The system does not include the early exercise.
"""
function step_system(values, grid::SpotGrid, option, model, md, (t1, t2, θ))
    (; dx) = grid
    variance, decay = promote(log_variance(md, t1, t2), -log(discount_factor(md, t1, t2)))
    diffusion = variance / 2dx^2
    # With this coefficient, the equation on the grid gives the exact forward price.
    convection = -diffusion * tanh(dx / 2)

    # The first row and the last row keep the value of the edge.
    inner = length(values) - 2
    function matrix(weight)
        return Tridiagonal([fill(weight * (diffusion - convection), inner); 0],
                           [1; fill(1 - weight * (2diffusion + decay), inner); 1],
                           [0; fill(weight * (diffusion + convection), inner)])
    end
    b = matrix(1 - θ) * values
    # The value of an edge is the discounted payoff of its forward price.
    forwards = node_prices(grid, model, md, option.t)
    discount = discount_factor(md, t1, option.t)
    b[1] = discount * payoff(option, first(forwards))
    b[end] = discount * payoff(option, last(forwards))
    return matrix(-θ), b
end

"Return the system `A * x = b` with the row `x = exercise` for each node in `exercised`."
function exercise_rows((; dl, d, du)::Tridiagonal, b, exercise, exercised)
    A = Tridiagonal(ifelse.(exercised[2:end], zero(eltype(dl)), dl),
                    ifelse.(exercised, one(eltype(d)), d),
                    ifelse.(exercised[1:(end - 1)], zero(eltype(du)), du))
    return A, ifelse.(exercised, exercise, b)
end

"""
Solve `A * x = b` with the condition that `x` is not less than `exercise`.

The method is policy iteration. It finds the nodes at which the holder exercises, and these
nodes can be anywhere on the grid. `x` is the initial estimate of the solution.
"""
function solve_american(A::Tridiagonal, b, exercise, x)
    for _ in eachindex(x)
        exercised = A * x .- b .> x .- exercise
        previous = x
        # The second `ifelse` removes the rounding error of the linear solution.
        x = ifelse.(exercised, exercise, \(exercise_rows(A, b, exercise, exercised)...))
        # Rounding can change the nodes with a value of almost zero at each iteration. Thus
        # the method compares the values, not the nodes.
        scale = max.(abs.(x), abs(x[end ÷ 2 + 1]))
        all(abs.(x .- previous) .≤ 1e-12 .* scale) && break
    end
    return x
end

"Return the [`GridSolution`](@ref) of `option`, from its payoff at the expiry."
function rollback(engine::FiniteDifferenceEngine, grid::SpotGrid, option, model, md)
    steps = time_steps(engine, option.t)
    values = expiry_values(grid, option, model, md)
    history = [values]
    for step in steps
        A, b = step_system(values, grid, option, model, md, step)
        values = if isamerican(option)
            exercise = exercise_values(grid, option, model, md, step[1])
            solve_american(A, b, exercise, values)
        else
            A \ b
        end
        push!(history, values)
    end
    return GridSolution([option.t; first.(steps)], history)
end

"""
Price an option under a [`LognormalModel`](@ref) with finite differences.

The method accepts a [`EuropeanOption`](@ref), an [`AmericanOption`](@ref), and an
[`FXOption`](@ref). It solves the Black-Scholes equation on a uniform grid in the logarithm
of the spot price, from the expiry to the time zero. The first two time steps are implicit.
The other time steps use the Crank-Nicolson scheme.

If [`isamerican`](@ref) is `true` for the option, policy iteration applies the early exercise
at each time step. If the payoff also has a jump, the holder exercises at the jump, which is
between two nodes. The error of the price can then be more than 1 %. To decrease the error,
increase `num_nodes`.

The method reads the growth, the variance and the discount factor of each time step from the
market data.

# References
- Reisinger, C., and Witte, J. H. (2012). On the use of policy iteration as an easy way of
  pricing American options. *SIAM Journal on Financial Mathematics*, 3(1), 459-478.
  [doi:10.1137/110823328](https://doi.org/10.1137/110823328)
- Giles, M. B., and Carter, R. (2006). Convergence analysis of Crank-Nicolson and Rannacher
  time-marching. *Journal of Computational Finance*, 9(4), 89-112.
  [doi:10.21314/JCF.2006.152](https://doi.org/10.21314/JCF.2006.152)
"""
function price(engine::FiniteDifferenceEngine, option::Option, model::LognormalModel,
               md::AbstractMarketData)
    grid = build_grid(engine, option, model, md)
    (; values) = rollback(engine, grid, option, model, md)
    return values[end][end ÷ 2 + 1]
end

"""
Engine that prices an American option with a known exercise boundary.

The boundary is optimal for the market data of `premiums`. Thus a small shift of the market
data has the same first-order effect on this price and on the price with the new boundary.
"""
struct FixedBoundaryEngine{G<:SpotGrid,T<:Real} <: PricingEngine
    "Engine that sets the time steps"
    engine::FiniteDifferenceEngine
    "Grid of the solution that gives the boundary"
    grid::G
    "Value minus exercise value at each node, after each time step. Zero if the holder exercises"
    premiums::Vector{Vector{T}}
end

"""
Solve `A * x = b` with the exercise boundary that `premium` gives.

The boundary is between two nodes. Near the boundary, the premium is a quadratic function of
the distance, and its derivative with respect to the market data is a linear function. Two
nodes give the position of the boundary. The first node after the boundary then gets the value
that makes the derivative zero at the boundary, not at the node.
"""
function solve_fixed_boundary(A::Tridiagonal, b, exercise, premium)
    A, b = exercise_rows(A, b, exercise, premium .≤ 0)
    for i in 3:(length(b) - 2), side in (-1, 1)
        near, far = premium[i + side], premium[i + 2side]
        premium[i] ≤ 0 < near || continue
        # The limits are the positions of the boundary at half a cell from the node.
        ratio = clamp(4near / far - 1, -1, 1 / 3)
        A[i, i + side] = -ratio
        b[i] -= ratio * (exercise[i + side] + near)
    end
    return A \ b
end

"Price an American option with the exercise boundary of the engine."
function price((; engine, grid, premiums)::FixedBoundaryEngine, option::Option,
               model::LognormalModel, md::AbstractMarketData)
    middle = length(grid.offsets) ÷ 2 + 1
    premiums[end][middle] > 0 || return payoff(option, spot(md))
    values = expiry_values(grid, option, model, md)
    for (step, premium) in zip(time_steps(engine, option.t), premiums)
        A, b = step_system(values, grid, option, model, md, step)
        exercise = exercise_values(grid, option, model, md, step[1])
        values = solve_fixed_boundary(A, b, exercise, premium)
    end
    return values[middle]
end

"""
Return delta, vega, theta and rho of an American option with a kink only at the strike.

The derivative of the price of the [`FiniteDifferenceEngine`](@ref) puts the exercise boundary
at a node. If the spot price is near the boundary, that error can be more than 25 % of vega.
"""
function first_order_greeks(::Kinked,
                            V::PriceFunction{FiniteDifferenceEngine,<:AmericanOption})
    (; engine, option, model, md) = V
    grid = build_grid(engine, option, model, md)
    (; times, values) = rollback(engine, grid, option, model, md)
    premiums = [values[j] .- exercise_values(grid, option, model, md, times[j])
                for j in 2:length(times)]
    fixed = FixedBoundaryEngine(engine, grid, premiums)
    return first_order_greeks(Smooth(), PriceFunction(fixed, option, model, md))
end

function greeks(engine::FiniteDifferenceEngine, option::Option, model::LognormalModel,
                md::AbstractMarketData)
    grid = build_grid(engine, option, model, md)
    (; times, values) = rollback(engine, grid, option, model, md)
    middle = length(grid.offsets) ÷ 2 + 1
    s1, s2, s3 = node_prices(grid, model, md, times[end])[(middle - 1):(middle + 1)]
    v1, v2, v3 = values[end][(middle - 1):(middle + 1)]

    left, right = (v2 - v1) / (s2 - s1), (v3 - v2) / (s3 - s2)
    delta = (left * (s3 - s2) + right * (s2 - s1)) / (s3 - s1)
    gamma = (right - left) / ((s3 - s1) / 2)

    # The middle node moves with the forward price. Delta and gamma move its value to the
    # spot price.
    function slope(j)
        ds = node_prices(grid, model, md, times[j])[middle] - s2
        return (values[j][middle] - delta * ds - gamma * ds^2 / 2 - v2) / times[j]
    end
    t1, t2 = times[end - 1], times[end - 2]
    theta = (slope(length(times) - 1) * t2 - slope(length(times) - 2) * t1) / (t2 - t1)

    (; vega, rho) = first_order_greeks(PriceFunction(engine, option, model, md))
    return PricingResult(v2, delta, gamma, vega, theta, rho)
end

end # module FiniteDifferenceModule
