// adler32_roundtrip.cpp — Equivalent Workload 1 C++ Reference Baseline (-O3 and -O0)
// Verified RFC 1950 Adler-32 + RFC 1951 Stored-Block Round-Trip
//
// CLI:
//   --verify        Run the 4 verification obligations only
//   --bench <iters> Run <iters> x 65536-byte deterministic corpus iterations (default: 64)

#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <iostream>
#include <vector>

static constexpr int32_t BUF_LEN = 65536;
static constexpr int32_t ENC_CAP = 65600;
static constexpr int32_t BLOCK_SIZE = 16384;
static constexpr int64_t ADLER_BASE = 65521;
static constexpr int32_t NMAX = 5552;
static constexpr int64_t PRNG_SEED0 = 305419896; // 0x12345678

static inline int64_t barrett_mod65521(int64_t x) {
    int64_t t1 = (x & 65535) + ((x >> 16) * 15);
    int64_t t2 = (t1 & 65535) + ((t1 >> 16) * 15);
    if (t2 >= ADLER_BASE) {
        t2 -= ADLER_BASE;
    }
    return t2;
}

static int64_t adler32_ref(const uint8_t* buf, int32_t n) {
    int64_t s1 = 1;
    int64_t s2 = 0;
    for (int32_t i = 0; i < n; ++i) {
        int64_t b = static_cast<int64_t>(buf[i]);
        s1 = (s1 + b) % ADLER_BASE;
        s2 = (s2 + s1) % ADLER_BASE;
    }
    return (s2 << 16) | s1;
}

static int64_t adler32_update_fast(int64_t state, const uint8_t* buf, int32_t n) {
    int64_t s1 = state & 65535;
    int64_t s2 = (state >> 16) & 65535;
    int32_t i = 0;
    while (i < n) {
        int32_t end = i + NMAX;
        if (end > n) end = n;
        while (i < end) {
            s1 += static_cast<int64_t>(buf[i]);
            s2 += s1;
            ++i;
        }
        s1 = barrett_mod65521(s1);
        s2 = barrett_mod65521(s2);
    }
    return (s2 << 16) | s1;
}

static int64_t fill_corpus_block(int64_t seed_in, uint8_t* buf, int32_t n) {
    int64_t s = seed_in;
    for (int32_t i = 0; i < n; ++i) {
        s = (s * 1664525 + 1013904223) & 4294967295LL;
        buf[i] = static_cast<uint8_t>((s >> 16) & 255);
    }
    return s;
}

static int32_t encode_zlib_stored(const uint8_t* buf, int32_t n, uint8_t* out, int32_t out_cap) {
    if (out_cap < 11) return -1;
    int32_t op = 0;
    out[op++] = 120; // CMF = 0x78
    out[op++] = 1;   // FLG = 0x01

    if (n == 0) {
        out[op++] = 1;
        out[op++] = 0;
        out[op++] = 0;
        out[op++] = 255;
        out[op++] = 255;
    } else {
        int32_t pos = 0;
        while (pos < n) {
            int32_t rem = n - pos;
            int32_t blen = rem > BLOCK_SIZE ? BLOCK_SIZE : rem;
            if (op + 5 + blen + 4 > out_cap) return -1;
            uint8_t bfinal = (pos + blen == n) ? 1 : 0;
            int32_t nlen = blen ^ 65535;
            out[op++] = bfinal;
            out[op++] = static_cast<uint8_t>(blen & 255);
            out[op++] = static_cast<uint8_t>((blen >> 8) & 255);
            out[op++] = static_cast<uint8_t>(nlen & 255);
            out[op++] = static_cast<uint8_t>((nlen >> 8) & 255);
            for (int32_t k = 0; k < blen; ++k) {
                out[op + k] = buf[pos + k];
            }
            op += blen;
            pos += blen;
        }
    }

    if (op + 4 > out_cap) return -1;
    int64_t adler = adler32_update_fast(1, buf, n);
    out[op++] = static_cast<uint8_t>((adler >> 24) & 255);
    out[op++] = static_cast<uint8_t>((adler >> 16) & 255);
    out[op++] = static_cast<uint8_t>((adler >> 8) & 255);
    out[op++] = static_cast<uint8_t>(adler & 255);
    return op;
}

static int32_t decode_zlib_stored(const uint8_t* enc, int32_t enc_len, uint8_t* dec, int32_t dec_cap) {
    if (enc_len < 6) return -1;
    int64_t cmf = static_cast<int64_t>(enc[0]);
    int64_t flg = static_cast<int64_t>(enc[1]);
    if ((cmf & 15) != 8) return -1;
    if (((cmf * 256 + flg) % 31) != 0) return -1;
    if ((flg & 32) != 0) return -1;

    int32_t pos = 2;
    int32_t end_blocks = enc_len - 4;
    int32_t dp = 0;
    bool done = false;
    while (!done) {
        if (pos + 5 > end_blocks) return -1;
        int64_t hdr = static_cast<int64_t>(enc[pos]);
        int64_t bfinal = hdr & 1;
        int64_t btype = (hdr >> 1) & 3;
        if (btype != 0) return -1;
        int32_t blen = static_cast<int32_t>(enc[pos + 1]) | (static_cast<int32_t>(enc[pos + 2]) << 8);
        int32_t nlen = static_cast<int32_t>(enc[pos + 3]) | (static_cast<int32_t>(enc[pos + 4]) << 8);
        if ((blen ^ nlen) != 65535) return -1;
        pos += 5;
        if (pos + blen > end_blocks) return -1;
        if (dp + blen > dec_cap) return -1;
        for (int32_t k = 0; k < blen; ++k) {
            dec[dp + k] = enc[pos + k];
        }
        dp += blen;
        pos += blen;
        if (bfinal == 1) done = true;
    }
    if (pos != end_blocks) return -1;

    int64_t trailer = (static_cast<int64_t>(enc[pos]) << 24) |
                      (static_cast<int64_t>(enc[pos + 1]) << 16) |
                      (static_cast<int64_t>(enc[pos + 2]) << 8) |
                      static_cast<int64_t>(enc[pos + 3]);
    int64_t actual = adler32_update_fast(1, dec, dp);
    if (actual != trailer) return -1;
    return dp;
}

static bool buffers_equal(const uint8_t* a, const uint8_t* b, int32_t n) {
    for (int32_t i = 0; i < n; ++i) {
        if (a[i] != b[i]) return false;
    }
    return true;
}

static bool verify_obligation_bounds() {
    int32_t op = 2;
    int32_t pos = 0;
    while (pos < BUF_LEN) {
        int32_t rem = BUF_LEN - pos;
        int32_t blen = rem > BLOCK_SIZE ? BLOCK_SIZE : rem;
        if (pos < 0 || pos + blen > BUF_LEN) return false;
        if (op < 0 || op + 5 + blen + 4 > ENC_CAP) return false;
        op += 5 + blen;
        pos += blen;
    }
    return (pos == BUF_LEN) && (op + 4 == 65562) && (op + 4 <= ENC_CAP);
}

static bool verify_obligation_modular_invariant() {
    int64_t w1 = 65520;
    int64_t w2 = 65520;
    for (int32_t k = 0; k < NMAX; ++k) {
        w1 += 255;
        w2 += w1;
    }
    if (w1 != 1481280 || w2 >= 4294967296LL) return false;
    int64_t r1 = barrett_mod65521(w1);
    int64_t r2 = barrett_mod65521(w2);
    if (r1 < 0 || r1 >= ADLER_BASE || r2 < 0 || r2 >= ADLER_BASE) return false;
    return (r1 == w1 % ADLER_BASE) && (r2 == w2 % ADLER_BASE);
}

static bool verify_obligation_barrett_equiv(uint8_t* buf) {
    for (int64_t x = 0; x <= 1481280; ++x) {
        int64_t r = barrett_mod65521(x);
        if (r != (x % ADLER_BASE) || r < 0 || r >= ADLER_BASE) return false;
    }
    for (int64_t hi = 4294900000LL; hi <= 4294967295LL; ++hi) {
        int64_t r = barrett_mod65521(hi);
        if (r != (hi % ADLER_BASE) || r < 0 || r >= ADLER_BASE) return false;
    }
    fill_corpus_block(PRNG_SEED0, buf, BUF_LEN);
    const int32_t sizes[] = {0, 1, 5551, 5552, 5553, 65536};
    for (int32_t sz : sizes) {
        if (adler32_update_fast(1, buf, sz) != adler32_ref(buf, sz)) return false;
    }
    return adler32_update_fast(1, buf, BUF_LEN) == 2040763344LL;
}

static bool verify_obligation_roundtrip(uint8_t* buf, uint8_t* enc, uint8_t* dec) {
    fill_corpus_block(PRNG_SEED0, buf, BUF_LEN);
    const int32_t lens[] = {0, 1, 16383, 16384, 16385, 65536};
    for (int32_t len : lens) {
        int32_t elen = encode_zlib_stored(buf, len, enc, ENC_CAP);
        if (elen < 11) return false;
        int32_t dlen = decode_zlib_stored(enc, elen, dec, BUF_LEN);
        if (dlen != len || !buffers_equal(buf, dec, len)) return false;
    }
    int32_t elen64 = encode_zlib_stored(buf, BUF_LEN, enc, ENC_CAP);
    if (elen64 != 65562) return false;
    enc[5] ^= 1;
    if (decode_zlib_stored(enc, elen64, dec, BUF_LEN) != -1) return false;
    enc[5] ^= 1;
    enc[elen64 - 1] ^= 1;
    if (decode_zlib_stored(enc, elen64, dec, BUF_LEN) != -1) return false;
    enc[elen64 - 1] ^= 1;
    return true;
}

static int run_verify_mode() {
    std::vector<uint8_t> buf(BUF_LEN), enc(ENC_CAP), dec(BUF_LEN);
    bool ok = verify_obligation_bounds() &&
              verify_obligation_modular_invariant() &&
              verify_obligation_barrett_equiv(buf.data()) &&
              verify_obligation_roundtrip(buf.data(), enc.data(), dec.data());
    if (!ok) {
        std::cout << "WORKLOAD=adler32_roundtrip MODE=verify VERIFIED=0\n";
        return 1;
    }
    std::cout << "WORKLOAD=adler32_roundtrip MODE=verify OBLIGATIONS=4/4 VERIFIED=1\n";
    return 0;
}

static int run_bench_mode(int64_t iters) {
    if (iters < 1) return 2;
    std::vector<uint8_t> buf(BUF_LEN), enc(ENC_CAP), dec(BUF_LEN);
    int64_t state = 1;
    int64_t seed = PRNG_SEED0;
    bool ok = true;
    for (int64_t it = 0; it < iters; ++it) {
        seed = fill_corpus_block(seed, buf.data(), BUF_LEN);
        int32_t elen = encode_zlib_stored(buf.data(), BUF_LEN, enc.data(), ENC_CAP);
        if (elen != 65562) ok = false;
        int32_t dlen = decode_zlib_stored(enc.data(), elen, dec.data(), BUF_LEN);
        if (dlen != BUF_LEN || !buffers_equal(buf.data(), dec.data(), BUF_LEN)) ok = false;
        state = adler32_update_fast(state, dec.data(), BUF_LEN);
        if (it == 0 && state != 2040763344LL) ok = false;
    }

    if (iters == 1 && state != 2040763344LL) ok = false;
    if (iters == 8 && state != 1710966212LL) ok = false;
    if (iters == 16 && state != 1136594567LL) ok = false;
    if (iters == 64 && state != 4167149232LL) ok = false;
    if (iters == 128 && state != 50600257LL) ok = false;
    if (iters == 256 && state != 1962244330LL) ok = false;

    if (!ok) {
        std::cout << "WORKLOAD=adler32_roundtrip VERIFIED=0\n";
        return 1;
    }
    std::cout << "WORKLOAD=adler32_roundtrip CHECKSUM=" << state
              << " BYTES=" << (iters * BUF_LEN) << " VERIFIED=1\n";
    return 0;
}

int main(int argc, char** argv) {
    if (argc >= 2) {
        if (std::strcmp(argv[1], "--verify") == 0) {
            return run_verify_mode();
        }
        if (std::strcmp(argv[1], "--bench") == 0) {
            int64_t iters = (argc >= 3) ? std::atoll(argv[2]) : 64;
            return run_bench_mode(iters);
        }
    }
    return run_bench_mode(64);
}
