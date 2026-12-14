"""Print the QuantLib reference values of the "European options against QuantLib" test set.

Run the script in the image of test/quantlib/Dockerfile (QuantLib-Python 1.44), from the
repository root:

    docker build -t financialderivatives-quantlib:1.44 test/quantlib
    docker run --rm --network none -v "$PWD/test/quantlib:/scripts:ro" \
        financialderivatives-quantlib:1.44 /scripts/european_reference.py

Each case has the same inputs as the case of the same name in the test. If a QuantLib engine
does not give a Greek, the script uses a central finite difference of the QuantLib price.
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
foreign = ql.SimpleQuote(0.025)
vol = ql.SimpleQuote(0.30)


def curve(quote):
    return ql.YieldTermStructureHandle(
        ql.FlatForward(0, CALENDAR, ql.QuoteHandle(quote), DAY_COUNT))


vol_curve = ql.BlackVolTermStructureHandle(
    ql.BlackConstantVol(0, CALENDAR, ql.QuoteHandle(vol), DAY_COUNT))
equity = ql.BlackScholesMertonProcess(ql.QuoteHandle(spot), curve(dividend), curve(rate),
                                      vol_curve)
fx = ql.GarmanKohlagenProcess(ql.QuoteHandle(spot), curve(foreign), curve(rate), vol_curve)
heston = ql.HestonModel(ql.HestonProcess(curve(rate), curve(dividend), ql.QuoteHandle(spot),
                                         0.09, 1.5, 0.0625, 0.4, -0.6))


def option(call, engine, days=DAYS):
    payoff = ql.PlainVanillaPayoff(ql.Option.Call if call else ql.Option.Put, STRIKE)
    result = ql.VanillaOption(payoff, ql.EuropeanExercise(TODAY + days))
    result.setPricingEngine(engine)
    return result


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


def analytic(call, process):
    o = option(call, ql.AnalyticEuropeanEngine(process))
    return dict(price=o.NPV(), delta=o.delta(), gamma=o.gamma(), vega=o.vega(),
                theta=o.theta(), rho=o.rho())


def leisen_reimer(call):
    # The tree gives the price, delta, gamma and theta. Vega and rho are finite differences.
    o = option(call, ql.BinomialVanillaEngine(equity, "lr", 1001))
    return dict(price=o.NPV(), delta=o.delta(), gamma=o.gamma(),
                vega=central(vol, 1e-4, o.NPV), theta=o.theta(),
                rho=central(rate, 1e-4, o.NPV))


def heston_greeks(call):
    engine = ql.AnalyticHestonEngine(heston)
    o = option(call, engine)
    h = 0.1
    up, down = bumped(spot, h, o.NPV)
    later = option(call, engine, DAYS + 1).NPV()
    earlier = option(call, engine, DAYS - 1).NPV()
    # The Heston model does not read the volatility of the market data, thus vega is zero.
    return dict(price=o.NPV(), delta=(up - down) / (2 * h),
                gamma=(up - 2 * o.NPV() + down) / h**2, vega=0.0,
                theta=-(later - earlier) / (2 / 365), rho=central(rate, 1e-5, o.NPV))


CASES = {
    "bs_put": lambda: analytic(False, equity),
    "gk_call": lambda: analytic(True, fx),
    "lr_call": lambda: leisen_reimer(True),
    "heston_call": lambda: heston_greeks(True),
}

if __name__ == "__main__":
    for name, case in CASES.items():
        values = ", ".join(f"{k}={v!r}" for k, v in case().items())
        print(f"{name} = ({values}),")
