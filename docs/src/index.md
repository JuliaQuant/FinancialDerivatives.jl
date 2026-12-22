# FinancialDerivatives Overview

![A binomial tree grows from one point, turns into random price paths, and the path ends form a bell curve](assets/hero.webp)

```@docs
FinancialDerivatives
```

## Architecture

The class diagram shows each type of the package in a box, in the frame of its module. A box lists the fields of the type and the functions that have a method for the type.

- A line with a hollow triangle goes from a subtype to its supertype.
- A line with a filled diamond goes from a field to the type of the field.
- An italic name is an abstract type. A dashed box is a type that the package does not export.
- Point to a type to see its relatives. Click a type to see its docstring, its methods, the links to the source code, and the types that its functions also take.

```@example
Main.architecture_explorer() # hide
```

The documentation build reads the types and the methods from the package, thus the diagram always shows the current code.

## Contents

```@contents
Pages = [
  "getting_started.md",
  "api.md"
]
```
