module Payoffs

export Payoff, BinaryPayoff
export VanillaPayoff, CashOrNothingPayoff, AssetOrNothingPayoff
export CappedPayoff, CustomPayoff, FloatingStrikePayoff
export iscall, isput

"""
Abstract supertype for the payoffs. A payoff gives the amount that an option pays at exercise.

A payoff is a function of the price of the underlying so for a call `VanillaPayoff(90.0, true)(100.0)`
returns `10.0`. The option object uses the payoff to compute the price. For example, an
[`AsianOption`](@ref FinancialDerivatives.Instruments.AsianOption) uses a mean.

For a payoff from a function, use [`CustomPayoff`](@ref).

To add a payoff, define a subtype with the field `k` and a method `(p::MyPayoff)(x)`. If the
payoff has a jump, define a subtype of [`BinaryPayoff`](@ref) instead. The binomial tree, the
finite-difference grid and the least-squares Monte Carlo method read `k`, thus `k` must be a
price of the underlying.
These functions also use the payoff:

- [`expected_payoff`](@ref FinancialDerivatives.AnalyticModule.expected_payoff): the
  closed-form method calls it. The default is a numerical integration of the payoff.
- [`iscall`](@ref) and [`isput`](@ref): they read the field `call`. The engines do not call them.
"""
abstract type Payoff end

"Return `true` if the `Payoff` `p` is the payoff of a call option"
iscall(p::Payoff) = p.call

"Return `true` if the `Payoff` `p` is the payoff of a put option"
isput(p::Payoff) = !iscall(p)

"Return the amount that a vanilla option with the strike `k` pays for the price `x`."
intrinsic(x, k, call) = call ? max(x - k, 0) : max(k - x, 0)

"""
Payoff of a [vanilla option](https://en.wikipedia.org/wiki/Vanilla_option).

A call pays `max(x - k, 0)`, and a put pays `max(k - x, 0)`.

# Arguments
- `k`: strike price
- `call`: `true` if call, `false` if put
"""
struct VanillaPayoff{KT<:Real} <: Payoff
    k::KT
    call::Bool
end

((; k, call)::VanillaPayoff)(x) = intrinsic(x, k, call)

"""
Abstract supertype for the payoffs of the [binary options](https://en.wikipedia.org/wiki/Binary_option).

A call pays [`amount`](@ref FinancialDerivatives.Payoffs.amount) if `x > k`, and a put pays it
if `x < k`. Thus the payoff has a jump at the strike. The methods for the Greeks use the type
to find the payoffs with a jump.

For a European option on a binomial tree, use the
[`LeisenReimer`](@ref FinancialDerivatives.Engines.LeisenReimer) scheme. With the other
schemes, the jump gives an error of the price that can be more than 1 %.

To add a binary payoff, define a subtype with the fields `k` and `call`, and an `amount`
method.
"""
abstract type BinaryPayoff <: Payoff end

"""
    amount(payoff, x)

Return the amount that the [`BinaryPayoff`](@ref) `payoff` pays in the money for the price `x`.
"""
function amount end

function (p::BinaryPayoff)(x)
    paid = amount(p, x)
    return (iscall(p) ? x > p.k : x < p.k) ? paid : zero(paid)
end

"""
Payoff of a cash-or-nothing option. In the money, the option pays `cash`.

# Arguments
- `k`: strike price
- `cash`: amount that the option pays in the money
- `call`: `true` if call, `false` if put
"""
struct CashOrNothingPayoff{KT<:Real,CT<:Real} <: BinaryPayoff
    k::KT
    cash::CT
    call::Bool
end

amount((; cash)::CashOrNothingPayoff, _) = cash

"""
Payoff of an asset-or-nothing option. In the money, the option pays the price of the underlying.

# Arguments
- `k`: strike price
- `call`: `true` if call, `false` if put
"""
struct AssetOrNothingPayoff{KT<:Real} <: BinaryPayoff
    k::KT
    call::Bool
end

amount(::AssetOrNothingPayoff, x) = x

"""
Payoff of a vanilla option that pays no more than `cap`.

A call pays `min(max(x - k, 0), cap)`, and a put pays `min(max(k - x, 0), cap)`.

# Arguments
- `k`: strike price
- `cap`: maximum amount that the option pays, more than zero
- `call`: `true` if call, `false` if put
"""
struct CappedPayoff{KT<:Real,CT<:Real} <: Payoff
    k::KT
    cap::CT
    call::Bool

    function CappedPayoff(k::KT, cap::CT, call::Bool) where {KT<:Real,CT<:Real}
        cap > 0 || throw(ArgumentError("The cap must be positive, got $cap"))
        return new{KT,CT}(k, cap, call)
    end
end

((; k, cap, call)::CappedPayoff)(x) = min(intrinsic(x, k, call), cap)

"""
    CustomPayoff(f, k)

Payoff from the function `f` of the price of the underlying.

`CustomPayoff(x -> abs(x - 90.0), 90.0)` is the payoff of a straddle. `f` gets one price.
For an [`AsianOption`](@ref FinancialDerivatives.Instruments.AsianOption), that price is the
mean of the prices at the fixings.
"""
struct CustomPayoff{F,KT<:Real} <: Payoff
    "Function that returns the amount for the price of the underlying"
    f::F
    "Positive price of the underlying at which the amount changes, for example the strike"
    k::KT

    function CustomPayoff(f::F, k::KT) where {F,KT<:Real}
        k > 0 || throw(ArgumentError("The price `k` must be positive, got $k"))
        return new{F,KT}(f, k)
    end
end

((; f)::CustomPayoff)(x) = f(x)

"""
Payoff with a strike that the option reads from the path of the underlying.

The payoff has two arguments, the price `x` and the strike `k`. A call pays `max(x - k, 0)`,
and a put pays `max(k - x, 0)`. An
[`AsianOption`](@ref FinancialDerivatives.Instruments.AsianOption) with this payoff is an
average-strike option.

# Arguments
- `call`: `true` if call, `false` if put
"""
struct FloatingStrikePayoff <: Payoff
    call::Bool
end

((; call)::FloatingStrikePayoff)(x, k) = intrinsic(x, k, call)

"""
Return `true` if `payoff` is continuous and the strike is its only kink.

The default is `false`. The methods for the other payoffs are slower, but they accept a jump
and a kink at each level, for example at a cap.
"""
has_one_kink(::Payoff) = false
has_one_kink(::VanillaPayoff) = true

"""
Binary payoff `payoff` with a ramp in the place of the jump at the strike.

The ramp goes from `k * exp(-w)` to `k * exp(w)`. The payoff and its first derivative are
continuous. Thus automatic differentiation of a simulation gives the Greeks.
"""
struct SmoothedPayoff{P<:BinaryPayoff,W<:Real} <: Payoff
    payoff::P
    w::W
end

iscall((; payoff)::SmoothedPayoff) = iscall(payoff)

function ((; payoff, w)::SmoothedPayoff)(x)
    u = clamp(log(x / payoff.k) / w, -1, 1)
    z = iscall(payoff) ? u : -u
    # The ramp is the integral of a fourth-order kernel. The second moment of the kernel is
    # zero, thus the bias of the Greeks is of the order of `w^4`.
    ramp = 1 / 2 + 15 / 32 * (3z - 10z^3 / 3 + 7z^5 / 5)
    return amount(payoff, x) * ramp
end

"""
Return `payoff` with a ramp of the half-width `w` in the place of a jump.

`w` is a difference of the logarithm of the price. If `payoff` is not a
[`BinaryPayoff`](@ref), the function returns `payoff`.
"""
smoothed(payoff::Payoff, _) = payoff
smoothed(payoff::BinaryPayoff, w) = SmoothedPayoff(payoff, w)

end # module
