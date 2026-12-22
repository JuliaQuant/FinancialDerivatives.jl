module FiniteDifferenceModule

using LinearAlgebra: Tridiagonal
using ..Engines
using ..Instruments
using ..MarketData
using ..Models: LognormalModel, log_growth, log_variance
using ..GreeksModule: Kinked, PriceFunction, Smooth
import ..Engines: greeks, price
import ..GreeksModule: first_order_greeks
import ..Instruments: payoff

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

"Return the [`SpotGrid`](@ref) of `option` for `engine`."
function SpotGrid((; num_nodes)::FiniteDifferenceEngine, option, model, md)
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

Base.length(grid::SpotGrid) = length(grid.offsets)

"Return the index of the middle node. At the time zero, this node is at the spot price."
spot_node(grid::SpotGrid) = length(grid) ÷ 2 + 1

"""
Interval of the spot price around a node of the grid.

The interval goes from `s * exp(-dx / 2)` to `s * exp(dx / 2)`. `payoff(option, cell)` returns
the mean payoff on the interval. If the strike is between two nodes, the payoff at the nodes
alone gives an error that changes with the position of the strike.
"""
struct Cell{S<:Real,D<:Real}
    "Spot price of the node"
    s::S
    "Width of the interval in the logarithm of the spot price"
    dx::D
end

# The docstring of `Cell` describes this method. A docstring here goes to the public page of
# `payoff`.
function payoff(option::Union{EuropeanOption,AmericanOption,FXOption}, (; s, dx)::Cell)
    # With fewer points, the error of vega increases when the strike is not on a node.
    n = 64
    shifts = [dx * (2i - 1 - n) / 2n for i in 1:n]
    # With these weights, the mean of the spot price on the cell is `s`.
    weights = exp.(-shifts ./ 2)
    return sum(w * payoff(option, s * exp(x)) for (w, x) in zip(weights, shifts)) /
           sum(weights)
end

"""
Return the time steps of `engine`, from the expiry `t` to zero.

Crank-Nicolson keeps the error of the kink of the payoff. Thus the first two steps are four
implicit half steps.
"""
function time_steps((; num_steps)::FiniteDifferenceEngine, t)
    times = range(zero(t), t; length=num_steps + 1)
    T = eltype(times)
    steps = @NamedTuple{t1::T, t2::T, θ::T}[]
    for j in num_steps:-1:1
        t1, t2 = times[j], times[j + 1]
        if j > num_steps - 2
            middle = (t1 + t2) / 2
            push!(steps, (; t1=middle, t2, θ=1), (; t1, t2=middle, θ=1))
        else
            push!(steps, (; t1, t2, θ=1 / 2))
        end
    end
    return steps
end

"""
Black-Scholes equation of an option on a [`SpotGrid`](@ref), with the time steps of the grid.

Each time step is a named tuple `(; t1, t2, θ)`. The step goes back from the time `t2` to the
time `t1`. `θ` is the weight of the time `t1` in the scheme: 1 for the implicit scheme, and
1/2 for the Crank-Nicolson scheme.
"""
struct GridProblem{O<:Option,M<:LognormalModel,D<:AbstractMarketData,G<:SpotGrid,S}
    "Option to price"
    option::O
    "Model of the underlying"
    model::M
    "Market data"
    md::D
    "Grid of the spot price"
    grid::G
    "Time steps, from the expiry to zero"
    steps::Vector{S}
end

"Return the [`GridProblem`](@ref) of `option` for `engine`, on the grid `grid`."
function GridProblem(engine::FiniteDifferenceEngine, option, model, md;
                     grid=SpotGrid(engine, option, model, md))
    return GridProblem(option, model, md, grid, time_steps(engine, option.t))
end

"Values of the option of a [`GridProblem`](@ref) at the nodes, from the expiry to zero."
struct GridSolution{P<:GridProblem,S<:Real,T<:Real}
    "Problem that the values solve"
    problem::P
    "Times in years, from the expiry to zero"
    times::Vector{S}
    "Values at the nodes: `values[j]` holds the values at the time `times[j]`"
    values::Vector{Vector{T}}
end

"Return the spot price of each node of the grid at the time `t`."
function node_prices((; grid, model, md)::GridProblem, t)
    forward = spot(md) * exp(log_growth(model, md, zero(t), t))
    return forward .* exp.(grid.offsets)
end

"Return the value of the option at each node of the grid at the expiry."
function expiry_values(problem::GridProblem)
    (; option, md, grid) = problem
    (; t) = option
    nodes = node_prices(problem, t)
    # The first element has the number type of all the inputs, for example a dual number.
    T = typeof(discount_factor(md, zero(t), t) * log_variance(md, zero(t), t) *
               payoff(option, first(nodes)))
    return T[payoff(option, Cell(s, grid.dx)) for s in nodes]
end

"""
Return `A` and `b` of the system `A * x = b` for the values `x` at the time `t1`.

`values` holds the values at the time `t2`. The system does not include the early exercise.
"""
function step_system(problem::GridProblem, values, (; t1, t2, θ))
    (; option, md, grid) = problem
    variance, decay = promote(log_variance(md, t1, t2), -log(discount_factor(md, t1, t2)))
    diffusion = variance / 2grid.dx^2
    # With this coefficient, the equation on the grid gives the exact forward price.
    convection = -diffusion * tanh(grid.dx / 2)

    # The first row and the last row keep the value of the edge.
    inner = length(values) - 2
    function matrix(weight)
        return Tridiagonal([fill(weight * (diffusion - convection), inner); 0],
                           [1; fill(1 - weight * (2diffusion + decay), inner); 1],
                           [0; fill(weight * (diffusion + convection), inner)])
    end
    b = matrix(1 - θ) * values
    # The value of an edge is the discounted payoff of its forward price.
    forwards = node_prices(problem, option.t)
    discount = discount_factor(md, t1, option.t)
    b[1] = discount * payoff(option, first(forwards))
    b[end] = discount * payoff(option, last(forwards))
    return matrix(-θ), b
end

"""
Rule that sets the nodes at which the holder exercises the option before the expiry.
"""
abstract type ExerciseRule end

"The holder exercises the option only at the expiry."
struct NoEarlyExercise <: ExerciseRule end

"The holder exercises the option at each node at which the exercise gives the largest value."
struct OptimalExercise <: ExerciseRule end

"""
The holder exercises the option at the exercise boundary of an earlier solution.

The boundary is optimal for the market data of that solution. Thus a small shift of the market
data has the same first-order effect on the price with this boundary and on the price with the
new optimal boundary.
"""
struct FixedBoundary{T<:Real} <: ExerciseRule
    "Value minus exercise value at each node, after each time step. Zero if the holder exercises"
    premiums::Vector{Vector{T}}
end

"Return the exercise boundary of `solution`."
function FixedBoundary((; problem, times, values)::GridSolution)
    return FixedBoundary([values[j] .-
                          payoff.(Ref(problem.option), node_prices(problem, times[j]))
                          for j in 2:length(times)])
end

"Return the [`ExerciseRule`](@ref) of `option`."
exercise_rule(option::Option) = isamerican(option) ? OptimalExercise() : NoEarlyExercise()

"Return the system `A * x = b` with the row `x = exercise` for each node in `exercised`."
function exercise_rows((; dl, d, du)::Tridiagonal, b, exercise, exercised)
    A = Tridiagonal(ifelse.(exercised[2:end], zero(eltype(dl)), dl),
                    ifelse.(exercised, one(eltype(d)), d),
                    ifelse.(exercised[1:(end - 1)], zero(eltype(du)), du))
    return A, ifelse.(exercised, exercise, b)
end

"""
    solve_step(rule, A, b, problem, j, values)

Solve the system `A * x = b` of the time step `j` of `problem`, with the exercise of `rule`.

`values` holds the values before the time step.
"""
solve_step(::NoEarlyExercise, A, b, _, _, _) = A \ b

"""
Solve `A * x = b` with the condition that `x` is not less than the exercise value.

The method is policy iteration. It finds the nodes at which the holder exercises, and these
nodes can be anywhere on the grid. `values` is the initial estimate of the solution.
"""
function solve_step(::OptimalExercise, A::Tridiagonal, b, problem, j, values)
    exercise = payoff.(Ref(problem.option), node_prices(problem, problem.steps[j].t1))
    x = values
    for _ in eachindex(x)
        exercised = A * x .- b .> x .- exercise
        previous = x
        # `ifelse` removes the rounding error of the linear solution at the exercised nodes.
        x = ifelse.(exercised, exercise, \(exercise_rows(A, b, exercise, exercised)...))
        # Rounding can change the nodes with a value of almost zero at each iteration. Thus
        # the method compares the values, not the nodes.
        scale = max.(abs.(x), abs(x[spot_node(problem.grid)]))
        all(abs.(x .- previous) .≤ 1e-12 .* scale) && break
    end
    return x
end

"""
Solve `A * x = b` with the exercise boundary of the rule.

The boundary is between two nodes. Near the boundary, the premium is a quadratic function of
the distance, and its derivative with respect to the market data is a linear function. Two
nodes give the position of the boundary. The first node after the boundary then gets the value
that makes the derivative zero at the boundary, not at the node.
"""
function solve_step((; premiums)::FixedBoundary, A::Tridiagonal, b, problem, j, _)
    premium = premiums[j]
    exercise = payoff.(Ref(problem.option), node_prices(problem, problem.steps[j].t1))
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

"""
Return the [`GridSolution`](@ref) of `problem`, from the payoff at the expiry to the time zero.

`rule` sets the early exercise. The default is the rule of the option.
"""
function solve(problem::GridProblem, rule::ExerciseRule=exercise_rule(problem.option))
    values = expiry_values(problem)
    history = [values]
    for (j, step) in enumerate(problem.steps)
        A, b = step_system(problem, values, step)
        values = solve_step(rule, A, b, problem, j, values)
        push!(history, values)
    end
    times = [problem.option.t; [step.t1 for step in problem.steps]]
    return GridSolution(problem, times, history)
end

"Return the value at the spot price at the time zero."
present_value((; problem, values)::GridSolution) = last(values)[spot_node(problem.grid)]

"Return delta and gamma from the values at the three nodes around the spot price."
function spot_derivatives((; problem, times, values)::GridSolution)
    nodes = spot_node(problem.grid) .+ (-1:1)
    s1, s2, s3 = node_prices(problem, last(times))[nodes]
    v1, v2, v3 = last(values)[nodes]
    left, right = (v2 - v1) / (s2 - s1), (v3 - v2) / (s3 - s2)
    delta = (left * (s3 - s2) + right * (s2 - s1)) / (s3 - s1)
    gamma = (right - left) / ((s3 - s1) / 2)
    return delta, gamma
end

"""
Return theta from the values at the spot node after the last two time steps.

The spot node moves with the forward price. Delta and gamma move its value to the spot price.
"""
function spot_theta((; problem, times, values)::GridSolution, delta, gamma)
    i = spot_node(problem.grid)
    s = node_prices(problem, last(times))[i]
    function slope(j)
        ds = node_prices(problem, times[j])[i] - s
        return (values[j][i] - delta * ds - gamma * ds^2 / 2 - last(values)[i]) / times[j]
    end
    j1, j2 = length(times) - 1, length(times) - 2
    return (slope(j1) * times[j2] - slope(j2) * times[j1]) / (times[j2] - times[j1])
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
    return present_value(solve(GridProblem(engine, option, model, md)))
end

"Engine that prices an American option with a [`FixedBoundary`](@ref) on a known grid."
struct FixedBoundaryEngine{G<:SpotGrid,T<:Real} <: PricingEngine
    "Engine that sets the time steps"
    engine::FiniteDifferenceEngine
    "Grid of the solution that gives the boundary"
    grid::G
    "Exercise boundary"
    boundary::FixedBoundary{T}
end

"Price an American option with the exercise boundary of the engine."
function price((; engine, grid, boundary)::FixedBoundaryEngine, option::Option,
               model::LognormalModel, md::AbstractMarketData)
    # At an exercised node, `solve_step` gives the value that the next node needs. That value
    # is not the exercise value.
    last(boundary.premiums)[spot_node(grid)] > 0 || return payoff(option, spot(md))
    return present_value(solve(GridProblem(engine, option, model, md; grid), boundary))
end

"""
Return delta, vega, theta and rho of an American option with a kink only at the strike.

The derivative of the price of the [`FiniteDifferenceEngine`](@ref) puts the exercise boundary
at a node. If the spot price is near the boundary, that error can be more than 25 % of vega.
"""
function first_order_greeks(::Kinked,
                            V::PriceFunction{FiniteDifferenceEngine,<:AmericanOption})
    (; engine, option, model, md) = V
    solution = solve(GridProblem(engine, option, model, md))
    fixed = FixedBoundaryEngine(engine, solution.problem.grid, FixedBoundary(solution))
    return first_order_greeks(Smooth(), PriceFunction(fixed, option, model, md))
end

function greeks(engine::FiniteDifferenceEngine, option::Option, model::LognormalModel,
                md::AbstractMarketData)
    solution = solve(GridProblem(engine, option, model, md))
    delta, gamma = spot_derivatives(solution)
    theta = spot_theta(solution, delta, gamma)
    (; vega, rho) = first_order_greeks(PriceFunction(engine, option, model, md))
    return PricingResult(present_value(solution), delta, gamma, vega, theta, rho)
end

end # module FiniteDifferenceModule
