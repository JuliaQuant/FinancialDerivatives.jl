"""Print the QuantLib reference values of the "Asian options against QuantLib" test set.

Run the script in the image of test/quantlib/Dockerfile (QuantLib-Python 1.44), from the
repository root:

    docker build -t financialderivatives-quantlib:1.44 test/quantlib
    docker run --rm --network none -v "$PWD/test/quantlib:/scripts:ro" \
        financialderivatives-quantlib:1.44 /scripts/asian_reference.py

The options and the market data are the same as in the test.

The reference is the Monte Carlo engine of QuantLib with the geometric control variate. Its
error estimate is much smaller than the error of the simulation in the test. The script also
prints the finite-difference engine of QuantLib as a second, independent check.
"""

import QuantLib as ql

TODAY = ql.Date(2, ql.January, 2025)
ql.Settings.instance().evaluationDate = TODAY
DAY_COUNT = ql.Actual365Fixed()
CALENDAR = ql.NullCalendar()
STRIKE = 90.0
# Six monthly fixings. The last fixing is at the expiry, after 180 days.
FIXING_DAYS = [30 * i for i in range(1, 7)]


def curve(value):
    return ql.YieldTermStructureHandle(ql.FlatForward(TODAY, value, DAY_COUNT))


process = ql.BlackScholesMertonProcess(
    ql.QuoteHandle(ql.SimpleQuote(100.0)), curve(0.01), curve(0.05),
    ql.BlackVolTermStructureHandle(ql.BlackConstantVol(TODAY, CALENDAR, 0.30, DAY_COUNT)))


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


if __name__ == "__main__":
    for name, call in [("asian_call", True), ("asian_put", False)]:
        values = ", ".join(f"{k}={v!r}" for k, v in reference(call).items())
        print(f"{name} = ({values}),")
