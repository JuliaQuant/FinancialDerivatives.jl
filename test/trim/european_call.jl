using FinancialDerivatives

Base.@ccallable function european_call_price(spot::Cdouble, strike::Cdouble,
                                             expiry::Cdouble, rate::Cdouble,
                                             dividend::Cdouble, vol::Cdouble)::Cdouble
    option = EuropeanOption(strike, expiry, true)
    md = EquityMarketData(; spot_price=spot, risk_free_rate=rate, dividend_yield=dividend,
                          volatility=vol)
    return price(AnalyticEngine(), option, BlackScholes(), md)
end
