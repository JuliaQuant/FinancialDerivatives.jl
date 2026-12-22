# Data of the class explorer in the documentation.
# The loaded package supplies the types, the fields and the methods, thus the explorer
# always shows the current code. `src/assets/architecture.js` draws the data.

using FinancialDerivatives
using JSON: JSON

const PACKAGE = FinancialDerivatives

"Rows of submodules in the diagram. `architecture.css` gives each submodule a color."
const LAYOUT = [[:Engines, :Instruments, :Payoffs], [:GreeksModule, :Models, :MarketData]]

"Return the values of the type `kind` that `mod` defines. A generated name starts with `#`."
function definitions(mod, kind)
    found = Any[]
    for name in names(mod; all=true)
        isdefined(mod, name) && !startswith(string(name), '#') || continue
        value = getfield(mod, name)
        value isa kind && parentmodule(value) === mod && nameof(value) === name &&
            push!(found, value)
    end
    return found
end

"Return `mod` and each module in `mod`, at each depth."
function submodules(mod)
    children = filter(child -> child !== mod, definitions(mod, Module))
    return [mod; mapreduce(submodules, vcat, children; init=Module[])]
end

"Return true if `mod` is the package or a module in the package."
function in_package(mod::Module)
    return mod === PACKAGE || (parentmodule(mod) !== mod && in_package(parentmodule(mod)))
end

"Return the name of the submodule of the package, at the first depth, that contains `T`."
function namespace(T)
    mod = parentmodule(T)
    while parentmodule(mod) !== PACKAGE
        mod = parentmodule(mod)
    end
    return nameof(mod)
end

"Return the positions in `types`, from zero, of the types of the package that `T` contains."
function package_types(T, types)
    T isa TypeVar && return package_types(T.ub, types)
    T isa UnionAll && return package_types(Base.unwrap_unionall(T), types)
    T isa Union && return union(package_types(T.a, types), package_types(T.b, types))
    T isa Core.TypeofVararg && return isdefined(T, :T) ? package_types(T.T, types) : Int[]
    T isa DataType || return Int[]
    position = findfirst(==(Base.typename(T).wrapper), types)
    # A type parameter can also hold a type of the package, for example `Vector{Payoff}`.
    inner = mapreduce(P -> package_types(P, types), union, T.parameters; init=Int[])
    return position === nothing ? inner : union([position - 1], inner)
end

"Return the name of the type `T` without the names of its modules."
short(T) = replace(string(T), r"(\w+\.)+" => "")

"Return the label of the type `T` in a box. The bound of a type parameter replaces it."
label(T) = T isa TypeVar ? (T.ub === Any ? string(T.name) : label(T.ub)) : short(T)

"Return the parameters of the type `T` as text, for example `{S<:BinomialScheme}`."
function parameters(T)
    variables = TypeVar[]
    while T isa UnionAll
        push!(variables, T.var)
        T = T.body
    end
    isempty(variables) && return ""
    return "{" * join(map(short, variables), ", ") * "}"
end

"Return the docstring of the type `T`, or `nothing` if `T` has no docstring."
function docstring(T)
    mod = parentmodule(T)
    entry = get(Docs.meta(mod), Docs.Binding(mod, nameof(T)), nothing)
    entry === nothing && return nothing
    return get(entry.docs, Union{}, first(values(entry.docs)))
end

"""
Return the paragraphs of the markdown `text`, without the code blocks and the headings.

Each item of a list is a paragraph.
"""
function paragraphs(text)
    found, lines, fenced = String[], String[], false
    for line in split(text, '\n')
        fence = startswith(lstrip(line), "```")
        fence && (fenced = !fenced)
        prose = !fenced && !fence && !isempty(strip(line)) && !startswith(line, "    ") &&
                !startswith(line, '#')
        item = prose && occursin(r"^\s*([-*+]|\d+\.)\s", line)
        if !isempty(lines) && (!prose || item)
            push!(found, join(lines, ' '))
            empty!(lines)
        end
        prose && push!(lines, strip(line))
    end
    isempty(lines) || push!(found, join(lines, ' '))
    return found
end

"Return the names that the `@docs` blocks of the API page document."
function documented_names()
    found, inside = Set{String}(), false
    for line in eachline(joinpath(@__DIR__, "src", "api.md"))
        if startswith(line, "```")
            inside = startswith(line, "```@docs")
        elseif inside
            push!(found, last(split(strip(line), '.')))
        end
    end
    return found
end

"Return the methods that the package defines, also on the functions of other modules."
function package_methods(types)
    # With a set of the functions, Julia compiles `hash` for each type of function. That
    # takes minutes, thus the loop keeps the copies of a method and removes them at the end.
    found = Method[]
    modules = [Base.loaded_modules_array(); submodules(PACKAGE)]
    for mod in modules, name in names(mod; all=true)
        isdefined(mod, name) && !Base.isdeprecated(mod, name) || continue
        startswith(string(name), '#') && continue
        f = getfield(mod, name)
        f isa Function && f !== Core.kwcall || continue
        for m in methods(f)
            in_package(m.module) && push!(found, m)
        end
    end
    # A callable object of the package has no name, thus the loop does not find its methods.
    world = Base.get_world_counter()
    for T in types
        matches = Base._methods_by_ftype(Tuple{T,Vararg{Any}}, -1, world)
        for match in something(matches, [])
            in_package(match.method.module) && push!(found, match.method)
        end
    end
    return unique(found)
end

"Return the text of one argument of a method, for example `engine::AnalyticEngine`."
function argument(name, T)
    text = startswith(string(name), '#') ? "" : string(name)
    T === Any || T isa TypeVar && T.ub === Any || (text *= "::" * label(T))
    return isempty(text) ? "_" : text
end

"Return the source file of the package that contains `path`, relative to the package."
source_file(path) = relpath(string(path), pkgdir(PACKAGE))

"Return the data of the method `m` for the explorer."
function method_data(m, types)
    F, arguments... = Base.unwrap_unionall(m.sig).parameters
    names = Base.method_argnames(m)
    texts = [argument(name, T) for (name, T) in zip(names[2:end], arguments)]
    refs = [package_types(T, types) for T in arguments]
    if F <: Function
        f = F.instance
        owner = parentmodule(f)
        name = in_package(owner) ? string(nameof(f)) : "$(nameof(owner)).$(nameof(f))"
        public = !in_package(owner) || Base.isexported(PACKAGE, nameof(f))
        return (; name, public, arguments=texts, refs, self=nothing,
                file=source_file(m.file), line=m.line)
    end
    self = findfirst(==(Base.typename(F).wrapper), types)
    name = "(" * argument(names[1], types[self]) * ")"
    return (; name, public=Base.isexported(PACKAGE, nameof(types[self])),
            arguments=texts, refs, self=self - 1, file=source_file(m.file), line=m.line)
end

"Return the data of the type `T` for the explorer."
function type_data(T, types, order, documented)
    body = Base.unwrap_unionall(T)
    doc = docstring(T)
    field_docs = doc === nothing ? Dict() : get(doc.data, :fields, Dict())
    fields = isabstracttype(body) ? [] :
             [(; name=string(name), type=label(F), exact=short(F),
               refs=package_types(F, types), doc=get(field_docs, name, ""))
              for (name, F) in zip(fieldnames(body), fieldtypes(body))]
    parent = findfirst(==(Base.typename(supertype(body)).wrapper), types)
    anchor = "$(parentmodule(T)).$(nameof(T))"
    kind = isabstracttype(body) ? "abstract type" :
           ismutabletype(body) ? "mutable struct" :
           isprimitivetype(body) ? "primitive type" : "struct"
    return (; name=nameof(T), namespace=findfirst(==(namespace(T)), order) - 1,
            parameters=parameters(T), kind, public=Base.isexported(PACKAGE, nameof(T)),
            module_name=string(parentmodule(T)),
            supertype=parent === nothing ? nothing : parent - 1,
            supertype_name=short(supertype(body)),
            doc=doc === nothing ? [] : paragraphs(join(string.(doc.text))),
            file=doc === nothing ? nothing : source_file(doc.data[:path]),
            line=doc === nothing ? nothing : doc.data[:linenumber],
            api=string(nameof(T)) in documented ? anchor : nothing, fields)
end

"Return the data of the class explorer: the types, the methods and the layout."
function explorer_data()
    types = mapreduce(mod -> definitions(mod, Union{DataType,UnionAll}), vcat,
                      submodules(PACKAGE))
    order = reduce(vcat, LAYOUT)
    for name in unique(namespace.(types))
        name in order ||
            error("Add the submodule `$name` to `LAYOUT` in docs/architecture.jl, " *
                  "and give it a color in docs/src/assets/architecture.css.")
    end
    for name in order
        name in namespace.(types) ||
            error("Remove the submodule `$name` from `LAYOUT` in docs/architecture.jl.")
    end
    documented = documented_names()
    commit = readchomp(`git -C $(pkgdir(PACKAGE)) rev-parse HEAD`)
    return (; source="https://github.com/JuliaQuant/FinancialDerivatives.jl/blob/$commit/",
            # The local build has no pretty URLs, as in `make.jl`.
            api=get(ENV, "CI", "false") == "true" ? "api/" : "api.html",
            namespaces=order,
            layout=[[findfirst(==(name), order) - 1 for name in row] for row in LAYOUT],
            types=[type_data(T, types, order, documented) for T in types],
            methods=[method_data(m, types) for m in package_methods(types)])
end

"""
Return the class explorer as an HTML element with its data.
"""
function architecture_explorer()
    data = replace(JSON.json(explorer_data()), "</" => "<\\/")
    return HTML("""
                <div class="arch">
                <script type="application/json">$data</script>
                <noscript>The class explorer needs JavaScript.</noscript>
                </div>
                """)
end
