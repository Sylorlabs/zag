#include <stdint.h>
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>

static inline int32_t quotient(int32_t x) {
#if VARIANT == 1
    int64_t w = x;
    return (int32_t)(((w * INT64_C(2454267027)) >> 34) - (w >> 63));
#elif VARIANT == 2
    int32_t q, r, divisor = 7;
    __asm__("cdq; idivl %[d]" : "=&a"(q), "=&d"(r) : "0"(x), [d]"rm"(divisor) : "cc");
    return q;
#else
    return x / 7;
#endif
}

int main(int argc, char **argv) {
    if (argc != 3) return 2;
    uint32_t state = (uint32_t)strtoul(argv[1], 0, 10);
    uint32_t trips = (uint32_t)strtoul(argv[2], 0, 10);
    for (uint32_t i = 0; i < trips; ++i) {
        int32_t q = quotient((int32_t)state);
        state = (uint32_t)q * UINT32_C(1664525) + UINT32_C(1013904223);
    }
    printf("%" PRIu32 "\n", state);
    return 0;
}
