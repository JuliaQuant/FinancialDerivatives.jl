module Instruments

using Dates
using Statistics: mean
using ..Payoffs
import ..MarketData: roll
import ..Payoffs: iscall, isput, smoothed

export FinancialInstrument
export Derivative, Forward, Future, Option, Swap, Swaption
export EuropeanOption, AmericanOption, AsianOption, FXOption
export DayCount, Actual365Fixed, Business252
export iscall, isput, isamerican, payoff

"Abstract supertype for all financial instruments. Subtypes define contract terms only (payoff, expiry). Market observables belong in an [`AbstractMarketData`](@ref FinancialDerivatives.MarketData.AbstractMarketData) subtype."
abstract type FinancialInstrument end

"""
Abstract type for [derivative contract](https://en.wikipedia.org/wiki/Derivative_(finance)).
"""
abstract type Derivative <: FinancialInstrument end

"""
Abstract type for [forward contract](https://en.wikipedia.org/wiki/Forward_contract).
"""
abstract type Forward <: Derivative end

"""
Abstract type for [futures contract](https://en.wikipedia.org/wiki/Futures_contract).
"""
abstract type Future <: Derivative end

"""
Abstract type for [option](https://en.wikipedia.org/wiki/Option_(finance)).
"""
abstract type Option <: Derivative end

"Return `true` if the `Option` `o` is a put option"
isput(o::Option) = !iscall(o)

"Return `true` if the `Option` `o` is a call option"
iscall(o::Option) = iscall(o.payoff)

"""
Abstract type for [swap](https://en.wikipedia.org/wiki/Swap_(finance)).
"""
abstract type Swap <: Derivative end

"""
Abstract type for [swaption](https://en.wikipedia.org/wiki/Swaption).
"""
abstract type Swaption <: Derivative end

"Abstract supertype for the day count conventions. A day count converts an issue date and an expiry date to a time in years."
abstract type DayCount end

"Actual/365 Fixed day count: the number of calendar days between the two dates, divided by 365."
struct Actual365Fixed <: DayCount end

"""
    Business252(calendar)

Business/252 day count: the number of business days of `calendar` between the two dates, divided by 252.

If the issue date is a business day, the count includes it. The count does not include the expiry date.
`calendar` is a `HolidayCalendar` of [BusinessDays.jl](https://github.com/JuliaFinance/BusinessDays.jl), or its name as a `Symbol`, for example `:USNYSE`.
Load BusinessDays.jl before you use this day count.

The market data must use the same time basis as the instrument.
Each rate must be continuously compounded over a year of 252 business days.
The volatility must be annualized over 252 business days.
"""
struct Business252{C} <: DayCount
    calendar::C
end

"""
Return the number of business days of `calendar` from `t0` to `t1`.

The package extension for BusinessDays.jl adds the methods for its calendars.
"""
function business_days(calendar, ::Date, ::Date)
    return throw(ArgumentError("No business day count for a calendar of type $(typeof(calendar)). " *
                               "Load BusinessDays.jl and use a `HolidayCalendar` or its `Symbol` name."))
end

"""
Return the time in years from the issue date `t0` to the expiry date `t1`, with the day count `daycount`.

If `t1` is not after `t0`, or if the time is zero, the function throws `ArgumentError`.
"""
function time_to_expiration(t0::Date, t1::Date, ::Actual365Fixed=Actual365Fixed())
    t1 > t0 || throw(ArgumentError("Expiry date $t1 must be greater than issue date $t0"))
    return Dates.value(t1 - t0) / 365
end

function time_to_expiration(t0::Date, t1::Date, daycount::Business252)
    t1 > t0 || throw(ArgumentError("Expiry date $t1 must be greater than issue date $t0"))
    n = business_days(daycount.calendar, t0, t1)
    # A zero time makes the volatility term of each engine zero or undefined.
    n > 0 || throw(ArgumentError("No business day from $t0 to $t1"))
    return n / 252
end

"""
[American option](https://en.wikipedia.org/wiki/Option_style#American_and_European_options).

`AmericanOption(k, t, call)` has a [`VanillaPayoff`](@ref).

# Arguments
- `payoff`: [`Payoff`](@ref) of the price of the underlying at exercise
- `t`: time to expiration
"""
struct AmericanOption{P<:Payoff,TT<:Real} <: Option
    payoff::P
    t::TT
end

AmericanOption(k::Real, t::Real, call::Bool) = AmericanOption(VanillaPayoff(k, call), t)

"Construct [`AmericanOption`](@ref) with issue `t0` and expiry `t1` `Date`s. The day count `daycount` converts the two dates to the time `t`."
function AmericanOption(payoff::Payoff; t0::Date, t1::Date,
                        daycount::DayCount=Actual365Fixed())
    return AmericanOption(payoff, time_to_expiration(t0, t1, daycount))
end
function AmericanOption(; k::Real, call::Bool, dates...)
    return AmericanOption(VanillaPayoff(k, call); dates...)
end

"""
[Asian option](https://en.wikipedia.org/wiki/Option_style#Asian_option).

The type of the payoff selects the use of the arithmetic mean of the prices at the fixings:

- Average-price option: the mean is the price in the payoff.
  `AsianOption(k, t, call, fixings)` has a [`VanillaPayoff`](@ref).
- Average-strike option: the mean is the strike in a [`FloatingStrikePayoff`](@ref). The
  price in the payoff is the price at the expiry.

# Arguments
- `payoff`: [`Payoff`](@ref) of the option
- `t`: time to expiration
- `fixings`: increasing times, after zero and not after `t`, at which the price of the underlying goes into the mean
"""
struct AsianOption{P<:Payoff,TT<:Real,FT<:AbstractVector{<:Real}} <: Option
    payoff::P
    t::TT
    fixings::FT

    function AsianOption(payoff::P, t::TT,
                         fixings::FT) where {P<:Payoff,TT<:Real,FT<:AbstractVector{<:Real}}
        valid = !isempty(fixings) && issorted(fixings) && allunique(fixings) &&
                0 < first(fixings) && last(fixings) <= t
        valid || throw(ArgumentError("The fixings must increase, and each fixing must be " *
                                     "after zero and not after the expiry $t"))
        return new{P,TT,FT}(payoff, t, fixings)
    end
end

function AsianOption(k::Real, t::Real, call::Bool, fixings::AbstractVector{<:Real})
    return AsianOption(VanillaPayoff(k, call), t, fixings)
end

"""
Construct [`AsianOption`](@ref) with issue `t0` and expiry `t1` `Date`s, and the `Date`s `fixing_dates`. The day count `daycount` converts each date to a time.

By default, the fixing dates are all the days from the day after `t0` to `t1`.
"""
function AsianOption(payoff::Payoff; t0::Date, t1::Date,
                     daycount::DayCount=Actual365Fixed(),
                     fixing_dates=(t0 + Day(1)):Day(1):t1)
    t = time_to_expiration(t0, t1, daycount)
    fixings = [time_to_expiration(t0, d, daycount) for d in fixing_dates]
    return AsianOption(payoff, t, fixings)
end
AsianOption(; k::Real, call::Bool, dates...) = AsianOption(VanillaPayoff(k, call); dates...)

"""
[European option](https://en.wikipedia.org/wiki/Option_style#American_and_European_options).

`EuropeanOption(k, t, call)` has a [`VanillaPayoff`](@ref).

# Arguments
- `payoff`: [`Payoff`](@ref) of the price of the underlying at exercise
- `t`: time to expiration
"""
struct EuropeanOption{P<:Payoff,TT<:Real} <: Option
    payoff::P
    t::TT
end

EuropeanOption(k::Real, t::Real, call::Bool) = EuropeanOption(VanillaPayoff(k, call), t)

"Construct [`EuropeanOption`](@ref) with issue `t0` and expiry `t1` `Date`s. The day count `daycount` converts the two dates to the time `t`."
function EuropeanOption(payoff::Payoff; t0::Date, t1::Date,
                        daycount::DayCount=Actual365Fixed())
    return EuropeanOption(payoff, time_to_expiration(t0, t1, daycount))
end
function EuropeanOption(; k::Real, call::Bool, dates...)
    return EuropeanOption(VanillaPayoff(k, call); dates...)
end

"""
[Foreign exchange option](https://en.wikipedia.org/wiki/Foreign_exchange_option).

`FXOption(k, t, call)` has a [`VanillaPayoff`](@ref).

# Arguments
- `payoff`: [`Payoff`](@ref) of the price of the underlying at exercise
- `t`: time to expiration
"""
struct FXOption{P<:Payoff,TT<:Real} <: Option
    payoff::P
    t::TT
end

FXOption(k::Real, t::Real, call::Bool) = FXOption(VanillaPayoff(k, call), t)

"Construct [`FXOption`](@ref) with issue `t0` and expiry `t1` `Date`s. The day count `daycount` converts the two dates to the time `t`."
function FXOption(payoff::Payoff; t0::Date, t1::Date, daycount::DayCount=Actual365Fixed())
    return FXOption(payoff, time_to_expiration(t0, t1, daycount))
end
FXOption(; k::Real, call::Bool, dates...) = FXOption(VanillaPayoff(k, call); dates...)

"""
Return the amount that `option` pays at exercise for the price `s` of the underlying.
"""
payoff(option::Union{EuropeanOption,AmericanOption,FXOption}, s) = option.payoff(s)

"""
Return the amount that `option` pays at the expiry for the prices `path` of the underlying.

`path` holds the price at each time of [`observation_times`](@ref FinancialDerivatives.Instruments.observation_times).
"""
payoff(option::AsianOption, path::AbstractVector) = option.payoff(mean(path))

function payoff(option::AsianOption{<:FloatingStrikePayoff}, path::AbstractVector)
    strike = mean(@view path[1:length(option.fixings)])
    return option.payoff(last(path), strike)
end

"""
Return the times at which the payoff of `option` reads the price of the underlying.

The times are the fixings. If the payoff is a [`FloatingStrikePayoff`](@ref), the last time
is the expiry.
"""
observation_times(option::AsianOption) = option.fixings

function observation_times((; t, fixings)::AsianOption{<:FloatingStrikePayoff})
    # A last step of almost zero time gives derivatives that are not finite.
    return last(fixings) ≈ t ? collect(fixings) : [fixings; t]
end

"Return `true` if the holder can exercise the `Option` `o` before the expiry"
isamerican(o::Option) = o isa AmericanOption

"""
Return `option` after the time `dt`, with the time to expiration `t - dt`.

The method calls the constructor of the type of `option` with the arguments `payoff` and `t`.
"""
function roll(option::Option, dt)
    return Base.typename(typeof(option)).wrapper(option.payoff, option.t - dt)
end

"""
Return the [`AsianOption`](@ref) `option` after the time `dt`.

The time to expiration and the time to each fixing decrease by `dt`. Thus the time from each
fixing to the expiry does not change.
"""
function roll(option::AsianOption, dt)
    return AsianOption(option.payoff, option.t - dt, option.fixings .- dt)
end

"Return `option` with a ramp of the half-width `w` in the place of each jump of its payoff."
function smoothed(option::Option, w)
    return Base.typename(typeof(option)).wrapper(smoothed(option.payoff, w), option.t)
end

function smoothed(option::AsianOption, w)
    return AsianOption(smoothed(option.payoff, w), option.t, option.fixings)
end

end # module
