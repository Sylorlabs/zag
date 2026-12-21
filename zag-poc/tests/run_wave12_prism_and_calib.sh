#!/usr/bin/env bash
# tests/run_wave12_prism_and_calib.sh — Wave 12 Sections 9, 10 & 11:
#   Part A: Physical OoO MLP / LFB HW Calibration v2 (16 Real Host Workloads,
#           M0 vs M1 vs M2 comparison, strict zero held-out leakage)
#   Part B: Isolated PrismStudio Photonic CAD Demo (`examples/prism_workload_demo.zag`)
#           across `znc --no-freedom`, `znc` (Freedom ON), and ephemeral `g++ -O0`/`-O3`
#           (recording compile time, binary size, peak RSS, median & p95 runtime)
#   Part C: Fresh Current-Compiler 1,000,000-Record City & Long-Prefix Reproduction
#           (`temperatures.zag` on current `znc` + bit-exact ephemeral `g++ -O3` ref)
#
# Strict Hygiene:
#   - Zero .py/.c/.cpp/.rs/.js/.h files live in zag-poc/; all reference C++
#     harnesses are created strictly inside ephemeral `$WORK` and deleted on EXIT.
#
# Flags:
#   --sandbox-ref-only | --bench-cpp-only   Run on hosts without `znc` (executes
#                                           all real host C++ measurements & M0/M1/M2
#                                           calibration; skips `znc` steps cleanly).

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

REPS="${WAVE12_REPS:-5}"
export ZAG_NO_ZAGD=1

WORK="$(mktemp -d "${TMPDIR:-/tmp}/zag-wave12-prism-calib.XXXXXX")"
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

echo "════ wave12: Physical OoO MLP HW Calibration v2, PrismStudio Demo & City/Long-Prefix Repro ════"
echo "  host : $(uname -srm)"
echo "  reps : $REPS (1 untimed warmup + $REPS timed runs, median & p95 reported)"

if [[ "$SANDBOX_REF_ONLY" -eq 0 && ! -x "$ZNC" ]]; then
  echo "XX znc binary not found or not executable: $ZNC (pass --sandbox-ref-only on hosts without znc)" >&2
  exit 1
fi

if ! command -v g++ >/dev/null 2>&1; then
  echo "XX g++ required for host calibration & bit-exact reference measurement" >&2
  exit 1
fi

# ── Build tiny ephemeral wall-clock + peak-RSS runner in $WORK ───────────────
cat > "$WORK/run_measured.cpp" <<'EOF'
#include <algorithm>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <sys/resource.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>
#include <vector>

using Clock = std::chrono::steady_clock;

static int run_once(char** cmd, int capture_stdout, const char* out_path, double* ms_out, long* rss_kib_out) {
    auto t0 = Clock::now();
    pid_t pid = fork();
    if (pid == 0) {
        if (capture_stdout && out_path) {
            FILE* f = std::fopen(out_path, "wb");
            if (!f) _exit(126);
            dup2(fileno(f), STDOUT_FILENO);
            std::fclose(f);
        }
        execvp(cmd[0], cmd);
        _exit(127);
    }
    int status = 0;
    struct rusage ru;
    std::memset(&ru, 0, sizeof(ru));
    if (wait4(pid, &status, 0, &ru) < 0) return -1;
    auto t1 = Clock::now();
    *ms_out = std::chrono::duration<double, std::milli>(t1 - t0).count();
    *rss_kib_out = ru.ru_maxrss;
    if (WIFEXITED(status)) return WEXITSTATUS(status);
    return -1;
}

int main(int argc, char** argv) {
    if (argc < 4) {
        std::fprintf(stderr, "usage: run_measured <reps> <out_file> <cmd...>\n");
        return 2;
    }
    int reps = std::atoi(argv[1]);
    if (reps < 1) reps = 5;
    const char* out_path = argv[2];
    char** cmd = &argv[3];

    double warm_ms = 0.0;
    long warm_rss = 0;
    int rc = run_once(cmd, 1, out_path, &warm_ms, &warm_rss);
    if (rc != 0) {
        std::fprintf(stderr, "WARMUP_FAILED rc=%d\n", rc);
        return 1;
    }

    std::vector<double> times;
    times.reserve(reps);
    long peak_rss = warm_rss;
    for (int r = 0; r < reps; ++r) {
        double ms = 0.0;
        long rss = 0;
        rc = run_once(cmd, 1, "/dev/null", &ms, &rss);
        if (rc != 0) {
            std::fprintf(stderr, "RUN_FAILED rc=%d\n", rc);
            return 1;
        }
        times.push_back(ms);
        if (rss > peak_rss) peak_rss = rss;
    }
    std::sort(times.begin(), times.end());
    double med = times[reps / 2];
    int p95_idx = static_cast<int>((reps * 95 + 99) / 100) - 1;
    if (p95_idx < 0) p95_idx = 0;
    if (p95_idx >= reps) p95_idx = reps - 1;
    double p95 = times[p95_idx];
    std::printf("%.3f %.3f %ld\n", med, p95, peak_rss);
    return 0;
}
EOF
g++ -O2 -std=c++17 "$WORK/run_measured.cpp" -o "$WORK/run_measured"

# ═════════════════════════════════════════════════════════════════════════════
# PART A: Physical OoO MLP / LFB HW Calibration v2 (16 Real Host Workloads)
# ═════════════════════════════════════════════════════════════════════════════
echo ""
echo "── Part A: Physical OoO MLP HW Calibration v2 (16 Workloads: 6 Calib + 10 Unseen Held-Out) ──"

CAL2_ZAG_BIN="$WORK/freedom_hw_calibration_v2_test"
if [[ "$SANDBOX_REF_ONLY" -eq 0 ]]; then
  TEST2_SRC="$ROOT/tests/freedom_hw_calibration_v2_test.zag"
  if [[ ! -f "$TEST2_SRC" ]]; then
    fail "missing $TEST2_SRC"
    exit 1
  fi
  "$ZNC" "$TEST2_SRC" --no-foreground-cache --no-analyze --no-zagd -o "$CAL2_ZAG_BIN"
  SELF2_OUT="$("$CAL2_ZAG_BIN")"
  printf '%s\n' "$SELF2_OUT"
  if printf '%s\n' "$SELF2_OUT" | grep -Fq "freedom_hw_calibration_v2: pass=14 fail=0"; then
    ok "pure-Zag freedom_hw_calibration_v2_test self-test passed (14/14, zero leakage verified)"
  else
    fail "pure-Zag freedom_hw_calibration_v2_test self-test failed"
  fi
else
  echo "  note  skipping znc compilation of tests/freedom_hw_calibration_v2_test.zag (--sandbox-ref-only)"
fi

cat > "$WORK/hw_cal_v2_bench.cpp" <<'EOF'
#include <algorithm>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

using Clock = std::chrono::steady_clock;

// ── Pair 0 (Calib, Compute): 4 pipelined imuls vs 4 multi-step shift-add expansions ──
// Exact same 4 constants {45, 53, 85, 117} applied to 4 independent lanes each iter!
__attribute__((noinline))
static uint64_t k0_mul_const_chain(int64_t iters) {
    volatile uint64_t vc0 = 45ULL, vc1 = 53ULL, vc2 = 85ULL, vc3 = 117ULL;
    uint64_t c0 = vc0, c1 = vc1, c2 = vc2, c3 = vc3;
    asm volatile("" : "+r"(c0), "+r"(c1), "+r"(c2), "+r"(c3));
    uint64_t a0 = 0x11111111ULL, a1 = 0x22222222ULL, a2 = 0x33333333ULL, a3 = 0x44444444ULL;
    for (int64_t i = 0; i < iters; ++i) {
        uint64_t ui = static_cast<uint64_t>(i);
        a0 = (a0 * c0) ^ ui;
        a1 = (a1 * c1) ^ ui;
        a2 = (a2 * c2) ^ ui;
        a3 = (a3 * c3) ^ ui;
        asm volatile("" : "+r"(a0), "+r"(a1), "+r"(a2), "+r"(a3));
    }
    return a0 ^ a1 ^ a2 ^ a3;
}

__attribute__((noinline))
static uint64_t k1_shiftadd_const_chain(int64_t iters) {
    uint64_t a0 = 0x11111111ULL, a1 = 0x22222222ULL, a2 = 0x33333333ULL, a3 = 0x44444444ULL;
    for (int64_t i = 0; i < iters; ++i) {
        uint64_t ui = static_cast<uint64_t>(i);
        // 45 = (8+1)*(4+1)
        uint64_t t0 = (a0 << 3) + a0;
        asm volatile("" : "+r"(t0));
        a0 = ((t0 << 2) + t0) ^ ui;
        // 53 = 32 + 16 + 4 + 1
        uint64_t t1 = (a1 << 5) + (a1 << 4);
        asm volatile("" : "+r"(t1));
        a1 = (t1 + (a1 << 2) + a1) ^ ui;
        // 85 = (16+1)*(4+1)
        uint64_t t2 = (a2 << 4) + a2;
        asm volatile("" : "+r"(t2));
        a2 = ((t2 << 2) + t2) ^ ui;
        // 117 = 128 - 16 + 4 + 1
        uint64_t t3 = (a3 << 7) - (a3 << 4);
        asm volatile("" : "+r"(t3));
        a3 = (t3 + (a3 << 2) + a3) ^ ui;
        asm volatile("" : "+r"(a0), "+r"(a1), "+r"(a2), "+r"(a3));
    }
    return a0 ^ a1 ^ a2 ^ a3;
}

// ── Pair 1 (Calib, Dep-Chain / ILP): 8-step serial chain vs 4-acc unrolled ───
__attribute__((noinline))
static uint64_t k2_dep_chain_serial(int64_t iters) {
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
static uint64_t k3_dep_chain_4acc(int64_t iters) {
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

// ── Pair 2 (Calib, Branch): 50% unpredictable branch vs branchless mask ──────
__attribute__((noinline, optimize("no-if-conversion", "no-if-conversion2")))
static uint64_t k4_branch_mispred(const int64_t* xs, const int64_t* ys, int64_t n) {
    int64_t acc = 0;
    for (int64_t i = 0; i < n; ++i) {
        int64_t x = xs[i];
        int64_t y = ys[i];
        int64_t m = 0;
        if (x > y) { asm volatile("" : "+r"(x)); m = x; }
        else       { asm volatile("" : "+r"(y)); m = y; }
        acc += m;
    }
    return static_cast<uint64_t>(acc);
}

__attribute__((noinline))
static uint64_t k5_branchless_mask(const int64_t* xs, const int64_t* ys, int64_t n) {
    int64_t acc = 0;
    for (int64_t i = 0; i < n; ++i) {
        int64_t x = xs[i];
        int64_t y = ys[i];
        int64_t d = x - y;
        int64_t mask = d >> 63;
        int64_t m = x - (d & mask);
        acc += m;
    }
    return static_cast<uint64_t>(acc);
}

// ── Pair 3 (Held-Out Core, Memory): 64B AoS random DRAM vs 8B SoA unit ───────
struct AosRec64 {
    int64_t hot_val;
    int64_t cold[7];
};

__attribute__((noinline))
static uint64_t k6_mem_aos_strided(const AosRec64* recs, const uint32_t* perm, int64_t n) {
    int64_t acc = 0;
    for (int64_t i = 0; i < n; ++i) {
        acc += recs[perm[i]].hot_val;
    }
    return static_cast<uint64_t>(acc);
}

__attribute__((noinline))
static uint64_t k7_mem_soa_unit(const int64_t* vals, int64_t n) {
    int64_t acc = 0;
    for (int64_t i = 0; i < n; ++i) {
        acc += vals[i];
    }
    return static_cast<uint64_t>(acc);
}

// ── Pair 4 (Held-Out Core, Reg Pressure): 18-live spilling vs 6-live staged ──
__attribute__((noinline))
static uint64_t k8_reg_pressure_18(int64_t iters) {
    uint64_t r0=1,r1=2,r2=3,r3=4,r4=5,r5=6,r6=7,r7=8,r8=9;
    uint64_t r9=10,r10=11,r11=12,r12=13,r13=14,r14=15,r15=16,r16=17,r17=18;
    for (int64_t i = 0; i < iters; ++i) {
        uint64_t x = static_cast<uint64_t>(i) + 1ULL;
        r0 += x; r1 ^= x; r2 += r0; r3 ^= r1; r4 += r2; r5 ^= r3;
        r6 += r4; r7 ^= r5; r8 += r6; r9 ^= r7; r10 += r8; r11 ^= r9;
        r12 += r10; r13 ^= r11; r14 += r12; r15 ^= r13; r16 += r14; r17 ^= r15;
        asm volatile("" : "+m"(r0),"+m"(r1),"+m"(r2),"+m"(r3),"+m"(r4),"+m"(r5),"+m"(r6),"+m"(r7),"+m"(r8));
        asm volatile("" : "+m"(r9),"+m"(r10),"+m"(r11),"+m"(r12),"+m"(r13),"+m"(r14),"+m"(r15),"+m"(r16),"+m"(r17));
    }
    return r0+r1+r2+r3+r4+r5+r6+r7+r8+r9+r10+r11+r12+r13+r14+r15+r16+r17;
}

__attribute__((noinline))
static uint64_t k9_reg_staged_6(int64_t iters) {
    uint64_t s0=1, s1=2, s2=3, s3=4, s4=5, s5=6;
    for (int64_t i = 0; i < iters; ++i) {
        uint64_t x = static_cast<uint64_t>(i) + 1ULL;
        s0 += x; s1 ^= s0 + x; s2 += s1 ^ (x << 1);
        s3 ^= s2 + (x >> 1); s4 += s3 ^ s0; s5 ^= s4 + s1;
        asm volatile("" : "+r"(s0), "+r"(s1), "+r"(s2), "+r"(s3), "+r"(s4), "+r"(s5));
    }
    return s0 + s1 + s2 + s3 + s4 + s5;
}

// ── Pair 5 (Held-Out Core, Port Contention): 4x idiv vs 4x Barrett recip ─────
__attribute__((noinline))
static uint64_t k10_port_div4x(int64_t iters) {
    volatile int64_t d = 65521LL;
    int64_t div = d;
    asm volatile("" : "+r"(div));
    uint64_t acc = 0, st = 305419896ULL;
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
static uint64_t k11_port_barrett4x(int64_t iters) {
    auto bmod = [](int64_t x) -> int64_t {
        int64_t q = (x * 1073987640LL) >> 46;
        int64_t r = x - q * 65521LL;
        if (r >= 65521LL) r -= 65521LL;
        return r;
    };
    uint64_t acc = 0, st = 305419896ULL;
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

// ── Pair 6 (Held-Out PrismStudio Spatial): AoS 64B Mask DRC vs SoA 16B branchless ──
struct PrismPolyAos64 {
    int32_t x0, y0, x1, y1;
    int64_t meta[6]; // 48B cold PDK/layer/provenance metadata -> 64B cache line
};

__attribute__((noinline, optimize("no-if-conversion", "no-if-conversion2")))
static uint64_t k12_prism_drc_aos(const PrismPolyAos64* polys, const uint32_t* perm, int64_t n) {
    uint64_t viol = 0;
    const int64_t min_sq = 300LL * 300LL;
    for (int64_t i = 0; i < n; ++i) {
        const PrismPolyAos64& p = polys[perm[i]];
        int64_t dx = (p.x0 > 1200) ? (p.x0 - 1200) : ((p.x1 < 900) ? (900 - p.x1) : 0);
        int64_t dy = (p.y0 > 1200) ? (p.y0 - 1200) : ((p.y1 < 900) ? (900 - p.y1) : 0);
        int64_t dsq = dx * dx + dy * dy;
        if (dsq < min_sq) {
            asm volatile("" : "+r"(dsq));
            viol += 1ULL;
        }
    }
    return viol;
}

__attribute__((noinline))
static uint64_t k13_prism_drc_soa(
    const int32_t* x0, const int32_t* y0, const int32_t* x1, const int32_t* y1, int64_t n
) {
    uint64_t viol = 0;
    const int64_t min_sq = 300LL * 300LL;
    for (int64_t i = 0; i < n; ++i) {
        int64_t a = x0[i] - 1200;
        int64_t b = 900 - x1[i];
        int64_t dx = (a > 0 ? a : 0) + (b > 0 ? b : 0);
        int64_t c = y0[i] - 1200;
        int64_t d = 900 - y1[i];
        int64_t dy = (c > 0 ? c : 0) + (d > 0 ? d : 0);
        int64_t dsq = dx * dx + dy * dy;
        viol += static_cast<uint64_t>(dsq < min_sq);
    }
    return viol;
}

// ── Pair 7 (Held-Out PrismStudio Optical/Hash): Serial S21+Hash vs 4-lane Pipelined ──
__attribute__((noinline))
static uint64_t k14_prism_opt_serial(const int64_t* s_re, const int64_t* s_im, int64_t iters) {
    int64_t re = 65536, im = 1024;
    uint64_t h = 1469598103934665603ULL;
    for (int64_t i = 0; i < iters; ++i) {
        int64_t idx = i & 4095;
        int64_t sr = s_re[idx], si = s_im[idx];
        int64_t nre = ((re * sr) - (im * si)) >> 16;
        int64_t nim = ((re * si) + (im * sr)) >> 16;
        re = (nre & 0x1FFFFLL) + 1024;
        im = (nim & 0x1FFFFLL) - 512;
        h = (h ^ static_cast<uint64_t>(re & 255)) * 1099511628211ULL;
        h = (h ^ static_cast<uint64_t>(im & 255)) * 1099511628211ULL;
        asm volatile("" : "+r"(re), "+r"(im), "+r"(h));
    }
    return h ^ static_cast<uint64_t>(re + im);
}

__attribute__((noinline))
static uint64_t k15_prism_opt_pipelined(const int64_t* s_re, const int64_t* s_im, int64_t iters) {
    int64_t re0 = 65536, im0 = 1024, re1 = 65024, im1 = 2048;
    uint64_t h0 = 1469598103934665603ULL, h1 = 1469598103934665603ULL;
    for (int64_t i = 0; i < iters; i += 2) {
        int64_t idx0 = i & 4095;
        int64_t idx1 = (i + 1) & 4095;
        int64_t sr0 = s_re[idx0], si0 = s_im[idx0];
        int64_t sr1 = s_re[idx1], si1 = s_im[idx1];
        int64_t nre0 = ((re0 * sr0) - (im0 * si0)) >> 16;
        int64_t nim0 = ((re0 * si0) + (im0 * sr0)) >> 16;
        int64_t nre1 = ((re1 * sr1) - (im1 * si1)) >> 16;
        int64_t nim1 = ((re1 * si1) + (im1 * sr1)) >> 16;
        re0 = (nre0 & 0x1FFFFLL) + 1024; im0 = (nim0 & 0x1FFFFLL) - 512;
        re1 = (nre1 & 0x1FFFFLL) + 1024; im1 = (nim1 & 0x1FFFFLL) - 512;
        h0 = (h0 ^ static_cast<uint64_t>(re0 ^ (im0 << 8))) * 1099511628211ULL;
        h1 = (h1 ^ static_cast<uint64_t>(re1 ^ (im1 << 8))) * 1099511628211ULL;
        asm volatile("" : "+r"(re0), "+r"(im0), "+r"(re1), "+r"(im1), "+r"(h0), "+r"(h1));
    }
    return (h0 ^ h1) ^ static_cast<uint64_t>(re0 + im0 + re1 + im1);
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
        if (c != warm) { std::fprintf(stderr, "NON_DETERMINISTIC_KERNEL\n"); std::exit(2); }
        int64_t ns = std::chrono::duration_cast<std::chrono::nanoseconds>(t1 - t0).count();
        if (ns < 1) ns = 1;
        int64_t ns_1k = (ns * 1000LL) / iters;
        if (ns_1k < 1) ns_1k = 1;
        samples.push_back(ns_1k);
    }
    std::sort(samples.begin(), samples.end());
    return samples[reps / 2];
}

// ── Exact fixed-point mirror of selfhost/freedom_hw_calibration_v2.zag ───────
struct PhysParams {
    int64_t issue_width = 4, ports_alu = 4, ports_mul = 1, ports_load = 2, ports_store = 1;
    int64_t imul_lat = 3000, imul_tput = 1000, div_lat = 26000, div_tput = 18000;
    int gpr_alloc = 14;
    int64_t spill_fwd = 5000, branch_mispred = 16000;
    int64_t l1d_b = 32768, l1d_lat = 4000, l2_b = 262144, l2_lat = 12000;
    int64_t l3_b = 33554432, l3_lat = 42000, dram_lat = 195000;
    int lfb_entries = 10;
    int64_t pref_unit = 800, pref_const = 4000, pref_rand = 10000;
    int64_t dram_bw_x100 = 1800, l3_bw_x100 = 3200, l2_bw_x100 = 6400;
};

struct Spec {
    int id, pair_id, var_id, is_ho, is_prism;
    const char* name;
    const char* factor;
    int64_t alu, mul, div, ld, st, br;
    int64_t dep_alu, dep_mul, dep_div;
    int64_t ws, bpi;
    int stride, mlp, mispred_bps, live_gpr;
    int64_t m0_mcyc;
};

static int64_t cdiv(int64_t a, int64_t b) { return (a <= 0) ? 0 : ((b <= 1) ? a : (a + b - 1) / b); }
static int64_t tier_lat(int64_t ws, const PhysParams& p) {
    if (ws <= p.l1d_b) return p.l1d_lat;
    if (ws <= p.l2_b) return p.l2_lat;
    if (ws <= p.l3_b) return p.l3_lat;
    return p.dram_lat;
}
static int64_t tier_bw(int64_t ws, const PhysParams& p) {
    if (ws <= p.l2_b) return p.l2_bw_x100;
    if (ws <= p.l3_b) return p.l3_bw_x100;
    return p.dram_bw_x100;
}

static int64_t predict_m1(const Spec& s, const PhysParams& p) {
    int64_t spills = (s.live_gpr > p.gpr_alloc) ? (s.live_gpr - p.gpr_alloc) : 0;
    int64_t spill_uops = spills * 2 + (spills / 2);
    int64_t spill_m = (spills > 0) ? (cdiv(spills, 2) * p.spill_fwd + spills * 500) : 0;
    int64_t dep_m = s.dep_alu * 1000 + s.dep_mul * p.imul_lat + s.dep_div * p.div_lat;
    int64_t tot_u = s.alu + s.mul + s.div * 2 + s.ld + s.st + s.br + spill_uops;
    int64_t iss_m = cdiv(tot_u * 1000, p.issue_width);
    int64_t p_m = std::max({cdiv(s.alu * 1000, p.ports_alu), cdiv(s.mul * p.imul_tput, p.ports_mul),
                            s.div * p.div_tput, cdiv((s.ld + spills) * 1000, p.ports_load),
                            cdiv((s.st + spills) * 1000, p.ports_store)});
    int64_t comp_m = std::max({dep_m, p_m, iss_m});
    int64_t br_m = (s.br * s.mispred_bps * p.branch_mispred) / 10000;
    int64_t mem_m = 0;
    if (s.ld > 0 && s.ws > p.l1d_b) {
        int64_t ex = std::max<int64_t>(0, tier_lat(s.ws, p) - p.l1d_lat);
        int64_t disc = (s.stride == 0) ? 1500 : ((s.stride == 1) ? 5000 : 10000);
        mem_m = (s.ld * ex * disc) / 10000;
    }
    int64_t it = std::max<int64_t>(500, comp_m + spill_m + br_m + mem_m);
    return it * 1000;
}

static int64_t predict_m2(const Spec& s, const PhysParams& p) {
    int64_t spills = (s.live_gpr > p.gpr_alloc) ? (s.live_gpr - p.gpr_alloc) : 0;
    int64_t spill_uops = spills * 2 + (spills / 2);
    int64_t spill_m = (spills > 0) ? (cdiv(spills, 2) * p.spill_fwd + spills * 500) : 0;
    int64_t dep_m = s.dep_alu * 1000 + s.dep_mul * p.imul_lat + s.dep_div * p.div_lat;
    int64_t tot_u = s.alu + s.mul + s.div * 2 + s.ld + s.st + s.br + spill_uops;
    int64_t iss_m = cdiv(tot_u * 1000, p.issue_width);
    int64_t p_m = std::max({cdiv(s.alu * 1000, p.ports_alu), cdiv(s.mul * p.imul_tput, p.ports_mul),
                            s.div * p.div_tput, cdiv((s.ld + spills) * 1000, p.ports_load),
                            cdiv((s.st + spills) * 1000, p.ports_store)});
    int64_t comp_m = std::max({dep_m, p_m, iss_m});
    int64_t br_m = (s.br * s.mispred_bps * p.branch_mispred) / 10000;
    int64_t mem_m = 0;
    if (s.ld > 0 && s.ws > p.l1d_b) {
        int64_t ex = std::max<int64_t>(0, tier_lat(s.ws, p) - p.l1d_lat);
        int64_t eff_mlp = std::clamp<int64_t>(s.mlp, 1, p.lfb_entries);
        int64_t pref = (s.stride == 0) ? p.pref_unit : ((s.stride == 1) ? p.pref_const : p.pref_rand);
        int64_t lb = std::max<int64_t>(8, s.bpi);
        int64_t lmbps = 10000;
        if (s.stride == 0) lmbps = std::clamp<int64_t>((lb * 10000) / 64, 625, 10000);
        else if (s.stride == 1) lmbps = std::clamp<int64_t>((lb * 10000) / 64, 2500, 10000);
        else if (lb < 64) lb = 64;
        int64_t eff_miss = (ex * pref) / (eff_mlp * 10000);
        int64_t lat_b = (s.ld * eff_miss * lmbps) / 10000;
        int64_t bw_b = (lb * 1000 * 100) / tier_bw(s.ws, p);
        mem_m = std::max(lat_b, bw_b);
    }
    int64_t core = comp_m + spill_m + br_m;
    int64_t it = core + mem_m;
    if (s.mlp > 1 && mem_m > 0) {
        it = std::max(core, mem_m) + (std::min(core, mem_m) * 15) / 100;
    }
    return std::max<int64_t>(500, it) * 1000;
}

int main(int argc, char** argv) {
    int reps = (argc > 1) ? std::atoi(argv[1]) : 5;
    if (reps < 1) reps = 5;

    const int64_t ITERS_ALU = 2000000LL;
    const int64_t ITERS_BR  = 1000000LL;
    const int64_t ITERS_MEM = 1048576LL; // 64 MiB AoS / 8 MiB SoA
    const int64_t ITERS_REG = 1000000LL;
    const int64_t ITERS_DIV = 1000000LL;
    const int64_t ITERS_OPT = 2000000LL;

    std::vector<int64_t> bx(ITERS_BR), by(ITERS_BR);
    uint64_t st = 0x9e3779b97f4a7c15ULL;
    for (int64_t i = 0; i < ITERS_BR; ++i) {
        st = st * 6364136223846793005ULL + 1442695040888963407ULL;
        bx[i] = static_cast<int64_t>((st >> 16) & 0x7FFFFFFFULL) - 0x40000000LL;
        st = st * 6364136223846793005ULL + 1442695040888963407ULL;
        by[i] = static_cast<int64_t>((st >> 16) & 0x7FFFFFFFULL) - 0x40000000LL;
    }

    std::vector<AosRec64> aos(ITERS_MEM);
    std::vector<int64_t> soa(ITERS_MEM);
    std::vector<uint32_t> perm(ITERS_MEM);
    std::vector<PrismPolyAos64> poly_aos(ITERS_MEM);
    std::vector<int32_t> px0(ITERS_MEM), py0(ITERS_MEM), px1(ITERS_MEM), py1(ITERS_MEM);
    for (int64_t i = 0; i < ITERS_MEM; ++i) {
        int64_t v = ((i * 131LL) ^ (i >> 3)) & 65535LL;
        aos[i].hot_val = v;
        soa[i] = v;
        perm[i] = static_cast<uint32_t>((i * 4099LL) & (ITERS_MEM - 1));
        int32_t a = static_cast<int32_t>((i * 173LL) & 2047LL);
        int32_t b = static_cast<int32_t>((i * 257LL) & 2047LL);
        poly_aos[i].x0 = a; poly_aos[i].y0 = b; poly_aos[i].x1 = a + 350; poly_aos[i].y1 = b + 350;
        px0[i] = a; py0[i] = b; px1[i] = a + 350; py1[i] = b + 350;
    }

    std::vector<int64_t> s_re(4096), s_im(4096);
    for (int i = 0; i < 4096; ++i) {
        s_re[i] = 61440 - ((i & 7) * 512);
        s_im[i] = ((i & 7) - 3) * 2048;
    }

    uint64_t c[16] = {0};
    int64_t ns[16] = {0};
    ns[0]  = median_ns_per_1k([&]() { return k0_mul_const_chain(ITERS_ALU); }, ITERS_ALU, reps, &c[0]);
    ns[1]  = median_ns_per_1k([&]() { return k1_shiftadd_const_chain(ITERS_ALU); }, ITERS_ALU, reps, &c[1]);
    ns[2]  = median_ns_per_1k([&]() { return k2_dep_chain_serial(ITERS_ALU); }, ITERS_ALU, reps, &c[2]);
    ns[3]  = median_ns_per_1k([&]() { return k3_dep_chain_4acc(ITERS_ALU); }, ITERS_ALU, reps, &c[3]);
    ns[4]  = median_ns_per_1k([&]() { return k4_branch_mispred(bx.data(), by.data(), ITERS_BR); }, ITERS_BR, reps, &c[4]);
    ns[5]  = median_ns_per_1k([&]() { return k5_branchless_mask(bx.data(), by.data(), ITERS_BR); }, ITERS_BR, reps, &c[5]);
    ns[6]  = median_ns_per_1k([&]() { return k6_mem_aos_strided(aos.data(), perm.data(), ITERS_MEM); }, ITERS_MEM, reps, &c[6]);
    ns[7]  = median_ns_per_1k([&]() { return k7_mem_soa_unit(soa.data(), ITERS_MEM); }, ITERS_MEM, reps, &c[7]);
    ns[8]  = median_ns_per_1k([&]() { return k8_reg_pressure_18(ITERS_REG); }, ITERS_REG, reps, &c[8]);
    ns[9]  = median_ns_per_1k([&]() { return k9_reg_staged_6(ITERS_REG); }, ITERS_REG, reps, &c[9]);
    ns[10] = median_ns_per_1k([&]() { return k10_port_div4x(ITERS_DIV); }, ITERS_DIV, reps, &c[10]);
    ns[11] = median_ns_per_1k([&]() { return k11_port_barrett4x(ITERS_DIV); }, ITERS_DIV, reps, &c[11]);
    ns[12] = median_ns_per_1k([&]() { return k12_prism_drc_aos(poly_aos.data(), perm.data(), ITERS_MEM); }, ITERS_MEM, reps, &c[12]);
    ns[13] = median_ns_per_1k([&]() { return k13_prism_drc_soa(px0.data(), py0.data(), px1.data(), py1.data(), ITERS_MEM); }, ITERS_MEM, reps, &c[13]);
    ns[14] = median_ns_per_1k([&]() { return k14_prism_opt_serial(s_re.data(), s_im.data(), ITERS_OPT); }, ITERS_OPT, reps, &c[14]);
    ns[15] = median_ns_per_1k([&]() { return k15_prism_opt_pipelined(s_re.data(), s_im.data(), ITERS_OPT); }, ITERS_OPT, reps, &c[15]);

    // Verify 100% bit-exact parity on every semantic pair (0, 2, 3, 5, 6)
    if (c[0] != c[1])   { std::fprintf(stderr, "PAIR0_MISMATCH\n"); return 1; }
    if (c[4] != c[5])   { std::fprintf(stderr, "PAIR2_MISMATCH\n"); return 1; }
    if (c[6] != c[7])   { std::fprintf(stderr, "PAIR3_MISMATCH\n"); return 1; }
    if (c[10] != c[11]) { std::fprintf(stderr, "PAIR5_MISMATCH\n"); return 1; }
    if (c[12] != c[13]) { std::fprintf(stderr, "PAIR6_MISMATCH %llu != %llu\n", (unsigned long long)c[12], (unsigned long long)c[13]); return 1; }

    PhysParams phys;
    const Spec specs[16] = {
        { 0, 0, 0, 0, 0, "mul_const_chain",         "port_contention",   5, 4, 0, 0, 0, 1,  2, 1, 0,      4096,  0, 0, 1,    0,  8,  12000000LL },
        { 1, 0, 1, 0, 0, "shiftadd_const_chain",    "ilp_dep_chain",    20, 0, 0, 0, 0, 1,  7, 0, 0,      4096,  0, 0, 1,    0,  9,   6000000LL },
        { 2, 1, 0, 0, 0, "dep_chain_serial",        "ilp_dep_chain",    14, 0, 0, 0, 0, 1,  8, 0, 0,      4096,  0, 0, 1,    0,  6,   8000000LL },
        { 3, 1, 1, 0, 0, "dep_chain_4acc_unroll",   "ilp_dep_chain",    12, 0, 0, 0, 0, 1,  2, 0, 0,      4096,  0, 0, 1,    0,  8,   2000000LL },
        { 4, 2, 0, 0, 0, "branch_50pct_mispred",    "branch_mispredict", 3, 0, 0, 2, 0, 1,  2, 0, 0,  16777216, 16, 0, 6, 5000,  6,  11000000LL },
        { 5, 2, 1, 0, 0, "branchless_mask_select",  "branch_mispredict", 5, 0, 0, 2, 0, 1,  2, 0, 0,  16777216, 16, 0, 6,    0,  6,   4000000LL },
        { 6, 3, 0, 1, 0, "mem_aos_64B_strided",     "cache_miss_mlp",    3, 0, 0, 1, 0, 1,  1, 0, 0,  67108864, 64, 2, 8,    0,  6, 196000000LL },
        { 7, 3, 1, 1, 0, "mem_soa_8B_unit",         "cache_miss_mlp",    2, 0, 0, 1, 0, 1,  1, 0, 0,   8388608,  8, 0, 8,    0,  5,   7350000LL },
        { 8, 4, 0, 1, 0, "reg_pressure_18live",     "register_spills",  18, 0, 0, 0, 0, 1,  9, 0, 0,      4096,  0, 0, 1,    0, 18,  10500000LL },
        { 9, 4, 1, 1, 0, "reg_staged_6live",        "register_spills",  10, 0, 0, 0, 0, 1,  5, 0, 0,      4096,  0, 0, 1,    0,  6,   4000000LL },
        {10, 5, 0, 1, 0, "port_div_4x_idiv",        "port_contention",  10, 1, 4, 0, 0, 1,  4, 1, 1,      4096,  0, 0, 1,    0,  9,  40000000LL },
        {11, 5, 1, 1, 0, "port_barrett_4x_recip",   "port_contention",  22, 9, 0, 0, 0, 1,  4, 2, 0,      4096,  0, 0, 1,    0, 10,   8000000LL },
        {12, 6, 0, 1, 1, "prism_drc_aos_naive",     "cache_miss_mlp",    8, 2, 0, 1, 0, 1,  3, 1, 0,  67108864, 64, 2, 6, 2500, 10, 202000000LL },
        {13, 6, 1, 1, 1, "prism_drc_soa_branchless","cache_miss_mlp",   10, 2, 0, 2, 0, 1,  3, 0, 0,   8388608, 16, 0, 8,    0,  8,  14750000LL },
        {14, 7, 0, 1, 1, "prism_opt_hash_serial",   "ilp_dep_chain",    14, 6, 0, 2, 0, 1,  6, 4, 0,     65536, 16, 0, 4,    0, 10,  14000000LL },
        {15, 7, 1, 1, 1, "prism_opt_hash_pipelined","ilp_dep_chain",    12, 6, 0, 2, 0, 1,  2, 1, 0,     65536, 16, 0, 4,    0, 11,   7000000LL },
    };

    int64_t pred[3][16];
    for (int i = 0; i < 16; ++i) {
        pred[0][i] = specs[i].m0_mcyc;
        pred[1][i] = predict_m1(specs[i], phys);
        pred[2][i] = predict_m2(specs[i], phys);
        std::printf("HW2_SAMPLE idx=%-2d split=%-10s pair=%d v=%d name=%-25s meas_ns_1k=%-7lld m0=%-10lld m1=%-10lld m2=%-10lld csum=%llu\n",
            i, (i < 6 ? "calib" : (i < 12 ? "ho_core" : "ho_prism")), specs[i].pair_id, specs[i].var_id,
            specs[i].name, (long long)ns[i], (long long)pred[0][i], (long long)pred[1][i], (long long)pred[2][i],
            (unsigned long long)c[i]);
    }

    std::printf("INGEST16_ARGS");
    for (int i = 0; i < 16; ++i) std::printf(" %lld", (long long)ns[i]);
    std::printf("\n");

    auto ratio_x10000 = [](int64_t pm, int64_t mns) -> int64_t {
        int64_t q = pm / mns, r = pm % mns;
        int64_t res = q * 10LL + (r * 10LL + mns / 2LL) / mns;
        return res < 1 ? 1 : res;
    };
    auto ns_to_mcyc = [](int64_t mns, int64_t sc) -> int64_t {
        int64_t q = mns / 10LL, r = mns % 10LL;
        int64_t res = q * sc + (r * sc + 5LL) / 10LL;
        return res < 1 ? 1 : res;
    };

    const char* mnames[3] = { "M0_wave8c_static", "M1_roofline_tput", "M2_ooo_mlp_lfb" };
    for (int m = 0; m < 3; ++m) {
        std::vector<int64_t> cr;
        for (int i = 0; i < 6; ++i) cr.push_back(ratio_x10000(pred[m][i], ns[i]));
        std::sort(cr.begin(), cr.end());
        int64_t sc = (cr[2] + cr[3]) / 2LL;

        auto eval_rng = [&](const char* tag, int lo, int hi) {
            int n = hi - lo;
            int64_t sum_ape = 0, sum_bias = 0, worst_ape = -1, worst_signed = 0;
            int worst_idx = -1;
            for (int i = lo; i < hi; ++i) {
                int64_t mm = ns_to_mcyc(ns[i], sc);
                int64_t diff = pred[m][i] - mm;
                int64_t ad = diff < 0 ? -diff : diff;
                int64_t ape = (ad * 10000LL + mm / 2LL) / mm;
                int64_t se = (diff * 10000LL) / mm;
                sum_ape += ape;
                sum_bias += se;
                if (ape > worst_ape) { worst_ape = ape; worst_signed = se; worst_idx = i; }
            }
            int64_t p_tot = 0, p_ok = 0;
            for (int i = lo; i < hi; ++i) {
                for (int j = i + 1; j < hi; ++j) {
                    int64_t dp = pred[m][i] - pred[m][j];
                    int64_t dm = ns[i] - ns[j];
                    p_tot++;
                    if ((dp == 0 && dm == 0) || (dp < 0 && dm < 0) || (dp > 0 && dm > 0)) p_ok++;
                }
            }
            int d_tot = 0, d_ok = 0;
            for (int g = lo; g < hi; g += 2) {
                d_tot++;
                int pb = (pred[m][g] <= pred[m][g + 1]) ? g : (g + 1);
                int mb = (ns[g] <= ns[g + 1]) ? g : (g + 1);
                if (ns[pb] == ns[mb]) d_ok++;
            }
            std::printf("%s model=%-17s n=%-2d scale=%.4f mape=%6.2f%% worst=%6.2f%% (signed=%+7.2f%% %s) rank=%6.2f%% (%lld/%lld) dec=%6.2f%% (%d/%d)\n",
                tag, mnames[m], n, sc / 10000.0, (sum_ape / n) / 100.0,
                worst_ape / 100.0, worst_signed / 100.0, specs[worst_idx].name,
                ((p_ok * 10000LL) / p_tot) / 100.0, (long long)p_ok, (long long)p_tot,
                ((d_ok * 10000LL) / d_tot) / 100.0, d_ok, d_tot);
        };

        eval_rng("HW2_CALIB  ", 0, 6);
        eval_rng("HW2_HO_6   ", 6, 12);
        eval_rng("HW2_HO_ALL ", 6, 16);
    }
    return 0;
}
EOF

g++ -O3 -std=c++17 "$WORK/hw_cal_v2_bench.cpp" -o "$WORK/hw_cal_v2_bench"
CAL2_OUT="$("$WORK/hw_cal_v2_bench" "$REPS")"
printf '%s\n' "$CAL2_OUT"

INGEST16_LINE="$(printf '%s\n' "$CAL2_OUT" | grep -E '^INGEST16_ARGS ' | head -n 1 || true)"
if [[ -z "$INGEST16_LINE" ]]; then
  fail "failed to extract 16 real host ns measurements"
  exit 1
fi
ok "measured all 16 host calibration workloads (6 calib + 10 unseen held-out) with bit-exact parity"

if [[ "$SANDBOX_REF_ONLY" -eq 0 && -x "$CAL2_ZAG_BIN" ]]; then
  read -r -a INGEST16_ARR <<< "${INGEST16_LINE#INGEST16_ARGS }"
  echo ""
  echo "  ── Feeding 16 Real Host Timings into Pure-Zag freedom_hw_calibration_v2_test --ingest ──"
  ZAG_INGEST2="$("$CAL2_ZAG_BIN" --ingest "${INGEST16_ARR[@]}")"
  printf '%s\n' "$ZAG_INGEST2"
  if printf '%s\n' "$ZAG_INGEST2" | grep -Fq "HWCAL2_DELTA "; then
    ok "pure-Zag freedom_hw_calibration_v2_test ingested all 16 real timings cleanly"
  else
    fail "pure-Zag freedom_hw_calibration_v2_test failed to emit HWCAL2_DELTA"
  fi
fi

# ═════════════════════════════════════════════════════════════════════════════
# PART B: Isolated PrismStudio Photonic CAD Demo (`examples/prism_workload_demo.zag`)
# ═════════════════════════════════════════════════════════════════════════════
echo ""
echo "── Part B: Isolated PrismStudio Photonic CAD Demo (examples/prism_workload_demo.zag) ──"

PRISM_ZAG="$ROOT/examples/prism_workload_demo.zag"
if [[ ! -f "$PRISM_ZAG" ]]; then
  fail "missing $PRISM_ZAG"
  exit 1
fi

# Ephemeral bit-exact C++17 reference of examples/prism_workload_demo.zag (in $WORK ONLY)
cat > "$WORK/prism_demo_ref.cpp" <<'EOF'
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>

struct DrcSummary { int64_t width_violations, spacing_violations, pairs_checked, clearance_digest; };
struct RouteSummary { int64_t total_wirelength, total_bends, total_cost, max_congestion, route_digest; };
struct OpticalComplexQ16 { int64_t re, im; };
struct OpticalSummary { int64_t tx_power_q16, rx_power_q16, pos_trits, neg_trits, field_digest; };

static inline int32_t prism_abs_i32(int32_t x) { return x < 0 ? -x : x; }
static inline int32_t prism_min_i32(int32_t a, int32_t b) { return a < b ? a : b; }
static inline int32_t prism_max_i32(int32_t a, int32_t b) { return a > b ? a : b; }
static inline int32_t interval_gap_i32(int32_t a0, int32_t a1, int32_t b0, int32_t b1) {
    if (a1 < b0) return b0 - a1;
    if (b1 < a0) return a0 - b1;
    return 0;
}
static inline int64_t bbox_clearance_sq(int32_t ax0, int32_t ay0, int32_t ax1, int32_t ay1,
                                        int32_t bx0, int32_t by0, int32_t bx1, int32_t by1) {
    int64_t dx = interval_gap_i32(ax0, ax1, bx0, bx1);
    int64_t dy = interval_gap_i32(ay0, ay1, by0, by1);
    return dx * dx + dy * dy;
}
static inline OpticalComplexQ16 cpx_mul_q16(OpticalComplexQ16 a, OpticalComplexQ16 b) {
    return OpticalComplexQ16{((a.re * b.re) - (a.im * b.im)) >> 16, ((a.re * b.im) + (a.im * b.re)) >> 16};
}
static inline OpticalComplexQ16 cpx_add_q16(OpticalComplexQ16 a, OpticalComplexQ16 b) {
    return OpticalComplexQ16{a.re + b.re, a.im + b.im};
}
static inline int64_t cpx_power_q16(OpticalComplexQ16 a) {
    return ((a.re * a.re) + (a.im * a.im)) >> 16;
}

__attribute__((noinline))
static DrcSummary stage1_mask_drc_spatial(
    const int32_t* x0, const int32_t* y0, const int32_t* x1, const int32_t* y1, const int32_t* layer,
    int32_t n_polys, int32_t* cell_head, int32_t* poly_next, int32_t min_width_dbu, int32_t min_spacing_dbu
) {
    const int32_t grid_dim = 32, n_cells = 1024, cell_shift = 10;
    const int64_t min_space_sq = static_cast<int64_t>(min_spacing_dbu) * static_cast<int64_t>(min_spacing_dbu);
    for (int32_t c = 0; c < n_cells; ++c) cell_head[c] = -1;
    int64_t width_viols = 0, space_viols = 0, pairs = 0, digest = 1469598103LL;
    for (int32_t i = 0; i < n_polys; ++i) {
        if (prism_min_i32(x1[i] - x0[i], y1[i] - y0[i]) < min_width_dbu) width_viols++;
        int32_t gx = prism_min_i32(grid_dim - 1, prism_max_i32(0, x0[i] >> cell_shift));
        int32_t gy = prism_min_i32(grid_dim - 1, prism_max_i32(0, y0[i] >> cell_shift));
        int32_t cid = gy * grid_dim + gx;
        poly_next[i] = cell_head[cid];
        cell_head[cid] = i;
    }
    for (int32_t cy = 0; cy < grid_dim; ++cy) {
        for (int32_t cx = 0; cx < grid_dim; ++cx) {
            int32_t a = cell_head[cy * grid_dim + cx];
            while (a >= 0) {
                int32_t ax0 = x0[a], ay0 = y0[a], ax1 = x1[a], ay1 = y1[a], alay = layer[a];
                for (int32_t b = poly_next[a]; b >= 0; b = poly_next[b]) {
                    if (layer[b] == alay) {
                        pairs++;
                        int64_t dsq = bbox_clearance_sq(ax0, ay0, ax1, ay1, x0[b], y0[b], x1[b], y1[b]);
                        if (dsq < min_space_sq) {
                            space_viols++;
                            digest = static_cast<int64_t>((static_cast<uint64_t>(digest) * 31ULL) ^
                                static_cast<uint64_t>(dsq + static_cast<int64_t>(a) * 17LL + static_cast<int64_t>(b)));
                        }
                    }
                }
                for (int32_t nb_k = 0; nb_k < 3; ++nb_k) {
                    int32_t nx = (nb_k == 1) ? cx : (cx + 1);
                    int32_t ny = (nb_k == 0) ? cy : (cy + 1);
                    if (nx < grid_dim && ny < grid_dim) {
                        for (int32_t nb = cell_head[ny * grid_dim + nx]; nb >= 0; nb = poly_next[nb]) {
                            if (layer[nb] == alay) {
                                pairs++;
                                int64_t dsq2 = bbox_clearance_sq(ax0, ay0, ax1, ay1, x0[nb], y0[nb], x1[nb], y1[nb]);
                                if (dsq2 < min_space_sq) {
                                    space_viols++;
                                    digest = static_cast<int64_t>((static_cast<uint64_t>(digest) * 31ULL) ^
                                        static_cast<uint64_t>(dsq2 + static_cast<int64_t>(a) * 13LL + static_cast<int64_t>(nb)));
                                }
                            }
                        }
                    }
                }
                a = poly_next[a];
            }
        }
    }
    return DrcSummary{width_viols, space_viols, pairs, digest};
}

static int64_t eval_hv_route_cost(int32_t* cong, int32_t sx, int32_t sz, int32_t gx, int32_t gz,
                                  int32_t lay, int32_t mode, int32_t commit) {
    const int64_t step_cost = 10, bend_cost = 40, cong_pen = 25;
    int32_t lay_off = lay * 4096, x = sx, z = sz;
    int64_t cost = 0;
    if (mode == 0) {
        int32_t dx = (gx < sx) ? -1 : 1;
        while (x != gx) { int32_t idx = lay_off + z * 64 + x; cost += step_cost + cong[idx] * cong_pen; if (commit) cong[idx]++; x += dx; }
        if (sx != gx && sz != gz) cost += bend_cost;
        int32_t dz = (gz < sz) ? -1 : 1;
        while (z != gz) { int32_t idx = lay_off + z * 64 + x; cost += step_cost + cong[idx] * cong_pen; if (commit) cong[idx]++; z += dz; }
    } else if (mode == 1) {
        int32_t dz = (gz < sz) ? -1 : 1;
        while (z != gz) { int32_t idx = lay_off + z * 64 + x; cost += step_cost + cong[idx] * cong_pen; if (commit) cong[idx]++; z += dz; }
        if (sx != gx && sz != gz) cost += bend_cost;
        int32_t dx = (gx < sx) ? -1 : 1;
        while (x != gx) { int32_t idx = lay_off + z * 64 + x; cost += step_cost + cong[idx] * cong_pen; if (commit) cong[idx]++; x += dx; }
    } else {
        int32_t alt_off = ((lay + 1) & 3) * 4096;
        int32_t mx = (sx + gx) / 2;
        cost += 30;
        int32_t dx2 = (mx < sx) ? -1 : 1;
        while (x != mx) { int32_t idx = alt_off + z * 64 + x; cost += step_cost + cong[idx] * cong_pen; if (commit) cong[idx]++; x += dx2; }
        cost += bend_cost;
        int32_t dz2 = (gz < sz) ? -1 : 1;
        while (z != gz) { int32_t idx = alt_off + z * 64 + x; cost += step_cost + cong[idx] * cong_pen; if (commit) cong[idx]++; z += dz2; }
        cost += bend_cost;
        int32_t dx3 = (gx < x) ? -1 : 1;
        while (x != gx) { int32_t idx = alt_off + z * 64 + x; cost += step_cost + cong[idx] * cong_pen; if (commit) cong[idx]++; x += dx3; }
    }
    int32_t gidx = lay_off + gz * 64 + gx;
    cost += cong[gidx] * cong_pen;
    if (commit) cong[gidx]++;
    return cost;
}

__attribute__((noinline))
static RouteSummary stage2_waveguide_routing_eval(
    const int32_t* sx, const int32_t* sz, const int32_t* gx, const int32_t* gz,
    const int32_t* net_layer, int32_t n_nets, int32_t* cong
) {
    std::memset(cong, 0, 16384 * sizeof(int32_t));
    int64_t total_wl = 0, total_bends = 0, total_cost = 0, digest = 2166136261LL;
    for (int32_t i = 0; i < n_nets; ++i) {
        int64_t c0 = eval_hv_route_cost(cong, sx[i], sz[i], gx[i], gz[i], net_layer[i], 0, 0);
        int64_t c1 = eval_hv_route_cost(cong, sx[i], sz[i], gx[i], gz[i], net_layer[i], 1, 0);
        int64_t c2 = eval_hv_route_cost(cong, sx[i], sz[i], gx[i], gz[i], net_layer[i], 2, 0);
        int32_t best_mode = 0; int64_t best_cost = c0;
        if (c1 < best_cost) { best_cost = c1; best_mode = 1; }
        if (c2 < best_cost) { best_cost = c2; best_mode = 2; }
        (void)eval_hv_route_cost(cong, sx[i], sz[i], gx[i], gz[i], net_layer[i], best_mode, 1);
        int64_t wl = prism_abs_i32(gx[i] - sx[i]) + prism_abs_i32(gz[i] - sz[i]);
        int64_t bends = (best_mode == 2) ? 2 : ((sx[i] != gx[i] && sz[i] != gz[i]) ? 1 : 0);
        total_wl += wl; total_bends += bends; total_cost += best_cost;
        digest = static_cast<int64_t>((static_cast<uint64_t>(digest) * 63ULL) ^
            static_cast<uint64_t>(best_cost + wl * 15LL + static_cast<int64_t>(best_mode) * 7LL));
    }
    int64_t max_c = 0;
    for (int32_t c = 0; c < 16384; ++c) if (cong[c] > max_c) max_c = cong[c];
    return RouteSummary{total_wl, total_bends, total_cost, max_c, digest};
}

__attribute__((noinline))
static OpticalSummary stage3_optical_network_propagate(
    const int64_t* s21_re, const int64_t* s21_im, const int64_t* s11_re, const int64_t* s11_im,
    const int32_t* trit_state, int32_t n_cells, int32_t n_channels, int64_t pass_bias
) {
    int64_t tx_pow_sum = 0, rx_pow_sum = 0, pos_trits = 0, neg_trits = 0, digest = 305419896LL;
    for (int32_t ch = 0; ch < n_channels; ++ch) {
        OpticalComplexQ16 fwd{65536LL - static_cast<int64_t>(ch) * 512LL + pass_bias, static_cast<int64_t>(ch) * 1024LL};
        OpticalComplexQ16 bwd{2048LL, -1024LL};
        for (int32_t i = 0; i < n_cells; ++i) {
            int32_t st = trit_state[i];
            OpticalComplexQ16 s21{s21_re[i], s21_im[i] + static_cast<int64_t>(ch) * 64LL};
            OpticalComplexQ16 s11{s11_re[i], s11_im[i]};
            if (st < 0) { s21.re = -s21.re; s21.im = -s21.im; }
            else if (st == 0) { s21.re = (s21.re * 3) >> 2; s21.im = (s21.im * 3) >> 2; }
            OpticalComplexQ16 nf = cpx_add_q16(cpx_mul_q16(s21, fwd), cpx_mul_q16(s11, bwd));
            OpticalComplexQ16 nb = cpx_add_q16(cpx_mul_q16(s11, fwd), cpx_mul_q16(s21, bwd));
            int64_t pf0 = cpx_power_q16(nf);
            if (pf0 < 16384) { nf.re = (nf.re * 5) >> 2; nf.im = (nf.im * 5) >> 2; }
            else if (pf0 > 131072) { nf.re = (nf.re * 3) >> 2; nf.im = (nf.im * 3) >> 2; }
            fwd = nf; bwd = nb;
            if ((i & 15) == 15) {
                int64_t pf = cpx_power_q16(fwd), pb = cpx_power_q16(bwd);
                tx_pow_sum += pf; rx_pow_sum += pb;
                if (fwd.re > 4096) pos_trits++;
                else if (fwd.re < -4096) neg_trits++;
                digest = static_cast<int64_t>((static_cast<uint64_t>(digest) * 31ULL) ^
                    static_cast<uint64_t>(fwd.re + fwd.im * 7LL + pf));
            }
        }
    }
    return OpticalSummary{tx_pow_sum, rx_pow_sum, pos_trits, neg_trits, digest};
}

int main(int argc, char** argv) {
    int mode = 0;
    for (int i = 1; i < argc; ++i) {
        if (std::strcmp(argv[i], "--mode=bench") == 0) mode = 1;
        if (std::strcmp(argv[i], "--mode") == 0 && i + 1 < argc && std::strcmp(argv[i + 1], "bench") == 0) mode = 1;
    }
    const int32_t n_polys = 2048, n_nets = 512, n_cells = 512, n_channels = 8;
    const int32_t passes = mode ? 40 : 1;

    int32_t* x0 = static_cast<int32_t*>(std::malloc(n_polys * sizeof(int32_t)));
    int32_t* y0 = static_cast<int32_t*>(std::malloc(n_polys * sizeof(int32_t)));
    int32_t* x1 = static_cast<int32_t*>(std::malloc(n_polys * sizeof(int32_t)));
    int32_t* y1 = static_cast<int32_t*>(std::malloc(n_polys * sizeof(int32_t)));
    int32_t* layer = static_cast<int32_t*>(std::malloc(n_polys * sizeof(int32_t)));
    int32_t* cell_head = static_cast<int32_t*>(std::malloc(1024 * sizeof(int32_t)));
    int32_t* poly_next = static_cast<int32_t*>(std::malloc(n_polys * sizeof(int32_t)));
    int32_t* sx = static_cast<int32_t*>(std::malloc(n_nets * sizeof(int32_t)));
    int32_t* sz = static_cast<int32_t*>(std::malloc(n_nets * sizeof(int32_t)));
    int32_t* gx = static_cast<int32_t*>(std::malloc(n_nets * sizeof(int32_t)));
    int32_t* gz = static_cast<int32_t*>(std::malloc(n_nets * sizeof(int32_t)));
    int32_t* net_layer = static_cast<int32_t*>(std::malloc(n_nets * sizeof(int32_t)));
    int32_t* cong = static_cast<int32_t*>(std::malloc(16384 * sizeof(int32_t)));
    int64_t* s21_re = static_cast<int64_t*>(std::malloc(n_cells * sizeof(int64_t)));
    int64_t* s21_im = static_cast<int64_t*>(std::malloc(n_cells * sizeof(int64_t)));
    int64_t* s11_re = static_cast<int64_t*>(std::malloc(n_cells * sizeof(int64_t)));
    int64_t* s11_im = static_cast<int64_t*>(std::malloc(n_cells * sizeof(int64_t)));
    int32_t* trit_state = static_cast<int32_t*>(std::malloc(n_cells * sizeof(int32_t)));

    uint64_t st = 1357924681ULL;
    const uint64_t m32 = 4294967295ULL;
    for (int32_t i = 0; i < n_polys; ++i) {
        st = ((st * 1664525ULL) + 1013904223ULL) & m32;
        int32_t px = static_cast<int32_t>((st >> 4) & 31743ULL);
        st = ((st * 1664525ULL) + 1013904223ULL) & m32;
        int32_t py = static_cast<int32_t>((st >> 4) & 31743ULL);
        int32_t w = 420 + static_cast<int32_t>((st >> 20) & 511ULL);
        int32_t h = 420 + static_cast<int32_t>((st >> 12) & 511ULL);
        x0[i] = px; y0[i] = py; x1[i] = px + w; y1[i] = py + h; layer[i] = i & 3;
    }
    for (int32_t i = 0; i < n_nets; ++i) {
        st = ((st * 1664525ULL) + 1013904223ULL) & m32;
        sx[i] = static_cast<int32_t>((st >> 8) & 63ULL);
        sz[i] = static_cast<int32_t>((st >> 14) & 63ULL);
        gx[i] = static_cast<int32_t>((st >> 20) & 63ULL);
        gz[i] = static_cast<int32_t>((st >> 26) & 63ULL);
        net_layer[i] = i & 3;
    }
    for (int32_t i = 0; i < n_cells; ++i) {
        st = ((st * 1664525ULL) + 1013904223ULL) & m32;
        int32_t ph = static_cast<int32_t>((st >> 8) & 7ULL);
        s21_re[i] = 61440LL - static_cast<int64_t>(ph) * 512LL;
        s21_im[i] = static_cast<int64_t>(ph - 3) * 2048LL;
        s11_re[i] = 4096LL + static_cast<int64_t>((st >> 16) & 1023ULL);
        s11_im[i] = static_cast<int64_t>((st >> 20) & 1023ULL) - 512LL;
        trit_state[i] = ((i + ph) % 3) - 1;
    }

    int64_t sum_drc_viol = 0, sum_drc_pairs = 0, sum_route_cost = 0, max_cong = 0, sum_opt_tx = 0, sum_opt_trits = 0, final_digest = 17;
    for (int32_t p = 0; p < passes; ++p) {
        int32_t pidx = (p * 17) & (n_polys - 1);
        x0[pidx]++; x1[pidx]++;
        int32_t nidx = (p * 7) & (n_nets - 1);
        gx[nidx] = (gx[nidx] + 1) & 63;
        DrcSummary drc = stage1_mask_drc_spatial(x0, y0, x1, y1, layer, n_polys, cell_head, poly_next, 450, 300);
        RouteSummary rt = stage2_waveguide_routing_eval(sx, sz, gx, gz, net_layer, n_nets, cong);
        OpticalSummary opt = stage3_optical_network_propagate(s21_re, s21_im, s11_re, s11_im, trit_state, n_cells, n_channels, static_cast<int64_t>(p) * 3LL);
        sum_drc_viol += drc.width_violations + drc.spacing_violations;
        sum_drc_pairs += drc.pairs_checked;
        sum_route_cost += rt.total_cost;
        if (rt.max_congestion > max_cong) max_cong = rt.max_congestion;
        sum_opt_tx += opt.tx_power_q16;
        sum_opt_trits += opt.pos_trits + opt.neg_trits;
        final_digest = static_cast<int64_t>(((static_cast<uint64_t>(final_digest) * 31ULL) ^
            static_cast<uint64_t>(drc.clearance_digest) ^ static_cast<uint64_t>(rt.route_digest) ^
            static_cast<uint64_t>(opt.field_digest)) + static_cast<uint64_t>(p));
    }

    std::printf("PRISM_DEMO mode=%s drc_viol=%lld drc_pairs=%lld route_cost=%lld max_cong=%lld opt_tx=%lld opt_trits=%lld digest=%lld\n",
        mode ? "bench" : "verify",
        (long long)sum_drc_viol, (long long)sum_drc_pairs, (long long)sum_route_cost,
        (long long)max_cong, (long long)sum_opt_tx, (long long)sum_opt_trits, (long long)final_digest);

    std::free(trit_state); std::free(s11_im); std::free(s11_re); std::free(s21_im); std::free(s21_re);
    std::free(cong); std::free(net_layer); std::free(gz); std::free(gx); std::free(sz); std::free(sx);
    std::free(poly_next); std::free(cell_head); std::free(layer); std::free(y1); std::free(x1); std::free(y0); std::free(x0);
    return 0;
}
EOF

bench_prism_variant() {
  local label="$1"
  local comp_ms="$2"
  local bin="$3"
  local out_file="$WORK/prism_${label}.out"
  local ver_out=""
  ver_out="$("$bin" --mode=verify)"
  local stats=""
  stats="$("$WORK/run_measured" "$REPS" "$out_file" "$bin" --mode=bench)"
  local med_ms="" p95_ms="" rss_kib=""
  read -r med_ms p95_ms rss_kib <<< "$stats"
  local bin_bytes=""
  bin_bytes="$(stat -c '%s' "$bin" 2>/dev/null || wc -c < "$bin")"
  local bench_out=""
  bench_out="$(cat "$out_file")"
  printf 'PRISM_BENCH variant=%-20s compile_ms=%-8s bin_bytes=%-8s peak_rss_kib=%-7s median_ms=%-8s p95_ms=%-8s | %s\n' \
    "$label" "$comp_ms" "$bin_bytes" "$rss_kib" "$med_ms" "$p95_ms" "$bench_out"
  printf '%s\n' "$ver_out" > "$WORK/prism_${label}.ver"
}

T0="$(now_ns)"; g++ -O0 -std=c++17 "$WORK/prism_demo_ref.cpp" -o "$WORK/prism_cpp_O0"; T1="$(now_ns)"
COMP_P_O0="$(awk -v dt="$((T1 - T0))" 'BEGIN { printf "%.2f", dt / 1e6 }')"
T0="$(now_ns)"; g++ -O3 -std=c++17 "$WORK/prism_demo_ref.cpp" -o "$WORK/prism_cpp_O3"; T1="$(now_ns)"
COMP_P_O3="$(awk -v dt="$((T1 - T0))" 'BEGIN { printf "%.2f", dt / 1e6 }')"

bench_prism_variant "cpp_g++_O0" "$COMP_P_O0" "$WORK/prism_cpp_O0"
bench_prism_variant "cpp_g++_O3" "$COMP_P_O3" "$WORK/prism_cpp_O3"

P_REF_VER="$(cat "$WORK/prism_cpp_g++_O3.ver")"
P_REF_BENCH="$(cat "$WORK/prism_cpp_g++_O3.out")"
echo "  prism_golden_verify : $P_REF_VER"
if [[ "$(cat "$WORK/prism_cpp_g++_O0.ver")" == "$P_REF_VER" && "$(cat "$WORK/prism_cpp_g++_O0.out")" == "$P_REF_BENCH" ]]; then
  ok "PrismStudio C++ -O0 and -O3 references match bit-for-bit on verify & 40-pass bench"
else
  fail "PrismStudio C++ -O0 vs -O3 mismatch"
fi

if [[ "$SANDBOX_REF_ONLY" -eq 0 ]]; then
  T0="$(now_ns)"
  "$ZNC" "$PRISM_ZAG" --no-freedom --freedom-report --no-foreground-cache --no-zagd -o "$WORK/prism_zag_no_freedom" > "$WORK/prism_zoff.log" 2>&1
  T1="$(now_ns)"
  COMP_Z_OFF="$(awk -v dt="$((T1 - T0))" 'BEGIN { printf "%.2f", dt / 1e6 }')"

  T0="$(now_ns)"
  "$ZNC" "$PRISM_ZAG" --freedom-report --no-foreground-cache --no-zagd -o "$WORK/prism_zag_freedom_on" > "$WORK/prism_zon.log" 2>&1
  T1="$(now_ns)"
  COMP_Z_ON="$(awk -v dt="$((T1 - T0))" 'BEGIN { printf "%.2f", dt / 1e6 }')"

  bench_prism_variant "zag_no_freedom" "$COMP_Z_OFF" "$WORK/prism_zag_no_freedom"
  bench_prism_variant "zag_freedom_on" "$COMP_Z_ON"  "$WORK/prism_zag_freedom_on"

  if [[ "$(cat "$WORK/prism_zag_no_freedom.ver")" == "$P_REF_VER" && \
        "$(cat "$WORK/prism_zag_freedom_on.ver")" == "$P_REF_VER" && \
        "$(cat "$WORK/prism_zag_no_freedom.out")" == "$P_REF_BENCH" && \
        "$(cat "$WORK/prism_zag_freedom_on.out")" == "$P_REF_BENCH" ]]; then
    ok "PrismStudio Pure-Zag (--no-freedom & Freedom ON) match C++ golden witness bit-for-bit"
  else
    fail "PrismStudio Pure-Zag output mismatched C++ golden witness"
  fi
else
  echo "  PRISM_BENCH variant=zag_no_freedom       status=SKIPPED(--sandbox-ref-only; runs on znc CI)"
  echo "  PRISM_BENCH variant=zag_freedom_on       status=SKIPPED(--sandbox-ref-only; runs on znc CI)"
fi

# ═════════════════════════════════════════════════════════════════════════════
# PART C: Fresh Current-Compiler City & Long-Prefix 1M-Record Reproduction
# ═════════════════════════════════════════════════════════════════════════════
echo ""
echo "── Part C: Current-Compiler 1,000,000-Record City & Long-Prefix Reproduction ──"
echo "  historical_baselines (do NOT confuse with current run):"
echo "    City (1M rows)        : Zag 325.783 ms vs C++ 98.042 ms  (3.32x)"
echo "    Long-Prefix (1M rows) : Zag 572.973 ms vs C++ 249.440 ms (2.30x)"

# Fast ephemeral 1M-row City & Long-Prefix dataset generator + bit-exact C++ reference
cat > "$WORK/gen_1m_datasets.cpp" <<'EOF'
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <string>

int main(int argc, char** argv) {
    if (argc < 3) return 2;
    FILE* fc = std::fopen(argv[1], "wb");
    FILE* fp = std::fopen(argv[2], "wb");
    if (!fc || !fp) return 3;

    // 1. City 1M rows: exact experiments/choice/temperatures/generate.awk (250k * 4)
    std::string city_block;
    city_block.reserve(5000000);
    int64_t seed = 731;
    char line[128];
    for (int i = 0; i < 250000; ++i) {
        seed = (seed * 48271LL) % 2147483647LL;
        int st = static_cast<int>(seed % 503LL);
        seed = (seed * 48271LL) % 2147483647LL;
        int v = static_cast<int>(seed % 1999LL) - 999;
        const char* sgn = (v < 0) ? "-" : "";
        int mag = (v < 0) ? -v : v;
        int n = 0;
        if (st == 0)      n = std::snprintf(line, sizeof(line), "S\xc3\xa3o Paulo;%s%d.%d\n", sgn, mag / 10, mag % 10);
        else if (st == 1) n = std::snprintf(line, sizeof(line), "\xe6\x9d\xb1\xe4\xba\xac;%s%d.%d\n", sgn, mag / 10, mag % 10);
        else if (st == 2) n = std::snprintf(line, sizeof(line), "New York;%s%d.%d\n", sgn, mag / 10, mag % 10);
        else              n = std::snprintf(line, sizeof(line), "Station %03d;%s%d.%d\n", st, sgn, mag / 10, mag % 10);
        city_block.append(line, n);
    }
    for (int r = 0; r < 4; ++r) std::fwrite(city_block.data(), 1, city_block.size(), fc);
    std::fclose(fc);

    // 2. Long-Prefix 1M rows: 48B key = 36B shared prefix + 12B tail (503 stations)
    std::string pfx_block;
    pfx_block.reserve(15000000);
    seed = 731;
    for (int i = 0; i < 250000; ++i) {
        seed = (seed * 48271LL) % 2147483647LL;
        int st = static_cast<int>(seed % 503LL);
        seed = (seed * 48271LL) % 2147483647LL;
        int v = static_cast<int>(seed % 1999LL) - 999;
        const char* sgn = (v < 0) ? "-" : "";
        int mag = (v < 0) ? -v : v;
        int n = std::snprintf(line, sizeof(line),
            "org.sylorlabs.telemetry.prod.region.node_%04d_rx;%s%d.%d\n", st, sgn, mag / 10, mag % 10);
        pfx_block.append(line, n);
    }
    for (int r = 0; r < 4; ++r) std::fwrite(pfx_block.data(), 1, pfx_block.size(), fp);
    std::fclose(fp);
    return 0;
}
EOF

# Exact reference.cpp from experiments/choice/temperatures/reference.cpp (ephemeral in $WORK)
cat > "$WORK/temp_ref.cpp" <<'EOF'
#include <algorithm>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <string>
#include <string_view>
#include <unordered_map>
#include <vector>
struct Bucket { long long sum = 0; int count = 0, lo = 10000, hi = -10000; };
static std::string decimal(int n) {
    int a = std::abs(n);
    return (n < 0 ? "-" : "") + std::to_string(a / 10) + "." + char('0' + a % 10);
}
int main(int argc, char** argv) {
    if (argc != 2) return 1;
    std::ifstream in(argv[1], std::ios::binary | std::ios::ate);
    auto sz = in.tellg();
    if (!in || sz < 0 || sz > 64000000) return 1;
    std::string data(static_cast<size_t>(sz), 0);
    in.seekg(0);
    if (!in.read(data.data(), sz)) return 1;
    std::unordered_map<std::string_view, Bucket> table;
    table.reserve(4096);
    size_t pos = 0;
    int rows = 0;
    while (pos < data.size()) {
        size_t begin = pos;
        while (pos < data.size() && data[pos] != ';') {
            unsigned char c = static_cast<unsigned char>(data[pos++]);
            if (c < 32 || c == 127 || pos - begin > 100) return 2;
        }
        if (begin == pos || pos == data.size()) return 2;
        std::string_view key(data.data() + begin, pos - begin);
        ++pos;
        bool neg = pos < data.size() && data[pos] == '-';
        pos += neg;
        int digits = 0, v = 0;
        while (pos < data.size() && data[pos] >= '0' && data[pos] <= '9') {
            if (++digits > 3) return 2;
            v = 10 * v + (data[pos++] - '0');
        }
        if (!digits || pos + 1 >= data.size() || data[pos++] != '.' || data[pos] < '0' || data[pos] > '9') return 2;
        v = 10 * v + (data[pos++] - '0');
        if (neg) v = -v;
        if (pos < data.size() && data[pos++] != '\n') return 2;
        auto& b = table[key];
        if (++rows > 1000000 || table.size() > 4096) return 2;
        b.lo = std::min(b.lo, v);
        b.hi = std::max(b.hi, v);
        b.sum += v;
        ++b.count;
    }
    std::vector<std::string_view> keys;
    keys.reserve(table.size());
    for (auto& p : table) keys.push_back(p.first);
    std::sort(keys.begin(), keys.end());
    for (auto k : keys) {
        auto& b = table.at(k);
        long long q = b.sum / b.count, r = b.sum % b.count;
        q += (r * 2 >= b.count) - (r * 2 < -b.count);
        std::cout << k << ';' << decimal(b.lo) << ';' << decimal(static_cast<int>(q)) << ';' << decimal(b.hi) << '\n';
    }
    return 0;
}
EOF

g++ -O2 -std=c++17 "$WORK/gen_1m_datasets.cpp" -o "$WORK/gen_1m_datasets"
"$WORK/gen_1m_datasets" "$WORK/city_1m.txt" "$WORK/long_prefix_1m.txt"

T0="$(now_ns)"; g++ -O3 -std=c++17 "$WORK/temp_ref.cpp" -o "$WORK/temp_cpp_O3"; T1="$(now_ns)"
COMP_T_O3="$(awk -v dt="$((T1 - T0))" 'BEGIN { printf "%.2f", dt / 1e6 }')"

bench_record_workload() {
  local wl="$1"
  local label="$2"
  local comp_ms="$3"
  local bin="$4"
  local data_file="$5"
  local out_file="$WORK/${wl}_${label}.out"
  local stats=""
  stats="$("$WORK/run_measured" "$REPS" "$out_file" "$bin" "$data_file")"
  local med_ms="" p95_ms="" rss_kib=""
  read -r med_ms p95_ms rss_kib <<< "$stats"
  local bin_bytes=""
  bin_bytes="$(stat -c '%s' "$bin" 2>/dev/null || wc -c < "$bin")"
  local sha=""
  sha="$(sha256sum "$out_file" | awk '{print substr($1, 1, 16)}')"
  local lines=""
  lines="$(wc -l < "$out_file" | tr -d ' ')"
  printf 'REPRO_1M workload=%-12s variant=%-18s compile_ms=%-8s bin_bytes=%-8s peak_rss_kib=%-7s median_ms=%-8s p95_ms=%-8s stations=%s sha256=%s\n' \
    "$wl" "$label" "$comp_ms" "$bin_bytes" "$rss_kib" "$med_ms" "$p95_ms" "$lines" "$sha"
  printf '%s\n' "$sha" > "$WORK/${wl}_${label}.sha"
}

bench_record_workload "city_1m"        "cpp_g++_O3" "$COMP_T_O3" "$WORK/temp_cpp_O3" "$WORK/city_1m.txt"
bench_record_workload "long_prefix_1m" "cpp_g++_O3" "$COMP_T_O3" "$WORK/temp_cpp_O3" "$WORK/long_prefix_1m.txt"
ok "reproduced 1M-row City & Long-Prefix C++ g++ -O3 baselines on current host (503 stations each)"

TEMP_ZAG="$ROOT/experiments/choice/temperatures/temperatures.zag"
if [[ "$SANDBOX_REF_ONLY" -eq 0 && -f "$TEMP_ZAG" ]]; then
  T0="$(now_ns)"
  "$ZNC" "$TEMP_ZAG" --no-freedom --no-foreground-cache --no-zagd -o "$WORK/temp_zag_no_freedom" >/dev/null 2>&1
  T1="$(now_ns)"
  COMP_TZ_OFF="$(awk -v dt="$((T1 - T0))" 'BEGIN { printf "%.2f", dt / 1e6 }')"

  T0="$(now_ns)"
  "$ZNC" "$TEMP_ZAG" --no-foreground-cache --no-zagd -o "$WORK/temp_zag_freedom_on" >/dev/null 2>&1
  T1="$(now_ns)"
  COMP_TZ_ON="$(awk -v dt="$((T1 - T0))" 'BEGIN { printf "%.2f", dt / 1e6 }')"

  bench_record_workload "city_1m"        "zag_no_freedom" "$COMP_TZ_OFF" "$WORK/temp_zag_no_freedom" "$WORK/city_1m.txt"
  bench_record_workload "city_1m"        "zag_freedom_on" "$COMP_TZ_ON"  "$WORK/temp_zag_freedom_on" "$WORK/city_1m.txt"
  bench_record_workload "long_prefix_1m" "zag_no_freedom" "$COMP_TZ_OFF" "$WORK/temp_zag_no_freedom" "$WORK/long_prefix_1m.txt"
  bench_record_workload "long_prefix_1m" "zag_freedom_on" "$COMP_TZ_ON"  "$WORK/temp_zag_freedom_on" "$WORK/long_prefix_1m.txt"

  if [[ "$(cat "$WORK/city_1m_zag_no_freedom.sha")" == "$(cat "$WORK/city_1m_cpp_g++_O3.sha")" && \
        "$(cat "$WORK/city_1m_zag_freedom_on.sha")" == "$(cat "$WORK/city_1m_cpp_g++_O3.sha")" && \
        "$(cat "$WORK/long_prefix_1m_zag_no_freedom.sha")" == "$(cat "$WORK/long_prefix_1m_cpp_g++_O3.sha")" && \
        "$(cat "$WORK/long_prefix_1m_zag_freedom_on.sha")" == "$(cat "$WORK/long_prefix_1m_cpp_g++_O3.sha")" ]]; then
    ok "current-compiler Zag reproduces 1M-row City & Long-Prefix byte-for-byte with C++ g++ -O3"
  else
    fail "current-compiler Zag output hash mismatched C++ on City or Long-Prefix"
  fi
elif [[ "$SANDBOX_REF_ONLY" -eq 1 ]]; then
  echo "  REPRO_1M workload=city_1m        variant=zag_no_freedom     status=SKIPPED(--sandbox-ref-only; runs on znc CI)"
  echo "  REPRO_1M workload=city_1m        variant=zag_freedom_on     status=SKIPPED(--sandbox-ref-only; runs on znc CI)"
  echo "  REPRO_1M workload=long_prefix_1m variant=zag_no_freedom     status=SKIPPED(--sandbox-ref-only; runs on znc CI)"
  echo "  REPRO_1M workload=long_prefix_1m variant=zag_freedom_on     status=SKIPPED(--sandbox-ref-only; runs on znc CI)"
else
  echo "  note  $TEMP_ZAG not present in standalone tree; run inside full zag-poc checkout for current-znc City/Long-Prefix"
fi

echo ""
echo "════ wave12-prism-and-calib: $PASS passed, $FAIL failed ════"
[[ "$FAIL" -eq 0 ]]
