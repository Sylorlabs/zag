// Standalone reference for benchmarks/cases/loop_chain_args.zag.
#include <inttypes.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int32_t parse_input(const char *text, int32_t limit) {
    size_t length = strspn(text, "0123456789");
    if (length == 0 || length > 10 || text[length] != '\0') return -1;
    long long value = strtoll(text, NULL, 10);
    return value <= limit ? (int32_t)value : -1;
}

static int32_t chain(int32_t seed, int32_t trips) {
    int32_t value = seed;
    int32_t i = 0;
    while (i < trips) {
        value = value * 33 + 17;
        value = value & 16777215;
        i = i + 1;
    }
    return value;
}

int main(int argc, char **argv) {
    if (argc != 3) return 2;
    int32_t seed = parse_input(argv[1], 16777215);
    int32_t trips = parse_input(argv[2], INT32_MAX);
    if (seed < 0 || trips < 0) return 2;
    printf("%" PRId32 "\n", chain(seed, trips));
    return 0;
}
