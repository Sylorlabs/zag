// equiv_verify.cpp — Equivalent Workload 3 C++ Reference Baseline (-O3 and -O0)
// 6 Identical Proof-Checking & Algebraic Verification Obligations
//
// CLI:
//   (no args) / --verify : Run all 6 obligations once
//   --bench <iters>      : Run all 6 obligations <iters> times

#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <iostream>

static constexpr int64_t MASK48 = 281474976710655LL;

static inline int64_t mix_digest(int64_t d, int64_t v) {
    return (d * 131 + (v & MASK48) + 1) & MASK48;
}

static inline int64_t barrett_mod65521(int64_t x) {
    int64_t t1 = (x & 65535) + ((x >> 16) * 15);
    int64_t t2 = (t1 & 65535) + ((t1 >> 16) * 15);
    if (t2 >= 65521) t2 -= 65521;
    return t2;
}

static int64_t verify_ob1_mod_add() {
    int64_t acc = 0;
    for (int64_t a = 0; a < 251; ++a) {
        for (int64_t b = 0; b < 251; ++b) {
            int64_t lhs = (a + b) % 251;
            int64_t rhs = (b + a) % 251;
            if (lhs != rhs) return -1;
            int64_t c = (a * 37 + b * 17) % 251;
            int64_t al = ((a + b) % 251 + c) % 251;
            int64_t ar = (a + (b + c) % 251) % 251;
            if (al != ar) return -1;
            acc += al;
        }
    }
    for (int64_t a2 = 0; a2 < 65521; a2 += 257) {
        for (int64_t b2 = 0; b2 < 65521; b2 += 257) {
            int64_t lhs2 = (a2 + b2) % 65521;
            int64_t rhs2 = (b2 + a2) % 65521;
            if (lhs2 != rhs2) return -1;
            int64_t c2 = (a2 * 3 + b2 * 5) % 65521;
            int64_t al2 = ((a2 + b2) % 65521 + c2) % 65521;
            int64_t ar2 = (a2 + (b2 + c2) % 65521) % 65521;
            if (al2 != ar2) return -1;
            acc += al2;
        }
    }
    return acc;
}

static int64_t verify_ob2_dist_shift_add() {
    int64_t acc = 0;
    for (int64_t x = 0; x < 65536; ++x) {
        int64_t mul13 = x * 13;
        int64_t sa13 = (x << 3) + (x << 2) + x;
        if (mul13 != sa13) return -1;
        int64_t b = (x * 7 + 13) & 1023;
        int64_t c = (x * 11 + 29) & 1023;
        int64_t dl = x * (b + c);
        int64_t dr = x * b + x * c;
        if (dl != dr) return -1;
        acc += (mul13 ^ dl) & 65535;
    }
    const int64_t large[3] = {1000000LL, 1000000007LL, 1099511627775LL};
    for (int64_t lx : large) {
        if (lx * 13 != (lx << 3) + (lx << 2) + lx) return -1;
        acc += (lx * 13) & 65535;
    }
    return acc;
}

static int64_t verify_ob3_bitwise() {
    int64_t acc = 0;
    for (int64_t x = 0; x < 256; ++x) {
        for (int64_t y = 0; y < 256; ++y) {
            if (((x ^ y) ^ y) != x) return -1;
            if ((x & (x | y)) != x) return -1;
            if ((x | (x & y)) != x) return -1;
            acc += (x ^ y);
        }
    }
    const int64_t pats[6] = {
        0LL,
        1LL,
        384307168202282325LL,
        768614336404564650LL,
        1152921504606846975LL,
        81985529216486895LL,
    };
    for (int64_t px : pats) {
        for (int64_t py : pats) {
            if (((px ^ py) ^ py) != px) return -1;
            if ((px & (px | py)) != px) return -1;
            if ((px | (px & py)) != px) return -1;
            acc += (px ^ py) & 65535;
        }
    }
    return acc;
}

static int64_t verify_ob4_midpoint() {
    int64_t acc = 0;
    for (int64_t a = 0; a < 512; ++a) {
        for (int64_t b = 0; b < 512; ++b) {
            int64_t m_safe = (a & b) + ((a ^ b) >> 1);
            int64_t m_ref = (a + b) / 2;
            if (m_safe != m_ref) return -1;
            acc += m_safe;
        }
    }
    const int64_t bigs[3] = {1000000000LL, 1099511627776LL, 1152921504606846975LL};
    for (int64_t ba : bigs) {
        for (int64_t bb : bigs) {
            int64_t m_safe = (ba & bb) + ((ba ^ bb) >> 1);
            int64_t m_ref = (ba + bb) / 2;
            if (m_safe != m_ref) return -1;
            acc += m_safe & 65535;
        }
    }
    int64_t ov = 4611686018427387903LL;
    if (((ov & ov) + ((ov ^ ov) >> 1)) != ov) return -1;
    acc += ov & 65535;
    return acc;
}

static int64_t verify_ob5_barrett() {
    int64_t acc = 0;
    for (int64_t x = 0; x <= 1481280; ++x) {
        int64_t r = barrett_mod65521(x);
        if (r != (x % 65521) || r < 0 || r >= 65521) return -1;
        acc += r;
    }
    return acc;
}

static int64_t verify_ob6_loop_bounds() {
    int64_t acc = 0;
    const int64_t lens[9] = {0, 1, 2, 15, 16, 255, 256, 5552, 65536};
    for (int64_t n : lens) {
        int64_t i = 0;
        if (i < 0 || i > n) return -1;
        while (i < n) {
            if (i < 0 || i >= n) return -1;
            int64_t m_before = n - i;
            ++i;
            int64_t m_after = n - i;
            if (i < 0 || i > n) return -1;
            if (m_after < 0 || m_after >= m_before) return -1;
            acc += i & 255;
        }
        if (i != n) return -1;
    }
    return acc;
}

static int64_t run_all_once() {
    int64_t digest = 0;
    int64_t c1 = verify_ob1_mod_add();       if (c1 < 0) return -1; digest = mix_digest(digest, c1);
    int64_t c2 = verify_ob2_dist_shift_add(); if (c2 < 0) return -1; digest = mix_digest(digest, c2);
    int64_t c3 = verify_ob3_bitwise();       if (c3 < 0) return -1; digest = mix_digest(digest, c3);
    int64_t c4 = verify_ob4_midpoint();      if (c4 < 0) return -1; digest = mix_digest(digest, c4);
    int64_t c5 = verify_ob5_barrett();       if (c5 < 0) return -1; digest = mix_digest(digest, c5);
    int64_t c6 = verify_ob6_loop_bounds();   if (c6 < 0) return -1; digest = mix_digest(digest, c6);
    return digest;
}

int main(int argc, char** argv) {
    int64_t iters = 1;
    if (argc >= 2 && std::strcmp(argv[1], "--bench") == 0) {
        iters = (argc >= 3) ? std::atoll(argv[2]) : 5;
    }
    if (iters < 1) return 2;

    int64_t last_digest = 0;
    for (int64_t k = 0; k < iters; ++k) {
        last_digest = run_all_once();
        if (last_digest != 31920043327567LL) {
            std::cout << "WORKLOAD=equiv_verify OBLIGATIONS=0/6 VERIFIED=0\n";
            return 1;
        }
    }
    std::cout << "WORKLOAD=equiv_verify OBLIGATIONS=6/6 VERIFIED=1 DIGEST=" << last_digest << "\n";
    return 0;
}
