# Data of the architecture explorer in the documentation.
# The loaded package supplies the types, the methods, the calls and the numbers, thus the
# explorer always shows the current code. `src/assets/architecture.js` draws the data.

using FinancialDerivatives
using FinancialDerivatives: AnalyticModule, BinomialTreeModule, MonteCarloModule
using InteractiveUtils: subtypes
using JSON: JSON
using Random: Xoshiro

const PACKAGE = FinancialDerivatives

# Code of one argument for each exported type. The explorer shows this code and runs it.
const EXAMPLES = (;
                  engine=[:(AnalyticEngine()),
                          :(BinomialEngine(; steps=12)),
                          :(MonteCarloEngine(; num_steps=30, rng=Xoshiro(1))),
                          :(FiniteDifferenceEngine())],
                  instrument=[:(EuropeanOption(100.0, 1.0, true)),
                              :(AmericanOption(100.0, 1.0, false)),
                              :(AsianOption(100.0, 1.0, true, (1:12) ./ 12)),
                              :(FXOption(100.0, 1.0, true))],
                  model=[:(BlackScholes()),
                         :(GarmanKohlhagen()),
                         :(HestonModel(; v=0.04, v̄=0.04, κ=2.0, σ=0.3, ρ=-0.7)),
                         :(Vasicek(; k=1.0, θ=0.05, σ=0.02)),
                         :(CoxIngersollRoss(; k=1.0, θ=0.05, σ=0.1)),
                         :(BlackKarasinski(; k=1.0, θ=0.05, σ=0.3)),
                         :(BrennanSchwartz(; k=1.0, θ=0.05, σ=0.3)),
                         :(RendlemanBartter(; θ=0.05, σ=0.2))],
                  market=[:(EquityMarketData(; spot_price=100.0, risk_free_rate=0.05,
                                             dividend_yield=0.02, volatility=0.2)),
                          :(FXMarketData(; spot_price=100.0, domestic_rate=0.05,
                                         foreign_rate=0.02, volatility=0.2)),
                          :(InterestRateMarketData(; short_rate=0.03))])

const ROOTS = (; engine=PricingEngine, instrument=FinancialInstrument,
               model=PACKAGE.Models.Model, market=PACKAGE.MarketData.AbstractMarketData)

const HORIZON = 1.0
const DRAWN_PATHS = 20

function concrete_types(T)
    return isabstracttype(T) ? mapreduce(concrete_types, vcat, subtypes(T); init=[]) : [T]
end

# The name of a type without its modules, for example `EuropeanOption{<:VanillaPayoff}`.
short(T) = T === Any ? "_" : "::" * replace(string(T), r"(\w+\.)+" => "")

function in_package(mod)
    return mod === PACKAGE || (parentmodule(mod) !== mod && in_package(parentmodule(mod)))
end
in_package(T::Type) = T isa DataType && in_package(parentmodule(T))

# Name of the function or of the callable object with the type `F`. A closure starts with `#`.
function function_name(F)
    F <: Function || return string(nameof(F))
    return isdefined(F, :instance) ? string(nameof(F.instance)) : "#"
end

# Slot of the call that owns the code of the function type `F`.
function slot(F)
    path = fullname(parentmodule(F))
    :MarketData in path && return "market"
    :Models in path && return "model"
    (:Instruments in path || :Payoffs in path) && return "instrument"
    return "engine"
end

# Type of the operand `x` of a statement in the inferred code `code`.
# The fields of the inferred code are internal to Julia, thus a new version can change them.
function operand_type(x, code)
    x isa Core.SSAValue && return operand_type_of(code.ssavaluetypes[x.id])
    x isa Core.SlotNumber && return operand_type_of(code.slottypes[x.id])
    x isa QuoteNode && return Core.Typeof(x.value)
    x isa GlobalRef && isdefined(x.mod, x.name) &&
        return Core.Typeof(getglobal(x.mod, x.name))
    return x isa Union{Expr,GlobalRef} ? Any : Core.Typeof(x)
end
operand_type_of(T) = T isa Core.Const ? Core.Typeof(T.val) : Core.Compiler.widenconst(T)

function carries_package_type(T)
    return T isa DataType && (in_package(T) || any(carries_package_type, T.parameters))
end

"""
Add to `calls` each call between two functions of the package that `signature` makes.

`signature` is the tuple type of a call, with the type of the function first. The function
reads the inferred code of the call, and does not run the call. It also goes through the
functions of other packages, because they can call a closure of this package.

A call is a tuple: the type of the caller, the type of the function, and the method. If no
method accepts the types, the method is `nothing`.
"""
function collect_calls!(calls, signature, caller=nothing, visited=Set())
    F, arguments... = signature.parameters
    named = in_package(F) && !startswith(function_name(F), "#")
    method = try
        which(signature)
    catch
        named && all(isconcretetype, arguments) && push!(calls, (caller, F, nothing))
        return calls
    end
    # A function that gets no type of the package is a detail of its caller.
    if named && any(T -> in_package(T) && !(T <: Function), signature.parameters)
        push!(calls, (caller, F, method))
        caller = F
    end
    (signature, caller) in visited && return calls
    push!(visited, (signature, caller))
    for (code, _) in Base.code_typed_by_type(signature; optimize=false),
        statement in code.code
        Meta.isexpr(statement, :(=)) && (statement = statement.args[2])
        Meta.isexpr(statement, :call) || continue
        types = Any[operand_type(x, code) for x in statement.args]
        if types[1] === typeof(Core._apply_iterate)
            all(T -> T <: Tuple, types[4:end]) || continue
            types = foldl((all, T) -> append!(all, T.parameters), types[4:end];
                          init=Any[types[3]])
        end
        types[1] isa DataType && !(types[1] <: Core.Builtin) || continue
        any(carries_package_type, types) || continue
        collect_calls!(calls, Tuple{types...}, caller, visited)
    end
    return calls
end

"""
Return the data of a picture of the calculation, or `nothing` if there is no picture.

The data comes from the functions that the engine calls, with the arguments of the call.
"""
picture(engine, option, model, md) = nothing

# The second derivative of the call price in the strike is the discounted density of the
# price at the expiry (Breeden and Litzenberger, 1978). It needs only `price`.
function picture(engine::AnalyticEngine, option, model, md)
    (; k, call) = option.payoff
    call_price(k) = price(engine, EuropeanOption(k, option.t, true), model, md)
    discount = discount_factor(md, 0.0, option.t)
    prices = 40.0:2.0:200.0
    density = [(call_price(x + 1) - 2call_price(x) + call_price(x - 1)) / discount
               for x in prices]
    return (; kind="density", x=prices, y=rounded(max.(density, 0)), strike=k, call,
            caption="Density of the price at the expiry, from the second derivative of " *
                    "price in the strike. The option pays in the bright region.")
end

function picture(engine::BinomialEngine, option, model, md)
    tree = BinomialTreeModule.build_tree(engine, option, model, md)
    levels = 0:length(tree.moves)
    prices = [[BinomialTreeModule.node_price(tree, j, i) for i in 0:j] for j in levels]
    values = [BinomialTreeModule.rollback(tree, option, j) for j in levels]
    exercised = [isamerican(option) .&& v .> 0 .&& v .== payoff.(Ref(option), x)
                 for (x, v) in zip(prices, values)]
    note = isamerican(option) ? " A ring marks an early exercise." : ""
    return (; kind="tree", x=rounded.(prices), y=rounded.(values), exercised,
            strike=option.payoff.k,
            caption="The tree of this call. The prices grow to the right, then the option " *
                    "values roll back to the first node." * note)
end

function picture(engine::MonteCarloEngine, option, model, md)
    times = simulated_times(engine, option)
    paths = simulate(engine, model, md, times)[:, 1:DRAWN_PATHS]
    pays = [exercise_value(option, path) > 0 for path in eachcol(paths)]
    note = isamerican(option) ? "The bright paths are in the money at the expiry." :
           "The bright paths pay at the expiry."
    return (; kind="paths", t=rounded(times), paths=rounded.(eachcol(paths)), pays,
            strike=option.payoff.k,
            caption="The first $DRAWN_PATHS of the $(engine.num_paths) paths of this call. " *
                    note)
end

function picture(engine::MonteCarloEngine, model, md)
    paths = simulate(engine, model, md, HORIZON)
    drawn = eachcol(paths)[1:DRAWN_PATHS]
    return (; kind="paths", t=rounded(range(0, HORIZON; length=size(paths, 1))),
            paths=rounded.(drawn), pays=trues(DRAWN_PATHS),
            caption="The first $DRAWN_PATHS of the $(engine.num_paths) paths of this call.")
end

# Times at which the Monte Carlo `price` of each option simulates the paths.
simulated_times(engine, option) = [0.0, option.t]
function simulated_times(engine, option::AmericanOption)
    return range(0, option.t; length=engine.num_steps + 1)
end
simulated_times(engine, option::AsianOption) = [0.0; option.fixings]

exercise_value(option, path) = payoff(option, path[end])
exercise_value(option::AsianOption, path) = payoff(option, path[2:end])

rounded(x) = round.(x; sigdigits=4)

"""
Return the data of the call `f(arguments...)`, or `nothing` if `f` has no method for it.

`functions`, `methods` and `pictures` collect the items of all the calls. The data holds the
positions of the items in these lists, because many calls share an item.
"""
function run_call(f, codes, (; functions, methods, pictures))
    arguments = map(eval, codes)
    f === simulate && (arguments = (arguments..., HORIZON))
    hasmethod(f, typeof.(arguments)) || return nothing

    calls = collect_calls!([], Tuple{typeof(f),typeof.(arguments)...})
    edges = unique((index!(functions, caller), index!(functions, F))
                   for (caller, F, _) in calls if caller !== nothing && caller !== F)
    used = unique(index!(methods, method) for (_, _, method) in calls if method !== nothing)
    data = (; edges, used)
    try
        result = f(arguments...)
        number = result isa Real ? round(result; digits=4) : join(size(result), " × ")
        # The call changed the state of the random numbers, thus the picture needs new arguments.
        drawing = index!(pictures, picture(map(eval, codes)...))
        return (; data..., result=number, picture=drawing)
    catch err
        err isa MethodError || rethrow()
        types = join(("::$(nameof(typeof(x)))" for x in err.args), ", ")
        return (; data..., missing=index!(functions, typeof(err.f)),
                error="$(err.f)($types)")
    end
end

# Position of `x` in `list`, from zero as in JavaScript. A new `x` goes to the end.
function index!(list, x)
    position = findfirst(==(x), list)
    return position === nothing ? length(push!(list, x)) - 1 : position - 1
end

function type_data(code)
    T = typeof(eval(code))
    return (; name=nameof(T), group=nameof(supertype(T)), code=string(code))
end

function explorer_data()
    for (root, codes) in zip(ROOTS, EXAMPLES), T in concrete_types(root)
        Base.isexported(PACKAGE, nameof(T)) || continue
        any(code -> eval(code) isa T, codes) ||
            error("Add an example of `$T` to `EXAMPLES` in docs/architecture.jl")
    end

    lists = (; functions=Any[typeof(price), typeof(simulate)], methods=Method[],
             pictures=[])
    verbs = (; price=(:engine, :instrument, :model, :market),
             simulate=(:engine, :model, :market))
    runs = map((; price, simulate), verbs) do f, slots
        codes = [EXAMPLES[slot] for slot in slots]
        keys = Iterators.product(eachindex.(codes)...)
        results = (join(key .- 1, ",") => run_call(f, getindex.(codes, key), lists)
                   for key in keys)
        return Dict(key => result for (key, result) in results if result !== nothing)
    end

    # The list of the methods of a function also shows the methods that the calls do not use.
    (; functions, methods, pictures) = lists
    function_data = map(functions) do F
        all_methods = F <: Function ? Base.methods(F.instance) :
                      filter(m -> m.name === nameof(F), methods)
        indices = [index!(methods, m) for m in all_methods if in_package(m.module)]
        return (; name=function_name(F), slot=slot(F), methods=indices)
    end
    method_data = map(methods) do m
        file = relpath(string(m.file), pkgdir(PACKAGE))
        types = map(short, Base.unwrap_unionall(m.sig).parameters[2:end])
        return (; types, file, line=m.line)
    end
    commit = readchomp(`git -C $(pkgdir(PACKAGE)) rev-parse HEAD`)
    return (; source="https://github.com/JuliaQuant/FinancialDerivatives.jl/blob/$commit/",
            types=map(codes -> type_data.(codes), EXAMPLES), verbs, runs,
            functions=function_data, methods=method_data, pictures)
end

"""
Return the architecture explorer as an HTML element with its data.
"""
function architecture_explorer()
    data = replace(JSON.json(explorer_data()), "</" => "<\\/")
    return HTML("""
                <div class="arch">
                <script type="application/json">$data</script>
                <noscript>The architecture explorer needs JavaScript.</noscript>
                </div>
                """)
end
