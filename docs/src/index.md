# FinancialDerivatives Overview

![A binomial tree grows from one point, turns into random price paths, and the path ends form a bell curve](assets/hero.webp)

```@docs
FinancialDerivatives
```

## Architecture

Select one type for each argument of [`price`](@ref) or [`simulate`](@ref). The explorer shows the method that multiple dispatch selects, the functions that the method calls, and the result. If the combination has no method, the explorer shows the function that is missing.

- Each lane holds the types and the functions of one argument.
- A dashed type does not work with the other selected types.
- An underlined type is the abstract type in the signature of the selected method.
- To see the methods of a function and the links to the source code, click the function.

```@example
Main.architecture_explorer() # hide
```

The documentation build runs each combination, thus the explorer always shows the current code.

## Contents

```@contents
Pages = [
  "getting_started.md",
  "api.md"
]
```
