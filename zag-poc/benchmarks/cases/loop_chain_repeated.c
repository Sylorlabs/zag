#include <stdint.h>
#include <stddef.h>
#include <stdio.h>

static int32_t parse_input(const char *s, uint32_t limit) {
    uint64_t value = 0;
    size_t len = 0;
    for (; *s; ++s) {
        if (*s < '0' || *s > '9' || ++len > 10) return -1;
        value = value * 10 + (unsigned)(*s - '0');
    }
    return len && value <= limit ? (int32_t)value : -1;
}

static uint32_t chain(uint32_t value, uint32_t trips) {
    const uint32_t mask = 16777215;
#ifdef AFFINE
    uint32_t a = 33, b = 17;
    while (trips != 0) {
        if (trips & 1) value = (a * value + b) & mask;
        trips >>= 1;
        if (trips != 0) {
            b = (a * b + b) & mask;
            a = (a * a) & mask;
        }
    }
#else
    for (uint32_t i = 0; i < trips; ++i) value = (value * 33 + 17) & mask;
#endif
    return value;
}

int main(int argc, char **argv) {
    if (argc != 4) return 2;
    int32_t seed = parse_input(argv[1], 16777215);
    int32_t trips = parse_input(argv[2], 1000000);
    int32_t rounds = parse_input(argv[3], 1000000);
    if (seed < 0 || trips < 0 || rounds < 0) return 2;
    uint32_t state = (uint32_t)seed;
    for (int32_t i = 0; i < rounds; ++i) {
        state = chain(state + (uint32_t)i, (uint32_t)trips + (state & 255));
    }
    printf("%u\n", state);
    return 0;
}
