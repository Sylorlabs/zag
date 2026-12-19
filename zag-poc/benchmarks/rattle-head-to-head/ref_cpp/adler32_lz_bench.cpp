// ref_cpp/adler32_lz_bench.cpp — C++ reference counterpart to workloads/adler32_lz_bench.zag.
// Build: g++ -O3 -march=native -ffp-contract=off -std=c++20 adler32_lz_bench.cpp -o adler32_lz_bench

#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <iostream>
#include <string>
#include <vector>

static int32_t parse_pos_i32(const char* s, int64_t limit) {
    size_t n = std::strlen(s);
    if (n == 0 || n > 10) return -1;
    int64_t v = 0;
    for (size_t i = 0; i < n; ++i) {
        int64_t d = static_cast<int64_t>(static_cast<unsigned char>(s[i])) - 48;
        if (d < 0 || d > 9) return -1;
        v = v * 10 + d;
    }
    if (v > limit) return -1;
    return static_cast<int32_t>(v);
}

static int64_t adler32_block(const uint8_t* data, int32_t n) {
    int64_t a = 1;
    int64_t b = 0;
    int32_t i = 0;
    while (i < n) {
        int32_t stop = i + 5552;
        if (stop > n) stop = n;
        while (i < stop) {
            a += static_cast<int64_t>(data[i]);
            b += a;
            ++i;
        }
        a %= 65521;
        b %= 65521;
    }
    return ((b << 16) | a) & 4294967295LL;
}

static void fill_payload(uint8_t* buf, int32_t n, int64_t seed) {
    int64_t state = (seed * 1103515245LL + 12345LL) & 2147483647LL;
    for (int32_t i = 0; i < n; ++i) {
        int32_t lane = i & 63;
        if (lane < 20) {
            int32_t pat = (lane * 7 + 65) % 26 + 65;
            buf[i] = static_cast<uint8_t>(pat);
        } else if (lane < 36) {
            int32_t ch = 48 + (((i >> 8) + static_cast<int32_t>(seed)) & 15);
            buf[i] = static_cast<uint8_t>(ch);
        } else if (lane < 52) {
            if (i >= 256) {
                buf[i] = buf[i - 256];
            } else {
                buf[i] = static_cast<uint8_t>(97 + (lane % 26));
            }
        } else {
            state = (state * 1103515245LL + 12345LL) & 2147483647LL;
            buf[i] = static_cast<uint8_t>((state >> 16) & 255);
        }
    }
}

static inline int32_t hash4(const uint8_t* data, int32_t pos) {
    int64_t v = static_cast<int64_t>(data[pos])
        | (static_cast<int64_t>(data[pos + 1]) << 8)
        | (static_cast<int64_t>(data[pos + 2]) << 16)
        | (static_cast<int64_t>(data[pos + 3]) << 24);
    int64_t h = (v * 2654435761LL) & 4294967295LL;
    return static_cast<int32_t>((h >> 20) & 4095LL);
}

static int32_t lz_compress_block(const uint8_t* src, int32_t n, uint8_t* out, int32_t* hash_head) {
    for (int32_t k = 0; k < 4096; ++k) hash_head[k] = -1;
    int32_t ip = 0;
    int32_t op = 0;
    int32_t lit_start = 0;

    while (ip < n) {
        int32_t rle_len = 1;
        uint8_t b0 = src[ip];
        int32_t rle_limit = ip + 66;
        if (rle_limit > n) rle_limit = n;
        while (ip + rle_len < rle_limit && src[ip + rle_len] == b0) {
            ++rle_len;
        }
        if (rle_len >= 4) {
            while (lit_start < ip) {
                int32_t chunk = ip - lit_start;
                if (chunk > 128) chunk = 128;
                out[op++] = static_cast<uint8_t>(chunk - 1);
                for (int32_t j = 0; j < chunk; ++j) out[op++] = src[lit_start + j];
                lit_start += chunk;
            }
            out[op] = static_cast<uint8_t>(128 + (rle_len - 3));
            out[op + 1] = b0;
            op += 2;
            ip += rle_len;
            lit_start = ip;
        } else {
            int32_t matched = 0;
            int32_t best_len = 0;
            int32_t best_dist = 0;
            if (ip + 4 <= n) {
                int32_t h = hash4(src, ip);
                int32_t cand = hash_head[h];
                hash_head[h] = ip;
                if (cand >= 0) {
                    int32_t dist = ip - cand;
                    if (dist >= 1 && dist <= 32768) {
                        int32_t mlen = 0;
                        int32_t max_m = n - ip;
                        if (max_m > 67) max_m = 67;
                        while (mlen < max_m && src[cand + mlen] == src[ip + mlen]) {
                            ++mlen;
                        }
                        if (mlen >= 4) {
                            matched = 1;
                            best_len = mlen;
                            best_dist = dist;
                        }
                    }
                }
            }
            if (matched == 1) {
                while (lit_start < ip) {
                    int32_t chunk = ip - lit_start;
                    if (chunk > 128) chunk = 128;
                    out[op++] = static_cast<uint8_t>(chunk - 1);
                    for (int32_t j = 0; j < chunk; ++j) out[op++] = src[lit_start + j];
                    lit_start += chunk;
                }
                out[op] = static_cast<uint8_t>(192 + (best_len - 4));
                int32_t d_enc = best_dist - 1;
                out[op + 1] = static_cast<uint8_t>(d_enc & 255);
                out[op + 2] = static_cast<uint8_t>((d_enc >> 8) & 255);
                op += 3;
                ip += best_len;
                lit_start = ip;
            } else {
                ++ip;
            }
        }
    }

    while (lit_start < n) {
        int32_t chunk = n - lit_start;
        if (chunk > 128) chunk = 128;
        out[op++] = static_cast<uint8_t>(chunk - 1);
        for (int32_t j = 0; j < chunk; ++j) out[op++] = src[lit_start + j];
        lit_start += chunk;
    }

    int64_t sum = adler32_block(src, n);
    out[op]     = static_cast<uint8_t>((sum >> 24) & 255);
    out[op + 1] = static_cast<uint8_t>((sum >> 16) & 255);
    out[op + 2] = static_cast<uint8_t>((sum >> 8) & 255);
    out[op + 3] = static_cast<uint8_t>(sum & 255);
    return op + 4;
}

static int32_t lz_decompress_block(const uint8_t* src, int32_t clen, uint8_t* dst, int32_t dst_cap) {
    if (clen < 4) return -1;
    int32_t body_end = clen - 4;
    int32_t ip = 0;
    int32_t op = 0;

    while (ip < body_end) {
        int32_t tag = static_cast<int32_t>(src[ip++]);
        if (tag < 128) {
            int32_t len = tag + 1;
            if (ip + len > body_end || op + len > dst_cap) return -1;
            for (int32_t j = 0; j < len; ++j) dst[op++] = src[ip++];
        } else if (tag < 192) {
            int32_t len = (tag - 128) + 3;
            if (ip >= body_end || op + len > dst_cap) return -1;
            uint8_t val = src[ip++];
            for (int32_t j = 0; j < len; ++j) dst[op++] = val;
        } else {
            int32_t len = (tag - 192) + 4;
            if (ip + 2 > body_end || op + len > dst_cap) return -1;
            int32_t d_enc = static_cast<int32_t>(src[ip]) | (static_cast<int32_t>(src[ip + 1]) << 8);
            int32_t dist = d_enc + 1;
            ip += 2;
            if (dist <= 0 || dist > op) return -1;
            for (int32_t j = 0; j < len; ++j) {
                dst[op] = dst[op - dist];
                ++op;
            }
        }
    }

    int64_t expected = (static_cast<int64_t>(src[body_end]) << 24)
        | (static_cast<int64_t>(src[body_end + 1]) << 16)
        | (static_cast<int64_t>(src[body_end + 2]) << 8)
        | static_cast<int64_t>(src[body_end + 3]);
    int64_t actual = adler32_block(dst, op);
    if (actual != expected) return -1;
    return op;
}

int main(int argc, char** argv) {
    if (argc < 3 || argc > 4) {
        std::cerr << "usage: adler32_lz_bench SIZE_BYTES ROUNDS [SEED]\n";
        return 2;
    }
    int32_t size = parse_pos_i32(argv[1], 33554432);
    int32_t rounds = parse_pos_i32(argv[2], 100000);
    int32_t seed = 1337;
    if (argc == 4) seed = parse_pos_i32(argv[3], 2147483647);
    if (size <= 0 || rounds <= 0 || seed < 0) {
        std::cerr << "invalid arguments\n";
        return 2;
    }

    int32_t comp_cap = size + (size / 128) + 64;
    std::vector<uint8_t> src(static_cast<size_t>(size));
    std::vector<uint8_t> comp(static_cast<size_t>(comp_cap));
    std::vector<uint8_t> dst(static_cast<size_t>(size));
    std::vector<int32_t> hash_head(4096);

    int64_t acc_adler = 0;
    int64_t rolling = 1469598103LL;
    int32_t last_clen = 0;
    for (int32_t r = 0; r < rounds; ++r) {
        fill_payload(src.data(), size, static_cast<int64_t>(seed + r));
        int64_t expected_adler = adler32_block(src.data(), size);
        int32_t clen = lz_compress_block(src.data(), size, comp.data(), hash_head.data());
        int32_t dlen = lz_decompress_block(comp.data(), clen, dst.data(), size);
        if (dlen != size) {
            std::cerr << "decompress length or checksum mismatch\n";
            return 3;
        }
        if (std::memcmp(src.data(), dst.data(), static_cast<size_t>(size)) != 0) {
            std::cerr << "roundtrip byte mismatch\n";
            return 4;
        }
        acc_adler = (acc_adler ^ expected_adler) & 4294967295LL;
        rolling = ((rolling ^ expected_adler ^ static_cast<int64_t>(clen)) * 16777619LL) & 4294967295LL;
        last_clen = clen;
    }

    comp[static_cast<size_t>(last_clen - 1)] ^= 1;
    if (lz_decompress_block(comp.data(), last_clen, dst.data(), size) != -1) {
        std::cerr << "decoder failed to reject corrupted Adler-32 trailer\n";
        return 5;
    }

    std::cout << "ok size=" << size
              << " rounds=" << rounds
              << " compressed=" << last_clen
              << " adler32=" << acc_adler
              << " checksum=" << rolling << "\n";
    return 0;
}
