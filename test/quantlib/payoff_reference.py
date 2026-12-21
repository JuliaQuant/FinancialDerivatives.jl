"""Print the QuantLib reference values of the test sets in test/payoffs.jl.

Run the script in the image of test/quantlib/Dockerfile (QuantLib-Python 1.44), from the
repository root:

    docker build -t financialderivatives-quantlib:1.44 test/quantlib
    docker run --rm --network none -v "$PWD/test/quantlib:/scripts:ro" \
        financialderivatives-quantlib:1.44 /scripts/payoff_reference.py

The options and the market data are the same as in the test. The American binary option has a
closed-form price. If a QuantLib engine does not give a Greek, the script uses a central
finite difference of the QuantLib price.
"""

import QuantLib as ql

TODAY = ql.Date(2, ql.January, 2025)
ql.Settings.instance().evaluationDate = TODAY
DAY_COUNT = ql.Actual365Fixed()
CALENDAR = ql.NullCalendar()
DAYS = 180
STRIKE = 90.0

spot = ql.SimpleQuote(100.0)
rate = ql.SimpleQuote(0.05)
dividend = ql.SimpleQuote(0.01)
vol = ql.SimpleQuote(0.30)


def curve(quote):
    return ql.YieldTermStructureHandle(
        ql.FlatForward(0, CALENDAR, ql.QuoteHandle(quote), DAY_COUNT))


process = ql.BlackScholesMertonProcess(
    ql.QuoteHandle(spot), curve(dividend), curve(rate),
    ql.BlackVolTermStructureHandle(
        ql.BlackConstantVol(0, CALENDAR, ql.QuoteHandle(vol), DAY_COUNT)))


def bumped(quote, h, value):
    base = quote.value()
    quote.setValue(base + h)
    up = value()
    quote.setValue(base - h)
    down = value()
    quote.setValue(base)
    return up, down


def central(quote, h, value):
    up, down = bumped(quote, h, value)
    return (up - down) / (2 * h)


def european(payoff):
    o = ql.VanillaOption(payoff, ql.EuropeanExercise(TODAY + DAYS))
    o.setPricingEngine(ql.AnalyticEuropeanEngine(process))
    return dict(price=o.NPV(), delta=o.delta(), gamma=o.gamma(), vega=o.vega(),
                theta=o.theta(), rho=o.rho())


def american(payoff):
    def option(days):
        o = ql.VanillaOption(payoff, ql.AmericanExercise(TODAY, TODAY + days))
        o.setPricingEngine(ql.AnalyticDigitalAmericanEngine(process))
        return o

    o = option(DAYS)
    h = 0.01
    up, down = bumped(spot, h, o.NPV)
    return dict(price=o.NPV(), delta=(up - down) / (2 * h),
                gamma=(up - 2 * o.NPV() + down) / h**2, vega=central(vol, 1e-4, o.NPV),
                theta=-(option(DAYS + 1).NPV() - option(DAYS - 1).NPV()) / (2 / 365),
                rho=central(rate, 1e-4, o.NPV))


def average_strike(call):
    # The last fixing is 30 days before the expiry. The engine does not use the strike.
    payoff = ql.PlainVanillaPayoff(ql.Option.Call if call else ql.Option.Put, STRIKE)
    fixings = [TODAY + 30 * i for i in range(1, 6)]
    o = ql.DiscreteAveragingAsianOption(ql.Average.Arithmetic, 0.0, 0, fixings, payoff,
                                        ql.EuropeanExercise(TODAY + DAYS))
    o.setPricingEngine(ql.MCDiscreteArithmeticASEngine(process, "pseudorandom",
                                                       requiredSamples=2**23, seed=42))
    return dict(price=o.NPV(), error=o.errorEstimate())


CASES = {
    "cash_call": lambda: european(ql.CashOrNothingPayoff(ql.Option.Call, STRIKE, 10.0)),
    "asset_put": lambda: european(ql.AssetOrNothingPayoff(ql.Option.Put, STRIKE)),
    "american_cash_put": lambda: american(
        ql.CashOrNothingPayoff(ql.Option.Put, STRIKE, 10.0)),
    "average_strike_call": lambda: average_strike(True),
}

if __name__ == "__main__":
    for name, case in CASES.items():
        values = ", ".join(f"{k}={v!r}" for k, v in case().items())
        print(f"{name} = ({values}),")
