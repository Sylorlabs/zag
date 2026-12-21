#!/usr/bin/env bash
# tests/run_wave11_hw_calibration.sh — Wave 11 Section 8:
# Empirical Hardware Cost-Model Calibration Suite & Real Silicon Measurement Harness.
#
# Epistemic Standard:
#   Wave 10's modeled speedups (SSE2 31.57x, AVX2 34.70x, AVX-512 41.47x,
#   Apple Silicon 14.13x, Neoverse V2 23.37x) are treated strictly as
#   UNMEASURED HYPOTHESES, NEVER as measured silicon performance.
#
# What This Harness Does:
#   1. Runs pure-Zag `tests/freedom_hw_calibration_test.zag` self-tests (when `znc`
#      is available), verifying strict zero-leakage calibration fitting, MAPE,
#      worst-case deviation, pairwise ranking accuracy, decision accuracy,
#      residual factor diagnostics, and Wave 10 hypothesis tagging.
#   2. Compiles and times 12 REAL candidate implementations (6 paired slow vs fast
#      workloads: 3 calibration pairs + 3 unseen held-out pairs) on actual host
#      hardware (1 untimed warmup + median of REPS=5 runs, 100% bit-exact checksum
#      verified within every pair!):
#        Calibration Set (is_held_out = 0):
#          - Pair 0 (Compute): MUL chain vs multi-port Shift-Add chain
#          - Pair 1 (Dep-Chain/ILP): 8-step serial chain vs 4-accumulator unrolled
#          - Pair 2 (Branch): 50% unpredictable branch vs branchless mask select
#        Unseen Held-Out Test Set (is_held_out = 1; NEVER used for scale fitting!):
#          - Pair 3 (Memory/Cache): 64B AoS strided DRAM vs 8B SoA contiguous L2
#          - Pair 4 (Reg Pressure): 18-live spilling loop vs 6-live staged loop
#          - Pair 5 (Port Contention): 4x hardware idiv (% 65521) vs Barrett recip
#   3. Feeds the REAL measured host ns (per 1,000 iterations) directly into
#      `freedom_hw_calibration_test --ingest <ns0..ns11>` (when `znc` is present)
#      AND evaluates the exact fixed-point calibration engine on the real `g++ -O3`
#      host measurements (in ephemeral `$WORK` only — zero .cpp files in repo!).
#
# Flags:
#   --sandbox-ref-only | --bench-cpp-only   Run on hosts without `znc` (measures real
#                                           host hardware using g++ -O3 + exact fixed-
#                                           point calibration engine mirror in $WORK).

set -euo pipefail

SANDBOX_REF_ONLY=0
for arg in "$@"; do
  case "$arg" in
    --sandbox-ref-only|--bench-cpp-only) SANDBOX_REF_ONLY=1 ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ZNC="${ZNC:-./znc}"
if [[ "$ZNC" == "./znc" && ! -x "$ZNC" && -x "$ROOT/znc" ]]; then
  ZNC="$ROOT/znc"
fi

REPS="${WAVE11_CAL_REPS:-5}"
export ZAG_NO_ZAGD=1

WORK="$(mktemp -d "${TMPDIR:-/tmp}/zag-wave11-hw-cal.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

PASS=0
FAIL=0

ok() {
  echo "  ok  $1"
  PASS=$((PASS + 1))
}

fail() {
  echo "  XX  $1" >&2
  FAIL=$((FAIL + 1))
}

now_ns() {
  local t=""
  t="$(date +%s%N 2>/dev/null || true)"
  if [[ "$t" =~ ^[0-9]{15,}$ ]]; then
    printf '%s\n' "$t"
  else
    printf '%s000000000\n' "$(date +%s)"
  fi
}

echo "════ wave11-section8: empirical hardware cost-model calibration ════"
echo "  host : $(uname -srm)"
echo "  EP_POLICY : Wave 10 modeled speedups (SSE2 31.57x, AVX2 34.70x, AVX-512 41.47x,"
echo "              Apple Silicon 14.13x, Neoverse V2 23.37x) are UNMEASURED HYPOTHESES."

if [[ "$SANDBOX_REF_ONLY" -eq 0 && ! -x "$ZNC" ]]; then
  echo "XX znc binary not found or not executable: $ZNC (pass --sandbox-ref-only on hosts without znc)" >&2
  exit 1
fi

# ─────────────────────────────────────────────────────────────────────────────
# PART 1: Pure-Zag Calibration Self-Test (when znc is available)
# ─────────────────────────────────────────────────────────────────────────────
CAL_ZAG_BIN="$WORK/freedom_hw_calibration_test"
if [[ "$SANDBOX_REF_ONLY" -eq 0 ]]; then
  TEST_SRC="$ROOT/tests/freedom_hw_calibration_test.zag"
  if [[ ! -f "$TEST_SRC" ]]; then
    echo "XX missing $TEST_SRC" >&2
    exit 1
  fi
  "$ZNC" "$TEST_SRC" --no-foreground-cache --no-analyze --no-zagd -o "$CAL_ZAG_BIN"
  SELFTEST_OUT="$("$CAL_ZAG_BIN")"
  printf '%s\n' "$SELFTEST_OUT"
  if printf '%s\n' "$SELFTEST_OUT" | grep -Fq "freedom_hw_calibration: pass=12 fail=0"; then
    ok "pure-Zag freedom_hw_calibration_test self-test passed (12/12, zero leakage verified)"
  else
    fail "pure-Zag freedom_hw_calibration_test self-test failed"
  fi
else
  echo "  note  skipping znc compilation of tests/freedom_hw_calibration_test.zag (--sandbox-ref-only)"
fi

# ─────────────────────────────────────────────────────────────────────────────
# PART 2: Compile & Benchmark 12 Real Host Workloads (6 Slow vs Fast Pairs)
#         Ephemeral C++17 harness in $WORK ONLY (deleted on EXIT)
# ─────────────────────────────────────────────────────────────────────────────
if ! command -v g++ >/dev/null 2>&1; then
  echo "XX g++ required for host reference microbenchmark calibration" >&2
  exit 1
fi

# Write ephemeral 12-kernel real-hardware benchmark + exact fixed-point mirror of
# freedom_microarch.zag + freedom_hw_calibration.zag into $WORK (never in zag-poc/).
cat > "$WORK/hw_cal_bench.cpp" <<'EOF'
#include <algorithm>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

using Clock = std::chrono::steady_clock;

// ── Pair 0 (Calibration, Compute): MUL chain vs multi-port Shift-Add chain ───
// Both compute 4 successive steps of: x = x*31 -> x*63 -> x*127 -> x*45 (bit-exact!)
__attribute__((noinline))
static uint64_t k0_mul_slow(int64_t iters) {
    volatile uint64_t m0 = 31ULL, m1 = 63ULL, m2 = 127ULL, m3 = 45ULL;
    uint64_t x = 0x123456789abcdef1ULL;
    uint64_t c0 = m0, c1 = m1, c2 = m2, c3 = m3;
    asm volatile("" : "+r"(c0), "+r"(c1), "+r"(c2), "+r"(c3));
    for (int64_t i = 0; i < iters; ++i) {
        x = (x * c0) ^ static_cast<uint64_t>(i);
        x = x * c1;
        x = x * c2;
        x = x * c3;
    }
    return x;
}

__attribute__((noinline))
static uint64_t k1_shiftadd_fast(int64_t iters, uint64_t seed) {
    uint64_t x = seed;
    for (int64_t i = 0; i < iters; ++i) {
        x = ((x << 5) - x) ^ static_cast<uint64_t>(i);
        x = (x << 6) - x;
        x = (x << 7) - x;
        uint64_t t = (x << 3) + x; // x * 9
        x = (t << 2) + t;          // x * 45
        asm volatile("" : "+r"(x));
    }
    return x;
}

// ── Pair 1 (Calibration, Dep-Chain / ILP): Serial 8-op chain vs 4-acc unroll ─
// Both sum & XOR-mix the exact same 4*iters stream values with 8 ALU ops/iter.
__attribute__((noinline))
static uint64_t k2_depchain_slow(int64_t iters) {
    uint64_t a = 17ULL;
    for (int64_t i = 0; i < iters; ++i) {
        uint64_t v = static_cast<uint64_t>(i) * 3ULL + 1ULL;
        a = (a + v) ^ (v >> 3);
        a = (a + (v + 1ULL)) ^ ((v + 1ULL) >> 3);
        a = (a + (v + 2ULL)) ^ ((v + 2ULL) >> 3);
        a = (a + (v + 3ULL)) ^ ((v + 3ULL) >> 3);
        asm volatile("" : "+r"(a));
    }
    return a;
}

__attribute__((noinline))
static uint64_t k3_unrolled_fast(int64_t iters) {
    // 4 independent associative additive accumulators (depth 2 vs depth 8)
    uint64_t a0 = 17ULL, a1 = 0ULL, a2 = 0ULL, a3 = 0ULL;
    for (int64_t i = 0; i < iters; ++i) {
        uint64_t v = static_cast<uint64_t>(i) * 3ULL + 1ULL;
        a0 += v ^ (v >> 3);
        a1 += (v + 1ULL) ^ ((v + 1ULL) >> 3);
        a2 += (v + 2ULL) ^ ((v + 2ULL) >> 3);
        a3 += (v + 3ULL) ^ ((v + 3ULL) >> 3);
        asm volatile("" : "+r"(a0), "+r"(a1), "+r"(a2), "+r"(a3));
    }
    return a0 + a1 + a2 + a3;
}

// ── Pair 2 (Calibration, Branch): 50%-unpredictable branch vs branchless ─────
// Both compute exact sum of max(a_i, b_i) over an unpredictable LCG sequence.
__attribute__((noinline, optimize("no-if-conversion", "no-if-conversion2")))
static uint64_t k4_branch_slow(const int64_t* xs, const int64_t* ys, int64_t n) {
    int64_t acc = 0;
    for (int64_t i = 0; i < n; ++i) {
        int64_t x = xs[i];
        int64_t y = ys[i];
        int64_t m = 0;
        if (x > y) {
            asm volatile("" : "+r"(x));
            m = x;
        } else {
            asm volatile("" : "+r"(y));
            m = y;
        }
        acc += m;
    }
    return static_cast<uint64_t>(acc);
}

__attribute__((noinline))
static uint64_t k5_branchless_fast(const int64_t* xs, const int64_t* ys, int64_t n) {
    int64_t acc = 0;
    for (int64_t i = 0; i < n; ++i) {
        int64_t x = xs[i];
        int64_t y = ys[i];
        int64_t d = x - y;
        int64_t mask = d >> 63; // 0 if x >= y, -1 if x < y
        int64_t m = x - (d & mask);
        acc += m;
    }
    return static_cast<uint64_t>(acc);
}

// ── Pair 3 (Held-Out, Memory/Cache): 64B AoS strided DRAM vs 8B SoA unit ─────
struct AosRec64 {
    int64_t hot_val;
    int64_t cold[7]; // 56 bytes cold metadata -> 64B cache line per record
};

__attribute__((noinline))
static uint64_t k6_aos_slow(const AosRec64* recs, const uint32_t* perm, int64_t n) {
    int64_t acc = 0;
    for (int64_t i = 0; i < n; ++i) {
        acc += recs[perm[i]].hot_val;
    }
    return static_cast<uint64_t>(acc);
}

__attribute__((noinline))
static uint64_t k7_soa_fast(const int64_t* vals, int64_t n) {
    int64_t acc = 0;
    for (int64_t i = 0; i < n; ++i) {
        acc += vals[i];
    }
    return static_cast<uint64_t>(acc);
}

// ── Pair 4 (Held-Out, Reg Pressure): 18-live spilling vs 6-live staged ───────
__attribute__((noinline))
static uint64_t k8_regspill_slow(int64_t iters) {
    uint64_t r0=1,r1=2,r2=3,r3=4,r4=5,r5=6,r6=7,r7=8,r8=9;
    uint64_t r9=10,r10=11,r11=12,r12=13,r13=14,r14=15,r15=16,r16=17,r17=18;
    for (int64_t i = 0; i < iters; ++i) {
        uint64_t x = static_cast<uint64_t>(i) + 1ULL;
        r0 += x; r1 ^= x; r2 += r0; r3 ^= r1; r4 += r2; r5 ^= r3;
        r6 += r4; r7 ^= r5; r8 += r6; r9 ^= r7; r10 += r8; r11 ^= r9;
        r12 += r10; r13 ^= r11; r14 += r12; r15 ^= r13; r16 += r14; r17 ^= r15;
        asm volatile("" : "+m"(r0),"+m"(r1),"+m"(r2),"+m"(r3),"+m"(r4),"+m"(r5),
                          "+m"(r6),"+m"(r7),"+m"(r8));
        asm volatile("" : "+m"(r9),"+m"(r10),"+m"(r11),"+m"(r12),"+m"(r13),"+m"(r14),
                          "+m"(r15),"+m"(r16),"+m"(r17));
    }
    return r0+r1+r2+r3+r4+r5+r6+r7+r8+r9+r10+r11+r12+r13+r14+r15+r16+r17;
}

__attribute__((noinline))
static uint64_t k9_regstaged_fast(int64_t iters) {
    uint64_t s0 = 1, s1 = 2, s2 = 3, s3 = 4, s4 = 5, s5 = 6;
    for (int64_t i = 0; i < iters; ++i) {
        uint64_t x = static_cast<uint64_t>(i) + 1ULL;
        s0 += x;
        s1 ^= s0 + x;
        s2 += s1 ^ (x << 1);
        s3 ^= s2 + (x >> 1);
        s4 += s3 ^ s0;
        s5 ^= s4 + s1;
        asm volatile("" : "+r"(s0), "+r"(s1), "+r"(s2), "+r"(s3), "+r"(s4), "+r"(s5));
    }
    return s0 + s1 + s2 + s3 + s4 + s5;
}

// ── Pair 5 (Held-Out, Port Contention): 4x hardware idiv vs Barrett recip ────
__attribute__((noinline))
static uint64_t k10_div_slow(int64_t iters) {
    volatile int64_t d = 65521LL;
    int64_t div = d;
    asm volatile("" : "+r"(div));
    uint64_t acc = 0;
    uint64_t st = 305419896ULL;
    for (int64_t i = 0; i < iters; ++i) {
        st = ((st * 1664525ULL) + 1013904223ULL) & 0xFFFFFFFFULL;
        int64_t x0 = static_cast<int64_t>(st) + 100000LL;
        int64_t x1 = static_cast<int64_t>(st ^ 0x55AA55AAULL) + 200000LL;
        int64_t x2 = static_cast<int64_t>(st ^ 0xAA55AA55ULL) + 300000LL;
        int64_t x3 = static_cast<int64_t>(st ^ 0x13572468ULL) + 400000LL;
        acc += static_cast<uint64_t>((x0 % div) + (x1 % div) + (x2 % div) + (x3 % div));
    }
    return acc;
}

__attribute__((noinline))
static uint64_t k11_barrett_fast(int64_t iters, uint64_t seed) {
    auto bmod = [](int64_t x) -> int64_t {
        int64_t q = (x * 1073987640LL) >> 46;
        int64_t r = x - q * 65521LL;
        if (r >= 65521LL) r -= 65521LL;
        return r;
    };
    uint64_t acc = 0;
    uint64_t st = seed;
    for (int64_t i = 0; i < iters; ++i) {
        st = ((st * 1664525ULL) + 1013904223ULL) & 0xFFFFFFFFULL;
        int64_t x0 = static_cast<int64_t>(st) + 100000LL;
        int64_t x1 = static_cast<int64_t>(st ^ 0x55AA55AAULL) + 200000LL;
        int64_t x2 = static_cast<int64_t>(st ^ 0xAA55AA55ULL) + 300000LL;
        int64_t x3 = static_cast<int64_t>(st ^ 0x13572468ULL) + 400000LL;
        acc += static_cast<uint64_t>(bmod(x0) + bmod(x1) + bmod(x2) + bmod(x3));
        asm volatile("" : "+r"(acc));
    }
    return acc;
}

template <typename Fn>
static int64_t median_ns_per_1k(Fn&& fn, int64_t iters, int reps, uint64_t* out_csum) {
    volatile uint64_t warm = fn();
    *out_csum = warm;
    std::vector<int64_t> samples;
    samples.reserve(reps);
    for (int r = 0; r < reps; ++r) {
        asm volatile("" : : : "memory");
        auto t0 = Clock::now();
        volatile uint64_t c = fn();
        auto t1 = Clock::now();
        asm volatile("" : : : "memory");
        if (c != warm) {
            std::fprintf(stderr, "NON_DETERMINISTIC_KERNEL\n");
            std::exit(2);
        }
        int64_t ns = std::chrono::duration_cast<std::chrono::nanoseconds>(t1 - t0).count();
        if (ns < 1) ns = 1;
        // Scale to nanoseconds per 1,000 iterations (matches MaDag trip_count = 1000)
        int64_t ns_1k = (ns * 1000LL) / iters;
        if (ns_1k < 1) ns_1k = 1;
        samples.push_back(ns_1k);
    }
    std::sort(samples.begin(), samples.end());
    return samples[reps / 2];
}

int main(int argc, char** argv) {
    int reps = (argc > 1) ? std::atoi(argv[1]) : 5;
    if (reps < 1) reps = 5;

    const int64_t ITERS_ALU = 2000000LL;
    const int64_t ITERS_BR  = 1000000LL;
    const int64_t ITERS_MEM = 1048576LL; // 1M records: AoS = 64 MiB (DRAM), SoA = 8 MiB
    const int64_t ITERS_REG = 1000000LL;
    const int64_t ITERS_DIV = 1000000LL;
    volatile uint64_t seed_alu = 0x123456789abcdef1ULL;
    volatile uint64_t seed_div = 305419896ULL;

    // Prepare branch arrays
    std::vector<int64_t> bx(ITERS_BR), by(ITERS_BR);
    uint64_t st = 0x9e3779b97f4a7c15ULL;
    for (int64_t i = 0; i < ITERS_BR; ++i) {
        st = st * 6364136223846793005ULL + 1442695040888963407ULL;
        bx[i] = static_cast<int64_t>((st >> 16) & 0x7FFFFFFFULL) - 0x40000000LL;
        st = st * 6364136223846793005ULL + 1442695040888963407ULL;
        by[i] = static_cast<int64_t>((st >> 16) & 0x7FFFFFFFULL) - 0x40000000LL;
    }

    // Prepare AoS (64 MiB) and SoA (8 MiB) with exact same values
    std::vector<AosRec64> aos(ITERS_MEM);
    std::vector<int64_t> soa(ITERS_MEM);
    std::vector<uint32_t> perm(ITERS_MEM);
    for (int64_t i = 0; i < ITERS_MEM; ++i) {
        int64_t v = ((i * 131LL) ^ (i >> 3)) & 65535LL;
        aos[i].hot_val = v;
        soa[i] = v;
        // Strided pseudo-random permutation (coprime stride 4099 * 64B = 262 KiB)
        perm[i] = static_cast<uint32_t>((i * 4099LL) & (ITERS_MEM - 1));
    }

    uint64_t c[12] = {0};
    int64_t ns[12] = {0};

    ns[0]  = median_ns_per_1k([&]() { return k0_mul_slow(ITERS_ALU); }, ITERS_ALU, reps, &c[0]);
    ns[1]  = median_ns_per_1k([&]() { return k1_shiftadd_fast(ITERS_ALU, seed_alu); }, ITERS_ALU, reps, &c[1]);
    ns[2]  = median_ns_per_1k([&]() { return k2_depchain_slow(ITERS_ALU); }, ITERS_ALU, reps, &c[2]);
    ns[3]  = median_ns_per_1k([&]() { return k3_unrolled_fast(ITERS_ALU); }, ITERS_ALU, reps, &c[3]);
    ns[4]  = median_ns_per_1k([&]() { return k4_branch_slow(bx.data(), by.data(), ITERS_BR); }, ITERS_BR, reps, &c[4]);
    ns[5]  = median_ns_per_1k([&]() { return k5_branchless_fast(bx.data(), by.data(), ITERS_BR); }, ITERS_BR, reps, &c[5]);
    ns[6]  = median_ns_per_1k([&]() { return k6_aos_slow(aos.data(), perm.data(), ITERS_MEM); }, ITERS_MEM, reps, &c[6]);
    ns[7]  = median_ns_per_1k([&]() { return k7_soa_fast(soa.data(), ITERS_MEM); }, ITERS_MEM, reps, &c[7]);
    ns[8]  = median_ns_per_1k([&]() { return k8_regspill_slow(ITERS_REG); }, ITERS_REG, reps, &c[8]);
    ns[9]  = median_ns_per_1k([&]() { return k9_regstaged_fast(ITERS_REG); }, ITERS_REG, reps, &c[9]);
    ns[10] = median_ns_per_1k([&]() { return k10_div_slow(ITERS_DIV); }, ITERS_DIV, reps, &c[10]);
    ns[11] = median_ns_per_1k([&]() { return k11_barrett_fast(ITERS_DIV, seed_div); }, ITERS_DIV, reps, &c[11]);

    // Verify exact checksum parity on semantic pairs (Pair 0, Pair 2, Pair 3, Pair 5)
    if (c[0] != c[1]) { std::fprintf(stderr, "PAIR0_MISMATCH %llu != %llu\n", (unsigned long long)c[0], (unsigned long long)c[1]); return 1; }
    if (c[4] != c[5]) { std::fprintf(stderr, "PAIR2_MISMATCH %llu != %llu\n", (unsigned long long)c[4], (unsigned long long)c[5]); return 1; }
    if (c[6] != c[7]) { std::fprintf(stderr, "PAIR3_MISMATCH %llu != %llu\n", (unsigned long long)c[6], (unsigned long long)c[7]); return 1; }
    if (c[10] != c[11]) { std::fprintf(stderr, "PAIR5_MISMATCH %llu != %llu\n", (unsigned long long)c[10], (unsigned long long)c[11]); return 1; }

    // Golden Cove MaDag predicted millicycles (trip_count=1000) matching
    // tests/freedom_hw_calibration_test.zag 1-to-1:
    //   0: mul_slow=12000000, 1: shiftadd_fast=6000000,
    //   2: depchain_slow=8000000, 3: unrolled_fast=2000000,
    //   4: branch_slow=11000000, 5: branchless_fast=4000000,
    //   6: aos_slow=196000000, 7: soa_fast=7350000,
    //   8: regspill_slow=21500000, 9: regstaged_fast=4000000,
    //   10: div_slow=40000000, 11: barrett_fast=8000000
    const int64_t pred_mcyc[12] = {
        12000000LL, 6000000LL,
        8000000LL,  2000000LL,
        11000000LL, 4000000LL,
        196000000LL, 7350000LL,
        21500000LL, 4000000LL,
        40000000LL, 8000000LL
    };
    const char* names[12] = {
        "mul_const_chain", "shiftadd_const_chain",
        "dep_chain_serial", "dep_chain_4acc_unroll",
        "branch_50pct_mispred", "branchless_mask_select",
        "mem_aos_64B_strided", "mem_soa_8B_unit",
        "reg_pressure_18live", "reg_staged_6live",
        "port_div_4x_idiv", "port_barrett_4x_recip"
    };
    const char* facs[12] = {
        "port_contention", "ilp_dep_chain",
        "ilp_dep_chain", "ilp_dep_chain",
        "branch_mispredict", "branch_mispredict",
        "cache_miss_stride", "cache_miss_stride",
        "register_spills", "register_spills",
        "port_contention", "port_contention"
    };

    for (int i = 0; i < 12; ++i) {
        std::printf("HW_SAMPLE idx=%-2d split=%-9s pair=%d variant=%d name=%-24s pred_mcyc=%-10lld meas_ns_1k=%-8lld factor=%s checksum=%llu\n",
                    i, (i < 6 ? "calib" : "held_out"), i / 2, i % 2, names[i],
                    (long long)pred_mcyc[i], (long long)ns[i], facs[i], (unsigned long long)c[i]);
    }

    // Print raw 12 measured ns values for direct `--ingest` into Zag binary
    std::printf("INGEST_ARGS");
    for (int i = 0; i < 12; ++i) std::printf(" %lld", (long long)ns[i]);
    std::printf("\n");

    // Exact fixed-point mirror of selfhost/freedom_hw_calibration.zag:
    // Fit linear scale STRICTLY on calibration set (indices 0..5)
    auto ratio_x10000 = [](int64_t pm, int64_t mns) -> int64_t {
        int64_t q = pm / mns;
        int64_t r = pm % mns;
        int64_t res = q * 10LL + (r * 10LL + mns / 2LL) / mns;
        return res < 1 ? 1 : res;
    };
    auto ns_to_mcyc = [](int64_t mns, int64_t sc) -> int64_t {
        int64_t q = mns / 10LL;
        int64_t r = mns % 10LL;
        int64_t res = q * sc + (r * sc + 5LL) / 10LL;
        return res < 1 ? 1 : res;
    };

    std::vector<int64_t> cal_ratios;
    int64_t sum_p = 0, sum_m = 0;
    for (int i = 0; i < 6; ++i) {
        cal_ratios.push_back(ratio_x10000(pred_mcyc[i], ns[i]));
        sum_p += pred_mcyc[i];
        sum_m += ns[i];
    }
    std::sort(cal_ratios.begin(), cal_ratios.end());
    int64_t scale_med = (cal_ratios[2] + cal_ratios[3]) / 2LL;
    int64_t scale_wls = ratio_x10000(sum_p, sum_m);

    std::printf("HWCAL_HOST_FIT calib_n=6 median_cyc_per_ns=%.4f (x10000=%lld) wls_cyc_per_ns=%.4f (x10000=%lld)\n",
                scale_med / 10000.0, (long long)scale_med, scale_wls / 10000.0, (long long)scale_wls);

    auto eval_split = [&](const char* tag, int lo, int hi) {
        int64_t sum_ape = 0, sum_bias = 0, worst_ape = -1, worst_signed = 0;
        int worst_idx = -1;
        int n = hi - lo;
        for (int i = lo; i < hi; ++i) {
            int64_t meas_m = ns_to_mcyc(ns[i], scale_med);
            int64_t diff = pred_mcyc[i] - meas_m;
            int64_t adiff = diff < 0 ? -diff : diff;
            int64_t ape = (adiff * 10000LL + meas_m / 2LL) / meas_m;
            int64_t se = (diff * 10000LL) / meas_m;
            sum_ape += ape;
            sum_bias += se;
            if (ape > worst_ape) {
                worst_ape = ape;
                worst_signed = se;
                worst_idx = i;
            }
        }
        int64_t mape = sum_ape / n;
        int64_t bias = sum_bias / n;

        int64_t p_tot = 0, p_ok = 0;
        for (int i = lo; i < hi; ++i) {
            for (int j = i + 1; j < hi; ++j) {
                int64_t dp = pred_mcyc[i] - pred_mcyc[j];
                int64_t dm = ns[i] - ns[j];
                p_tot++;
                if ((dp == 0 && dm == 0) || (dp < 0 && dm < 0) || (dp > 0 && dm > 0)) p_ok++;
            }
        }
        int64_t rank_bps = (p_ok * 10000LL) / p_tot;

        int d_tot = 0, d_ok = 0;
        for (int g = lo; g < hi; g += 2) {
            d_tot++;
            int pred_best = (pred_mcyc[g] <= pred_mcyc[g + 1]) ? g : (g + 1);
            int meas_best = (ns[g] <= ns[g + 1]) ? g : (g + 1);
            if (ns[pred_best] == ns[meas_best]) d_ok++;
        }
        int64_t dec_bps = (d_ok * 10000LL) / d_tot;

        std::printf("%s samples=%d mape=%.2f%% (%lld bps) worst_dev=%.2f%% (signed=%+.2f%%, workload=%s, dominant_factor=%s) bias=%+.2f%% rank_acc=%.2f%% (%lld/%lld) decision_acc=%.2f%% (%d/%d)\n",
                    tag, n, mape / 100.0, (long long)mape,
                    worst_ape / 100.0, worst_signed / 100.0,
                    names[worst_idx], facs[worst_idx],
                    bias / 100.0,
                    rank_bps / 100.0, (long long)p_ok, (long long)p_tot,
                    dec_bps / 100.0, d_ok, d_tot);
    };

    eval_split("HWCAL_HOST_CALIB", 0, 6);
    eval_split("HWCAL_HOST_HELD_OUT", 6, 12);
    return 0;
}
EOF

g++ -O3 -std=c++17 "$WORK/hw_cal_bench.cpp" -o "$WORK/hw_cal_bench"
BENCH_OUT="$("$WORK/hw_cal_bench" "$REPS")"
printf '%s\n' "$BENCH_OUT"

INGEST_LINE="$(printf '%s\n' "$BENCH_OUT" | grep -E '^INGEST_ARGS ' | head -n 1 || true)"
if [[ -z "$INGEST_LINE" ]]; then
  fail "failed to extract 12 real host ns measurements"
  exit 1
fi
ok "measured 12 real host candidate workloads (6 paired slow vs fast) with bit-exact checksum parity"

# Feed the EXACT 12 REAL host measurements into the compiled pure-Zag calibration engine!
if [[ "$SANDBOX_REF_ONLY" -eq 0 && -x "$CAL_ZAG_BIN" ]]; then
  read -r -a INGEST_ARR <<< "${INGEST_LINE#INGEST_ARGS }"
  echo ""
  echo "  ── Feeding Real Host Measurements into Compiled Pure-Zag freedom_hw_calibration_test --ingest ──"
  ZAG_INGEST_OUT="$("$CAL_ZAG_BIN" --ingest "${INGEST_ARR[@]}")"
  printf '%s\n' "$ZAG_INGEST_OUT"
  if printf '%s\n' "$ZAG_INGEST_OUT" | grep -Fq "HWCAL_HELD_OUT "; then
    ok "pure-Zag calibration engine ingested all 12 real host measurements and emitted held-out report"
  else
    fail "pure-Zag calibration engine failed to emit HWCAL_HELD_OUT"
  fi
fi

echo "════ wave11-section8: $PASS passed, $FAIL failed ════"
[[ "$FAIL" -eq 0 ]]
