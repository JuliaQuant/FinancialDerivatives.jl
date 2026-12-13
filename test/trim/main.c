#include <math.h>
#include <stdio.h>

double european_call_price(double spot, double strike, double expiry, double rate,
                           double dividend, double vol);

int main(void) {
    double value = european_call_price(100.0, 90.0, 180.0 / 365.0, 0.05, 0.01, 0.3);
    /* The value of the same call from `price` in Julia, not from the trimmed library. */
    double expected = 15.04568012687866;
    printf("european_call_price = %.15f\n", value);
    return fabs(value - expected) <= 1e-12 * expected ? 0 : 1;
}
