#include <inttypes.h>
#include <stdint.h>
#include <stdio.h>

int main(void) {
    int64_t value = -1234567;
    int64_t i = 0;
    while (i < 50000000) {
        value = (value * 56329 + 431761) & INT64_C(1099511627775);
        value = value - INT64_C(549755813888);
        value = (value / 8) + (value % 8);
        i = i + 1;
    }
    printf("%" PRId64 "\n", value);
    return 0;
}
