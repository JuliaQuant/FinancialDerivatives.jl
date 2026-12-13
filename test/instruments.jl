using Test
using Dates
using BusinessDays
using FinancialDerivatives

@testset "Business/252 day count" begin
    # From Monday to Monday over Thanksgiving 2024, the NYSE is open on 4 days.
    nyse = Business252(:USNYSE)
    call = EuropeanOption(; k=100.0, t0=Date(2024, 11, 25), t1=Date(2024, 12, 2),
                          call=true, daycount=nyse)
    @test call.t == 4 / 252
    @test_throws ArgumentError EuropeanOption(; k=100.0, t0=Date(2024, 11, 23),
                                              t1=Date(2024, 11, 24), call=true,
                                              daycount=nyse)
end
