using Documenter
using FinancialDerivatives

include("architecture.jl")

DocMeta.setdocmeta!(FinancialDerivatives, :DocTestSetup, :(using FinancialDerivatives);
                    recursive=true)

makedocs(; sitename="FinancialDerivatives.jl",
         clean=true, doctest=false, linkcheck=false,
         format=Documenter.HTML(;
                                prettyurls=get(ENV, "CI", "false") == "true",
                                canonical="https://JuliaQuant.github.io/FinancialDerivatives.jl",
                                assets=["assets/architecture.css",
                                        "assets/architecture.js"],
                                # The explorer puts its data in the page.
                                example_size_threshold=100 * 2^10),
         pages=["index.md",
                "getting_started.md",
                "api.md"])

deploydocs(; repo="github.com/JuliaQuant/FinancialDerivatives.jl.git", push_preview=true)
