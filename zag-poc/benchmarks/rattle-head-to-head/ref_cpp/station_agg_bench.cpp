// ref_cpp/station_agg_bench.cpp — C++ reference counterpart to workloads/station_agg_bench.zag.
// Uses the SAME open-addressed 8192-slot hash table (not std::unordered_map) so the
// comparison isolates compiler codegen rather than container choice.
// Build: g++ -O3 -march=native -ffp-contract=off -std=c++20 station_agg_bench.cpp -o station_agg_bench

#include <algorithm>
#include <cstdint>
#include <cstring>
#include <fstream>
#include <iostream>
#include <string>
#include <vector>

static inline bool same_bytes(const uint8_t* data, int32_t start, int32_t len, int32_t other) {
    return std::memcmp(data + start, data + other, static_cast<size_t>(len)) == 0;
}

static inline int32_t write_field(uint8_t* out, int32_t at, int32_t value) {
    out[at] = ';';
    int32_t i = at + 1;
    int32_t v = value;
    if (v < 0) { out[i++] = '-'; v = -v; }
    if (v >= 1000) out[i++] = static_cast<uint8_t>('0' + v / 1000);
    if (v >= 100)  out[i++] = static_cast<uint8_t>('0' + (v / 100) % 10);
    out[i]     = static_cast<uint8_t>('0' + (v / 10) % 10);
    out[i + 1] = '.';
    out[i + 2] = static_cast<uint8_t>('0' + v % 10);
    return i + 3;
}

static inline int32_t rounded_mean(int64_t sum, int32_t count32) {
    if (count32 <= 0) return 0;
    int64_t count = static_cast<int64_t>(count32);
    int64_t q = sum / count;
    int64_t r = sum % count;
    if (r * 2 >= count) ++q;
    if (r * 2 < -count) --q;
    return static_cast<int32_t>(q);
}

int main(int argc, char** argv) {
    if (argc != 2) {
        std::cerr << "usage: station_agg_bench INPUT_FILE\n";
        return 1;
    }
    std::ifstream in(argv[1], std::ios::binary | std::ios::ate);
    auto sz = in.tellg();
    if (!in || sz < 0 || sz > 64000000) {
        std::cerr << "input read failed or exceeds 64MB limit\n";
        return 1;
    }
    std::vector<uint8_t> buf(static_cast<size_t>(sz));
    in.seekg(0);
    if (sz > 0 && !in.read(reinterpret_cast<char*>(buf.data()), sz)) {
        std::cerr << "input read failed\n";
        return 1;
    }

    const uint8_t* data = buf.data();
    const int32_t data_len = static_cast<int32_t>(buf.size());

    std::vector<int32_t> slots(8192, 0);
    std::vector<int32_t> starts(4096, 0);
    std::vector<int32_t> lens(4096, 0);
    std::vector<int32_t> lows(4096, 0);
    std::vector<int32_t> highs(4096, 0);
    std::vector<int64_t> sums(4096, 0);
    std::vector<int32_t> counts(4096, 0);
    std::vector<int32_t> order(4096, 0);

    int32_t size = 0;
    int32_t rows = 0;
    int32_t p = 0;

    while (p < data_len) {
        int32_t start = p;
        int32_t hash = 0;
        while (p < data_len && data[p] != ';') {
            uint8_t c = data[p];
            if (c < 32 || c == 127 || p - start >= 100) {
                std::cerr << "invalid station\n";
                return 2;
            }
            hash = (hash * 31 + static_cast<int32_t>(c)) & 8191;
            ++p;
        }
        int32_t len = p - start;
        if (len == 0 || p >= data_len) {
            std::cerr << "invalid station\n";
            return 2;
        }
        ++p;
        bool negative = false;
        if (p < data_len && data[p] == '-') { negative = true; ++p; }
        int32_t digits = 0;
        int32_t value = 0;
        while (p < data_len && data[p] >= '0' && data[p] <= '9') {
            if (digits >= 3) { std::cerr << "invalid temperature\n"; return 2; }
            value = value * 10 + static_cast<int32_t>(data[p]) - 48;
            ++digits;
            ++p;
        }
        if (digits == 0 || p + 1 >= data_len || data[p] != '.' || data[p + 1] < '0' || data[p + 1] > '9') {
            std::cerr << "invalid temperature\n";
            return 2;
        }
        value = value * 10 + static_cast<int32_t>(data[p + 1]) - 48;
        p += 2;
        if (p < data_len) {
            if (data[p] != '\n') { std::cerr << "invalid line ending\n"; return 2; }
            ++p;
        }
        if (negative) value = -value;
        ++rows;
        if (rows > 2000000) { std::cerr << "too many rows\n"; return 2; }

        int32_t slot = hash;
        bool found = false;
        while (slots[slot] != 0 && !found) {
            int32_t idx = slots[slot] - 1;
            if (lens[idx] == len && same_bytes(data, start, len, starts[idx])) {
                found = true;
            } else {
                slot = (slot + 1) & 8191;
            }
        }
        if (!found) {
            if (size >= 4096) { std::cerr << "too many stations\n"; return 2; }
            starts[size] = start;
            lens[size] = len;
            lows[size] = value;
            highs[size] = value;
            sums[size] = 0;
            counts[size] = 0;
            order[size] = size;
            slots[slot] = size + 1;
            ++size;
        }
        int32_t idx = slots[slot] - 1;
        if (value < lows[idx]) lows[idx] = value;
        if (value > highs[idx]) highs[idx] = value;
        sums[idx] += static_cast<int64_t>(value);
        ++counts[idx];
    }

    std::sort(order.begin(), order.begin() + size, [&](int32_t a, int32_t b) {
        int32_t la = lens[a], lb = lens[b];
        int32_t m = la < lb ? la : lb;
        int cmp = std::memcmp(data + starts[a], data + starts[b], static_cast<size_t>(m));
        if (cmp != 0) return cmp < 0;
        return la < lb;
    });

    uint8_t out[160];
    int64_t csum = 2166136261LL;
    for (int32_t i = 0; i < size; ++i) {
        int32_t idx = order[i];
        std::memcpy(out, data + starts[idx], static_cast<size_t>(lens[idx]));
        int32_t j = lens[idx];
        j = write_field(out, j, lows[idx]);
        j = write_field(out, j, rounded_mean(sums[idx], counts[idx]));
        j = write_field(out, j, highs[idx]);
        out[j] = '\n';
        for (int32_t b = 0; b <= j; ++b) {
            csum = ((csum ^ static_cast<int64_t>(out[b])) * 16777619LL) & 4294967295LL;
        }
    }

    std::cout << "ok rows=" << rows
              << " stations=" << size
              << " checksum=" << csum << "\n";
    return 0;
}
