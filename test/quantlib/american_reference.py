"""Print the QuantLib reference values of the "American options against QuantLib" test set.

Run the script in the image of test/quantlib/Dockerfile (QuantLib-Python 1.44), from the
repository root:

    docker build -t financialderivatives-quantlib:1.44 test/quantlib
    docker run --rm --network none -v "$PWD/test/quantlib:/scripts:ro" \
        financialderivatives-quantlib:1.44 /scripts/american_reference.py

Each case has the same inputs as the case of the same name in the test. The tree or the
finite-difference grid gives the price, delta, gamma and theta. Vega and rho are central finite
differences of the price. The case near the exercise boundary uses an engine without a grid,
which gives the price only.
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


equity = ql.BlackScholesMertonProcess(
    ql.QuoteHandle(spot), curve(dividend), curve(rate),
    ql.BlackVolTermStructureHandle(
        ql.BlackConstantVol(0, CALENDAR, ql.QuoteHandle(vol), DAY_COUNT)))


def central(quote, h, value):
    base = quote.value()
    quote.setValue(base + h)
    up = value()
    quote.setValue(base - h)
    down = value()
    quote.setValue(base)
    return (up - down) / (2 * h)


def american(call, engine):
    payoff = ql.PlainVanillaPayoff(ql.Option.Call if call else ql.Option.Put, STRIKE)
    o = ql.VanillaOption(payoff, ql.AmericanExercise(TODAY, TODAY + DAYS))
    o.setPricingEngine(engine)
    return dict(price=o.NPV(), delta=o.delta(), gamma=o.gamma(),
                vega=central(vol, 1e-4, o.NPV), theta=o.theta(),
                rho=central(rate, 1e-4, o.NPV))


def near_boundary():
    """Return the values of a put with a spot price near the exercise boundary."""
    dividend.setValue(0.0)
    vol.setValue(0.20)
    o = ql.VanillaOption(ql.PlainVanillaPayoff(ql.Option.Put, 122.5),
                         ql.AmericanExercise(TODAY, TODAY + 365))
    o.setPricingEngine(ql.QdFpAmericanEngine(
        equity, ql.QdFpAmericanEngine.highPrecisionScheme()))
    values = dict(price=o.NPV(), delta=central(spot, 1e-2, o.NPV),
                  vega=central(vol, 1e-4, o.NPV), rho=central(rate, 1e-4, o.NPV))
    dividend.setValue(0.01)
    vol.setValue(0.30)
    return values


CASES = {
    "crr_put": lambda: american(False, ql.BinomialVanillaEngine(equity, "crr", 1000)),
    "lr_put": lambda: american(False, ql.BinomialVanillaEngine(equity, "lr", 2001)),
    "fd_put": lambda: american(False, ql.FdBlackScholesVanillaEngine(equity, 2000, 2000, 4)),
    "qd_put": near_boundary,
}

if __name__ == "__main__":
    for name, case in CASES.items():
        values = ", ".join(f"{k}={v!r}" for k, v in case().items())
        print(f"{name} = ({values}),")
