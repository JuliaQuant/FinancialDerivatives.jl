"""Print the QuantLib reference values of the "Asian options against QuantLib" test set.

Run the script in the image of test/quantlib/Dockerfile (QuantLib-Python 1.44), from the
repository root:

    docker build -t financialderivatives-quantlib:1.44 test/quantlib
    docker run --rm --network none -v "$PWD/test/quantlib:/scripts:ro" \
        financialderivatives-quantlib:1.44 /scripts/asian_reference.py

The options and the market data are the same as in the test.

The reference price is the Monte Carlo engine of QuantLib with the geometric control variate.
Its error estimate is much smaller than the error of the simulation in the test. The script
also prints the price of FdBlackScholesAsianEngine as a second, independent check.

The reference Greeks are central finite differences of the price of FdBlackScholesAsianEngine.
Thus the Greeks have no simulation error.
"""

import QuantLib as ql

TODAY = ql.Date(2, ql.January, 2025)
ql.Settings.instance().evaluationDate = TODAY
DAY_COUNT = ql.Actual365Fixed()
CALENDAR = ql.NullCalendar()
STRIKE = 90.0
# Six monthly fixings. The last fixing is at the expiry, after 180 days.
FIXING_DAYS = [30 * i for i in range(1, 7)]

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


def asian(call):
    payoff = ql.PlainVanillaPayoff(ql.Option.Call if call else ql.Option.Put, STRIKE)
    exercise = ql.EuropeanExercise(TODAY + FIXING_DAYS[-1])
    fixings = [TODAY + d for d in FIXING_DAYS]
    return ql.DiscreteAveragingAsianOption(ql.Average.Arithmetic, 0.0, 0, fixings, payoff,
                                           exercise)


def reference(call):
    option = asian(call)
    option.setPricingEngine(ql.MCDiscreteArithmeticAPEngine(
        process, "pseudorandom", controlVariate=True, requiredSamples=2**20, seed=42))
    price, error = option.NPV(), option.errorEstimate()
    option.setPricingEngine(ql.FdBlackScholesAsianEngine(process, 400, 400, 200))
    return dict(price=price, error=error, finite_difference=option.NPV())


def central(quote, h, value):
    base = quote.value()
    quote.setValue(base + h)
    up = value()
    quote.setValue(base - h)
    down = value()
    quote.setValue(base)
    return up, down


def on(date, value):
    ql.Settings.instance().evaluationDate = date
    result = value()
    ql.Settings.instance().evaluationDate = TODAY
    return result


def greeks(call):
    option = asian(call)

    def value():
        # The engine does not observe the quotes, thus each price needs a new engine.
        option.setPricingEngine(ql.FdBlackScholesAsianEngine(process, 800, 800, 400))
        return option.NPV()

    # Delta changes by 2e-4 from a spot shift of 1 to a spot shift of 0.5, thus the shift
    # is small.
    h = 0.5
    base = value()
    up, down = central(spot, h, value)
    vol_up, vol_down = central(vol, 1e-4, value)
    rate_up, rate_down = central(rate, 1e-4, value)
    # Each fixing date stays the same, thus the time to each fixing decreases.
    theta = (on(TODAY + 1, value) - on(TODAY - 1, value)) / (2 / 365)
    return dict(delta=(up - down) / (2 * h), gamma=(up - 2 * base + down) / h**2,
                vega=(vol_up - vol_down) / 2e-4, theta=theta,
                rho=(rate_up - rate_down) / 2e-4)


if __name__ == "__main__":
    cases = [("asian_call", reference(True) | greeks(True)), ("asian_put", reference(False))]
    for name, values in cases:
        print(f"{name} = ({', '.join(f'{k}={v!r}' for k, v in values.items())}),")
