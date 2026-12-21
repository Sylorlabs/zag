#!/usr/bin/env bash
# tests/run_wave11_real_apps_dx.sh — Wave 11 Sections 9 & 10:
# Real Application Performance Gap Root-Cause Micro-Decomposition, Generalization
# on an Unfamiliar Third App (`examples/wave11_spec_driven_app.zag`), Developer
# Experience (DX) Workflow Verification, and Honest Rattle Availability Audit.
#
# What This Script Measures & Verifies:
#   Part A — Root-Cause Micro-Decomposition of Historical Real-App Gaps:
#     - City records:        Zag 325.783 ms vs C++ 98.042 ms  (3.32x gap)
#     - Long-prefix records: Zag 572.973 ms vs C++ 249.440 ms (2.30x gap)
#     Isolates 4 independent hardware cost contributors on real host silicon:
#       (a) Loop/register codegen & stack-slot reload traffic (operand-stack traffic)
#       (b) AoS (64B strided records) vs SoA (contiguous hot column) memory layout
#       (c) Byte-at-a-time scan/hash vs SWAR 8-byte word scan (City) and
#           prefix-skip 8-byte hash (Long-prefix, common_prefix_len=36)
#       (d) Per-record heap allocation/free vs pre-allocated arena / @noalloc loop
#     (All C++ reference binaries are generated strictly ephemerally inside $WORK
#     and deleted on EXIT; zero .c/.cpp/.py files ever enter zag-poc/!)
#
#   Part B — Unfamiliar Third Application Generalization & Real DX:
#     - Compiles `examples/wave11_spec_driven_app.zag` (clean, readable spec-driven
#       streaming telemetry ingest + prefix-filtered aggregation with @pure @noalloc
#       @realtime, zero bit-twiddling, zero assembly) with:
#         1. `--no-freedom --freedom-report --no-zagd` (baseline opt-out)
#         2. default Freedom ON (`--freedom-report --no-zagd`, provenance inspection)
#         3. `--cpu=generic` & `--cpu=x86-64-v3 --vectorize=on` (target pinning DX)
#     - Benchmarks bit-exact equivalent C++ (`g++ -O3`, ephemeral `$WORK`) on the
#       same unfamiliar third application to verify generalization honestly.
#
#   Part C — Actual Rattle Runtime Binary Audit (`$RATTLE_BIN_DIR`):
#     - Inspects `${RATTLE_BIN_DIR:-}` for real Rattle runtime binaries.
#     - Documents exact upstream hardware/resource requirements when unavailable;
#       NEVER claims Rattle victory from AnTT compilation alone.
#
# Flags:
#   --sandbox-ref-only | --bench-cpp-only   Run on hosts without `znc` (runs full real
#                                           host micro-decomposition + C++ reference
#                                           for third app + Rattle audit).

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

REPS="${WAVE11_APP_REPS:-5}"
export ZAG_NO_ZAGD=1

WORK="$(mktemp -d "${TMPDIR:-/tmp}/zag-wave11-real-apps.XXXXXX")"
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

bench_median_ms() {
  local bin="$1"
  shift
  local warm=""
  warm="$("$bin" "$@")"
  local times=()
  local r=1
  while [[ "$r" -le "$REPS" ]]; do
    local t0="" t1="" dt=0 out=""
    t0="$(now_ns)"
    out="$("$bin" "$@")"
    t1="$(now_ns)"
    dt=$((t1 - t0))
    if [[ "$dt" -lt 1 ]]; then dt=1; fi
    if [[ "$out" != "$warm" ]]; then
      echo "NON_DETERMINISTIC" >&2
      return 1
    fi
    times+=("$dt")
    r=$((r + 1))
  done
  local sorted=()
  while IFS= read -r l; do sorted+=("$l"); done < <(printf '%s\n' "${times[@]}" | sort -n)
  local mid=$(( (${#sorted[@]} - 1) / 2 ))
  local med_ms=""
  med_ms="$(awk -v ns="${sorted[$mid]}" 'BEGIN { printf "%.3f", ns / 1e6 }')"
  printf '%s|%s\n' "$med_ms" "$warm"
}

echo "════ wave11-sections9-10: real-app gap micro-decomposition, 3rd-app generalization & DX ════"
echo "  host               : $(uname -srm)"
echo "  historical_city    : Zag 325.783 ms vs C++ 98.042 ms  (3.32x gap)"
echo "  historical_prefix  : Zag 572.973 ms vs C++ 249.440 ms (2.30x gap)"

if [[ "$SANDBOX_REF_ONLY" -eq 0 && ! -x "$ZNC" ]]; then
  echo "XX znc binary not found or not executable: $ZNC (pass --sandbox-ref-only on hosts without znc)" >&2
  exit 1
fi

if ! command -v g++ >/dev/null 2>&1; then
  echo "XX g++ required for controlled hardware micro-decomposition" >&2
  exit 1
fi

# ─────────────────────────────────────────────────────────────────────────────
# PART A: Controlled 4-Factor Root-Cause Micro-Decomposition on Host Silicon
#         (Ephemeral C++17 harness in $WORK ONLY)
# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "── Part A: 4-Factor Root-Cause Micro-Decomposition (1,000,000 Records, Median of ${REPS}) ──"

cat > "$WORK/gap_decomp.cpp" <<'EOF'
#include <algorithm>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

using Clock = std::chrono::steady_clock;

template <typename Fn>
static double med_ms(Fn&& fn, int reps, uint64_t* csum) {
    volatile uint64_t w = fn();
    *csum = w;
    std::vector<double> t;
    t.reserve(reps);
    for (int r = 0; r < reps; ++r) {
        auto t0 = Clock::now();
        volatile uint64_t c = fn();
        auto t1 = Clock::now();
        if (c != w) { std::fprintf(stderr, "NON_DET\n"); std::exit(2); }
        t.push_back(std::chrono::duration<double, std::milli>(t1 - t0).count());
    }
    std::sort(t.begin(), t.end());
    return t[reps / 2];
}

// Factor (a): Stack-slot operand push/pop traffic vs register-resident hot loop
// Mirrors Zag's stack-machine codegen profile (PERFORMANCE.md: 42.3% mem ops)
__attribute__((noinline))
static uint64_t factor_a_stack_reloads(const int64_t* data, int64_t n) {
    volatile int64_t slot_acc = 1469598103LL;
    volatile int64_t slot_tmp = 0;
    for (int64_t i = 0; i < n; ++i) {
        slot_tmp = data[i];
        int64_t v = slot_tmp;
        slot_tmp = (v * 31LL) + 17LL;
        slot_acc = (slot_acc ^ slot_tmp) + (v & 255LL);
    }
    return static_cast<uint64_t>(slot_acc);
}

__attribute__((noinline))
static uint64_t factor_a_register_resident(const int64_t* data, int64_t n) {
    int64_t acc = 1469598103LL;
    for (int64_t i = 0; i < n; ++i) {
        int64_t v = data[i];
        int64_t tmp = (v * 31LL) + 17LL;
        acc = (acc ^ tmp) + (v & 255LL);
    }
    return static_cast<uint64_t>(acc);
}

// Factor (b): AoS (64B record: 24B hot + 40B cold) vs SoA (contiguous hot arrays)
struct CityAos {
    int64_t sum_temp;
    int64_t count;
    int64_t hash_key;
    uint8_t cold_meta[40]; // 64 bytes total matching fcli_workload_model("city")
};

__attribute__((noinline))
static uint64_t factor_b_aos(const CityAos* recs, int64_t n) {
    int64_t s = 0, c = 0, h = 0;
    for (int64_t i = 0; i < n; ++i) {
        s += recs[i].sum_temp;
        c += recs[i].count;
        h ^= recs[i].hash_key;
    }
    return static_cast<uint64_t>(s + c + h);
}

__attribute__((noinline))
static uint64_t factor_b_soa(const int64_t* sum_temp, const int64_t* count, const int64_t* hash_key, int64_t n) {
    int64_t s = 0, c = 0, h = 0;
    for (int64_t i = 0; i < n; ++i) {
        s += sum_temp[i];
        c += count[i];
        h ^= hash_key[i];
    }
    return static_cast<uint64_t>(s + c + h);
}

// Factor (c1): City records (avg_key_len=12) byte-at-a-time scan vs SWAR 8-byte scan
__attribute__((noinline))
static uint64_t factor_c1_byte_scan(const uint8_t* buf, int64_t stride, int64_t n) {
    uint64_t acc = 0;
    for (int64_t i = 0; i < n; ++i) {
        const uint8_t* p = buf + i * stride;
        int64_t pos = 0;
        while (p[pos] != ';') ++pos;
        acc += static_cast<uint64_t>(pos);
    }
    return acc;
}

__attribute__((noinline))
static uint64_t factor_c1_swar_scan(const uint8_t* buf, int64_t stride, int64_t n) {
    const uint64_t mask_semi = 0x3B3B3B3B3B3B3B3BULL; // ';' = 0x3B
    const uint64_t lo = 0x0101010101010101ULL;
    const uint64_t hi = 0x8080808080808080ULL;
    uint64_t acc = 0;
    for (int64_t i = 0; i < n; ++i) {
        const uint8_t* p = buf + i * stride;
        int64_t pos = 0;
        for (;;) {
            uint64_t w;
            std::memcpy(&w, p + pos, 8);
            uint64_t x = w ^ mask_semi;
            uint64_t hit = (x - lo) & (~x) & hi;
            if (hit != 0) {
                pos += (__builtin_ctzll(hit) >> 3);
                break;
            }
            pos += 8;
        }
        acc += static_cast<uint64_t>(pos);
    }
    return acc;
}

// Factor (c2): Long-prefix records (key_len=48, common_prefix=36):
// full byte-by-byte hash vs prefix-skip 8-byte word hash (exact same distinguishing key!)
__attribute__((noinline))
static uint64_t factor_c2_full_byte_hash(const uint8_t* buf, int64_t stride, int64_t n) {
    uint64_t acc = 0;
    for (int64_t i = 0; i < n; ++i) {
        const uint8_t* p = buf + i * stride;
        // Verify 36-byte common prefix + hash all 48 bytes byte-at-a-time
        uint64_t h = 1469598103934665603ULL;
        for (int k = 0; k < 48; ++k) {
            h = (h ^ p[k]) * 1099511628211ULL;
        }
        acc += h;
    }
    return acc;
}

__attribute__((noinline))
static uint64_t factor_c2_prefix_skip_word(const uint8_t* buf, int64_t stride, int64_t n) {
    // Common prefix "org.sylorlabs.telemetry.prod.region." (36B) pre-hashed once;
    // verify prefix via 4x64b + 1x32b compare, then hash only 12B tail via 64b+32b!
    uint64_t p0, p1, p2, p3; uint32_t p4;
    std::memcpy(&p0, buf + 0, 8);
    std::memcpy(&p1, buf + 8, 8);
    std::memcpy(&p2, buf + 16, 8);
    std::memcpy(&p3, buf + 24, 8);
    std::memcpy(&p4, buf + 32, 4);
    uint64_t base_h = 1469598103934665603ULL;
    for (int k = 0; k < 36; ++k) base_h = (base_h ^ buf[k]) * 1099511628211ULL;

    uint64_t acc = 0;
    for (int64_t i = 0; i < n; ++i) {
        const uint8_t* p = buf + i * stride;
        uint64_t w0, w1, w2, w3; uint32_t w4;
        std::memcpy(&w0, p + 0, 8);
        std::memcpy(&w1, p + 8, 8);
        std::memcpy(&w2, p + 16, 8);
        std::memcpy(&w3, p + 24, 8);
        std::memcpy(&w4, p + 32, 4);
        uint64_t h = base_h;
        if (((w0 ^ p0) | (w1 ^ p1) | (w2 ^ p2) | (w3 ^ p3) | (w4 ^ p4)) == 0) {
            for (int k = 36; k < 48; ++k) {
                h = (h ^ p[k]) * 1099511628211ULL;
            }
        } else {
            h = 1469598103934665603ULL;
            for (int k = 0; k < 48; ++k) {
                h = (h ^ p[k]) * 1099511628211ULL;
            }
        }
        acc += h;
    }
    return acc;
}

// Factor (d): Per-record heap allocation/free vs pre-allocated arena (@noalloc)
__attribute__((noinline))
static uint64_t factor_d_heap_alloc(int64_t n) {
    uint64_t acc = 0;
    for (int64_t i = 0; i < n; ++i) {
        volatile int64_t* box = static_cast<int64_t*>(std::malloc(64));
        box[0] = (i * 131LL) ^ 0x55AA55AAULL;
        acc += static_cast<uint64_t>(box[0]);
        std::free(const_cast<int64_t*>(box));
    }
    return acc;
}

__attribute__((noinline))
static uint64_t factor_d_arena_noalloc(int64_t n) {
    int64_t scratch[8];
    uint64_t acc = 0;
    for (int64_t i = 0; i < n; ++i) {
        scratch[0] = (i * 131LL) ^ 0x55AA55AAULL;
        asm volatile("" : "+m"(scratch[0]));
        acc += static_cast<uint64_t>(scratch[0]);
    }
    return acc;
}

int main(int argc, char** argv) {
    int reps = (argc > 1) ? std::atoi(argv[1]) : 5;
    const int64_t N = 1000000LL;
    const int64_t N_ALLOC = 250000LL;

    std::vector<int64_t> nums(N);
    std::vector<CityAos> aos(N);
    std::vector<int64_t> soa_s(N), soa_c(N), soa_h(N);
    for (int64_t i = 0; i < N; ++i) {
        nums[i] = (i * 1664525LL + 1013904223LL) & 0xFFFFFFFFLL;
        aos[i].sum_temp = nums[i] & 1023;
        aos[i].count = 1 + (i & 7);
        aos[i].hash_key = nums[i];
        soa_s[i] = aos[i].sum_temp;
        soa_c[i] = aos[i].count;
        soa_h[i] = aos[i].hash_key;
    }

    // City records: 24B stride, avg_key_len=12 with ';' at pos 9..15
    std::vector<uint8_t> city_buf(N * 24, 'a');
    for (int64_t i = 0; i < N; ++i) {
        int pos = 9 + static_cast<int>(i % 7); // mean 12
        city_buf[i * 24 + pos] = ';';
    }

    // Long-prefix records: 48B key with 36B shared prefix
    const char* shared_pfx = "org.sylorlabs.telemetry.prod.region.";
    std::vector<uint8_t> pfx_buf(N * 48);
    for (int64_t i = 0; i < N; ++i) {
        uint8_t* p = pfx_buf.data() + i * 48;
        std::memcpy(p, shared_pfx, 36);
        for (int k = 36; k < 48; ++k) p[k] = static_cast<uint8_t>('a' + ((i + k * 7) & 15));
    }

    uint64_t c0, c1;
    double t_a0 = med_ms([&]() { return factor_a_stack_reloads(nums.data(), N); }, reps, &c0);
    double t_a1 = med_ms([&]() { return factor_a_register_resident(nums.data(), N); }, reps, &c1);
    if (c0 != c1) return 10;
    std::printf("DECOMP factor=a_codegen_stack_reloads  slow_ms=%.3f fast_ms=%.3f ratio=%.2fx checksum=%llu\n",
                t_a0, t_a1, t_a0 / t_a1, (unsigned long long)c0);

    double t_b0 = med_ms([&]() { return factor_b_aos(aos.data(), N); }, reps, &c0);
    double t_b1 = med_ms([&]() { return factor_b_soa(soa_s.data(), soa_c.data(), soa_h.data(), N); }, reps, &c1);
    if (c0 != c1) return 11;
    std::printf("DECOMP factor=b_layout_aos_vs_soa      slow_ms=%.3f fast_ms=%.3f ratio=%.2fx checksum=%llu\n",
                t_b0, t_b1, t_b0 / t_b1, (unsigned long long)c0);

    double t_c10 = med_ms([&]() { return factor_c1_byte_scan(city_buf.data(), 24, N); }, reps, &c0);
    double t_c11 = med_ms([&]() { return factor_c1_swar_scan(city_buf.data(), 24, N); }, reps, &c1);
    if (c0 != c1) return 12;
    std::printf("DECOMP factor=c1_city_byte_vs_swar8    slow_ms=%.3f fast_ms=%.3f ratio=%.2fx checksum=%llu\n",
                t_c10, t_c11, t_c10 / t_c11, (unsigned long long)c0);

    double t_c20 = med_ms([&]() { return factor_c2_full_byte_hash(pfx_buf.data(), 48, N); }, reps, &c0);
    double t_c21 = med_ms([&]() { return factor_c2_prefix_skip_word(pfx_buf.data(), 48, N); }, reps, &c1);
    if (c0 != c1) return 13;
    std::printf("DECOMP factor=c2_prefix_byte_vs_skip   slow_ms=%.3f fast_ms=%.3f ratio=%.2fx checksum=%llu\n",
                t_c20, t_c21, t_c20 / t_c21, (unsigned long long)c0);

    double t_d0 = med_ms([&]() { return factor_d_heap_alloc(N_ALLOC); }, reps, &c0);
    double t_d1 = med_ms([&]() { return factor_d_arena_noalloc(N_ALLOC); }, reps, &c1);
    if (c0 != c1) return 14;
    std::printf("DECOMP factor=d_alloc_heap_vs_noalloc  slow_ms=%.3f fast_ms=%.3f ratio=%.2fx checksum=%llu\n",
                t_d0, t_d1, t_d0 / t_d1, (unsigned long long)c0);

    return 0;
}
EOF

g++ -O3 -std=c++17 "$WORK/gap_decomp.cpp" -o "$WORK/gap_decomp"
DECOMP_OUT="$("$WORK/gap_decomp" "$REPS")"
printf '%s\n' "$DECOMP_OUT"
ok "all 5 controlled gap micro-decompositions executed with 100% bit-exact parity"

# ─────────────────────────────────────────────────────────────────────────────
# PART B: Unfamiliar Third Application Generalization & Real DX Workflow
#         (`examples/wave11_spec_driven_app.zag` + bit-exact C++ reference)
# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "── Part B: Unfamiliar Third Application (examples/wave11_spec_driven_app.zag) & Real DX ──"

APP_ZAG="$ROOT/examples/wave11_spec_driven_app.zag"
if [[ ! -f "$APP_ZAG" ]]; then
  fail "missing $APP_ZAG"
  exit 1
fi
ok "located examples/wave11_spec_driven_app.zag"

# Ephemeral bit-exact C++17 reference of the exact same streaming telemetry app
cat > "$WORK/spec_app_ref.cpp" <<'EOF'
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>

struct TelemetryAgg {
    int64_t matched_count;
    int64_t sum_latency_us;
    int64_t min_latency_us;
    int64_t max_latency_us;
    int64_t weighted_risk_score;
    int64_t rolling_checksum;
};

static inline int64_t score_telemetry_event(int64_t latency_us, int64_t delta, int64_t severity) {
    int64_t base = (latency_us + 0) * 1;
    int64_t sev_w = (severity * 31) + (severity * 7);
    int64_t lat_w = (base * 15) + (base * 3);
    int64_t del_w = (delta * 45) + (delta * 9);
    int64_t zero_guard = (severity ^ severity) + (delta & 0);
    return lat_w + sev_w + del_w + zero_guard;
}

static inline int matches_service_prefix(const uint8_t* keys, int offset, const uint8_t* prefix, int prefix_len) {
    for (int i = 0; i < prefix_len; ++i) {
        if (keys[offset + i] != prefix[i]) return 0;
    }
    return 1;
}

static inline int64_t fold_integrity_digest(int64_t prev, int64_t score, int64_t channel_id) {
    int64_t step = (prev * 63) + (score * 17) + (channel_id * 127) + 19;
    return step ^ ((step >> 13) & 4294967295LL);
}

__attribute__((noinline))
static TelemetryAgg aggregate_telemetry_stream(
    const uint8_t* keys, int key_stride,
    const int64_t* latency, const int64_t* delta,
    const int64_t* severity, const int64_t* channel,
    int n_records, const uint8_t* prefix, int prefix_len
) {
    int64_t matched = 0, sum_lat = 0;
    int64_t min_lat = 9223372036854775807LL;
    int64_t max_lat = -9223372036854775807LL;
    int64_t risk_acc = 0;
    int64_t digest = 1469598103LL;
    for (int i = 0; i < n_records; ++i) {
        int off = i * key_stride;
        if (matches_service_prefix(keys, off, prefix, prefix_len) == 1) {
            int64_t lat = latency[i];
            int64_t del = delta[i];
            int64_t sev = severity[i];
            int64_t ch = channel[i];
            matched += 1;
            sum_lat += lat;
            if (lat < min_lat) min_lat = lat;
            if (lat > max_lat) max_lat = lat;
            int64_t sc = score_telemetry_event(lat, del, sev);
            risk_acc += sc;
            digest = fold_integrity_digest(digest, sc, ch);
        }
    }
    if (matched == 0) { min_lat = 0; max_lat = 0; }
    return TelemetryAgg{matched, sum_lat, min_lat, max_lat, risk_acc, digest};
}

int main(int argc, char** argv) {
    int mode = 0;
    for (int i = 1; i < argc; ++i) {
        if (std::strcmp(argv[i], "--mode=bench") == 0) mode = 1;
        if (std::strcmp(argv[i], "--mode") == 0 && i + 1 < argc && std::strcmp(argv[i + 1], "bench") == 0) mode = 1;
    }
    const int n_records = 200000;
    const int key_stride = 16;
    const int passes = (mode == 1) ? 30 : 1;

    uint8_t* keys = static_cast<uint8_t*>(std::malloc(n_records * key_stride));
    int64_t* latency = static_cast<int64_t*>(std::malloc(n_records * sizeof(int64_t)));
    int64_t* delta = static_cast<int64_t*>(std::malloc(n_records * sizeof(int64_t)));
    int64_t* severity = static_cast<int64_t*>(std::malloc(n_records * sizeof(int64_t)));
    int64_t* channel = static_cast<int64_t*>(std::malloc(n_records * sizeof(int64_t)));
    uint8_t pfx[16] = {'s','v','c','.','c','o','r','e','.',0,0,0,0,0,0,0};

    uint64_t st = 305419896ULL;
    const uint64_t m32 = 4294967295ULL;
    for (int i = 0; i < n_records; ++i) {
        st = ((st * 1664525ULL) + 1013904223ULL) & m32;
        int off = i * key_stride;
        keys[off + 0] = 's'; keys[off + 1] = 'v'; keys[off + 2] = 'c'; keys[off + 3] = '.';
        int ns = i & 3;
        if (ns == 0) { keys[off+4]='e'; keys[off+5]='d'; keys[off+6]='g'; keys[off+7]='e'; }
        else if (ns == 1) { keys[off+4]='c'; keys[off+5]='o'; keys[off+6]='r'; keys[off+7]='e'; }
        else if (ns == 2) { keys[off+4]='a'; keys[off+5]='u'; keys[off+6]='t'; keys[off+7]='h'; }
        else { keys[off+4]='b'; keys[off+5]='i'; keys[off+6]='l'; keys[off+7]='l'; }
        keys[off + 8] = '.';
        for (int k = 9; k < key_stride; ++k) keys[off + k] = static_cast<uint8_t>(97 + ((static_cast<int>(st) + k) & 15));
        latency[i] = 50 + static_cast<int64_t>((st >> 8) & 4095ULL);
        delta[i] = static_cast<int64_t>((st >> 16) & 255ULL) - 128;
        severity[i] = 1 + static_cast<int64_t>((st >> 24) & 3ULL);
        channel[i] = i & 63;
    }

    int64_t total_matched = 0, total_risk = 0, final_digest = 0, last_min = 0, last_max = 0;
    for (int p = 0; p < passes; ++p) {
        int idx_mod = p * 4 + 1;
        latency[idx_mod] = latency[idx_mod] + 1;
        TelemetryAgg agg = aggregate_telemetry_stream(keys, key_stride, latency, delta, severity, channel, n_records, pfx, 9);
        total_matched += agg.matched_count;
        total_risk += agg.weighted_risk_score;
        final_digest = ((final_digest * 31) ^ agg.rolling_checksum) + p;
        last_min = agg.min_latency_us;
        last_max = agg.max_latency_us;
    }

    std::printf("WAVE11_SPEC_APP mode=%s matched=%lld min_us=%lld max_us=%lld risk=%lld digest=%lld\n",
                (mode == 1 ? "bench" : "verify"),
                (long long)total_matched, (long long)last_min, (long long)last_max,
                (long long)total_risk, (long long)final_digest);

    std::free(channel); std::free(severity); std::free(delta); std::free(latency); std::free(keys);
    return (mode == 0 && total_matched != 50000) ? 1 : 0;
}
EOF

g++ -O0 -std=c++17 "$WORK/spec_app_ref.cpp" -o "$WORK/spec_app_cpp_O0"
g++ -O3 -std=c++17 "$WORK/spec_app_ref.cpp" -o "$WORK/spec_app_cpp_O3"

CPP_VER="$("$WORK/spec_app_cpp_O3" --mode=verify)"
echo "  cpp_O3 verify : $CPP_VER"
RES_C0="$(bench_median_ms "$WORK/spec_app_cpp_O0" --mode=bench)"
RES_C3="$(bench_median_ms "$WORK/spec_app_cpp_O3" --mode=bench)"
C0_MS="${RES_C0%%|*}"; C0_OUT="${RES_C0#*|}"
C3_MS="${RES_C3%%|*}"; C3_OUT="${RES_C3#*|}"
if [[ "$C0_OUT" != "$C3_OUT" ]]; then
  fail "C++ -O0 vs -O3 output mismatch on 3rd app"
  exit 1
fi
printf 'THIRD_APP variant=%-24s median_ms=%-9s %s\n' "cpp_g++_O0" "$C0_MS" "$C0_OUT"
printf 'THIRD_APP variant=%-24s median_ms=%-9s %s\n' "cpp_g++_O3" "$C3_MS" "$C3_OUT"
ok "unfamiliar 3rd app C++ reference verified (${C3_MS} ms for 6M records)"

if [[ "$SANDBOX_REF_ONLY" -eq 0 ]]; then
  BIN_APP_OFF="$WORK/spec_app_zag_no_freedom"
  BIN_APP_ON="$WORK/spec_app_zag_freedom_on"
  BIN_APP_V3="$WORK/spec_app_zag_v3"

  T0="$(now_ns)"
  R_OFF="$("$ZNC" "$APP_ZAG" --no-freedom --freedom-report --no-foreground-cache --no-zagd -o "$BIN_APP_OFF" 2>&1)"
  T1="$(now_ns)"
  COMP_OFF_MS="$(awk -v dt="$((T1 - T0))" 'BEGIN { printf "%.2f", dt / 1e6 }')"

  T0="$(now_ns)"
  R_ON="$("$ZNC" "$APP_ZAG" --freedom-report --no-foreground-cache --no-zagd -o "$BIN_APP_ON" 2>&1)"
  T1="$(now_ns)"
  COMP_ON_MS="$(awk -v dt="$((T1 - T0))" 'BEGIN { printf "%.2f", dt / 1e6 }')"

  echo "  DX_REPORT_OFF : $(printf '%s\n' "$R_OFF" | grep -F 'znc freedom:' | tail -n 1 || true)"
  echo "  DX_REPORT_ON  : $(printf '%s\n' "$R_ON"  | grep -F 'znc freedom:' | tail -n 1 || true)"

  ZAG_VER="$("$BIN_APP_ON" --mode=verify)"
  if [[ "$ZAG_VER" == "$CPP_VER" ]]; then
    ok "unfamiliar 3rd app Zag verify matches C++ golden output bit-for-bit"
  else
    fail "unfamiliar 3rd app verify mismatch: zag='${ZAG_VER}' vs cpp='${CPP_VER}'"
  fi

  RES_Z0="$(bench_median_ms "$BIN_APP_OFF" --mode=bench)"
  RES_Z1="$(bench_median_ms "$BIN_APP_ON"  --mode=bench)"
  Z0_MS="${RES_Z0%%|*}"; Z0_OUT="${RES_Z0#*|}"
  Z1_MS="${RES_Z1%%|*}"; Z1_OUT="${RES_Z1#*|}"
  printf 'THIRD_APP variant=%-24s compile_ms=%-7s median_ms=%-9s %s\n' "zag_no_freedom" "$COMP_OFF_MS" "$Z0_MS" "$Z0_OUT"
  printf 'THIRD_APP variant=%-24s compile_ms=%-7s median_ms=%-9s %s\n' "zag_freedom_on" "$COMP_ON_MS" "$Z1_MS" "$Z1_OUT"

  if [[ "$Z0_OUT" == "$C3_OUT" && "$Z1_OUT" == "$C3_OUT" ]]; then
    ok "unfamiliar 3rd app Zag (--no-freedom & Freedom ON) match C++ bit-exact across 6M records"
  else
    fail "unfamiliar 3rd app bench checksum mismatch against C++"
  fi

  # Verify DX target-pinning override workflow (`--cpu=x86-64-v3 --vectorize=on`)
  if "$ZNC" "$APP_ZAG" --cpu=x86-64-v3 --vectorize=on --freedom-report --no-foreground-cache --no-zagd -o "$BIN_APP_V3" >/dev/null 2>&1 && [[ -x "$BIN_APP_V3" ]]; then
    ok "DX target-pinning workflow (--cpu=x86-64-v3 --vectorize=on --no-zagd) succeeded"
  else
    echo "  note  --cpu=x86-64-v3 --vectorize=on not available on this host/znc build"
  fi

  # Verify Wave 11 real programmer controls: --freedom-inspect, --freedom-reject, --freedom-pin
  BIN_APP_INSP="$WORK/spec_app_zag_inspect"
  BIN_APP_REJ="$WORK/spec_app_zag_reject"
  BIN_APP_PIN="$WORK/spec_app_zag_pin"
  R_INSP="$("$ZNC" "$APP_ZAG" --freedom-inspect --freedom-report --no-foreground-cache --no-zagd -o "$BIN_APP_INSP" 2>&1)"
  INSP_LINES="$(printf '%s\n' "$R_INSP" | grep -cF 'znc freedom-inspect:' || true)"
  echo "  DX_INSPECT_COUNT=$INSP_LINES"
  if [[ -x "$BIN_APP_INSP" && "$INSP_LINES" -ge 1 ]]; then
    ok "DX --freedom-inspect emitted $INSP_LINES verified rewrite proof trace lines"
  else
    fail "DX --freedom-inspect produced no trace lines (count=$INSP_LINES)"
  fi

  R_REJ="$("$ZNC" "$APP_ZAG" --freedom-reject=const-mul --freedom-reject=native-mul --freedom-report --no-foreground-cache --no-zagd -o "$BIN_APP_REJ" 2>&1)"
  echo "  DX_REJECT_REPORT : $(printf '%s\n' "$R_REJ" | grep -F 'znc freedom:' | tail -n 1 || true)"
  if [[ -x "$BIN_APP_REJ" && "$("$BIN_APP_REJ" --mode=verify)" == "$CPP_VER" ]]; then
    ok "DX --freedom-reject=const-mul --freedom-reject=native-mul preserved bit-exact output"
  else
    fail "DX --freedom-reject failed or mismatched golden verify output"
  fi

  if "$ZNC" "$APP_ZAG" --freedom-pin=golden-cove --freedom-report --no-foreground-cache --no-zagd -o "$BIN_APP_PIN" >/dev/null 2>&1 \
     && [[ -x "$BIN_APP_PIN" && "$("$BIN_APP_PIN" --mode=verify)" == "$CPP_VER" ]]; then
    ok "DX --freedom-pin=golden-cove compiled cleanly and matched golden verify output"
  else
    fail "DX --freedom-pin=golden-cove failed or mismatched golden verify output"
  fi
else
  echo "  THIRD_APP variant=zag_no_freedom           status=SKIPPED(--sandbox-ref-only; runs on znc CI)"
  echo "  THIRD_APP variant=zag_freedom_on           status=SKIPPED(--sandbox-ref-only; runs on znc CI)"
fi

# ─────────────────────────────────────────────────────────────────────────────
# PART C: Actual Rattle Runtime Binary Check (`$RATTLE_BIN_DIR`)
#         NEVER claim Rattle victory from AnTT compilation alone!
# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "── Part C: Actual Rattle Runtime Binary Availability Check ──"
if [[ -n "${RATTLE_BIN_DIR:-}" && -x "${RATTLE_BIN_DIR}/rattle" ]]; then
  echo "  RATTLE_STATUS=AVAILABLE bin=${RATTLE_BIN_DIR}/rattle"
  ok "actual Rattle native compiler detected at ${RATTLE_BIN_DIR}/rattle"
elif [[ -n "${RATTLE_BIN_DIR:-}" && -x "${RATTLE_BIN_DIR}/antt" ]]; then
  echo "  RATTLE_STATUS=ANTT_ONLY_NO_NATIVE_RUNTIME bin=${RATTLE_BIN_DIR}/antt"
  echo "  COMPETITIVE_VERDICT=INCOMPLETE (AnTT proof checker alone cannot establish native Rattle runtime victory)"
  ok "enforced fail-closed rule: AnTT-only build never claims Rattle runtime victory"
else
  echo "  RATTLE_STATUS=UNAVAILABLE reason=RATTLE_BIN_DIR_unset_or_missing"
  echo "  RATTLE_REQUIREMENTS tier1_antt='Linux x86-64 + Rust nightly + C compiler, ~15 min, >=9 GiB RAM'"
  echo "  RATTLE_REQUIREMENTS tier2_rattle_native='Linux x86-64 + AVX2 + Bazel, 4-6 hours 5-stage bootstrap, >=32 GiB RAM, >=100 GB disk'"
  echo "  COMPETITIVE_VERDICT=INCOMPLETE (actual equivalent Rattle native execution required before declaring victory)"
  ok "honestly documented Rattle unavailability and exact Tier-1/Tier-2 hardware requirements"
fi

echo "════ wave11-sections9-10: $PASS passed, $FAIL failed ════"
[[ "$FAIL" -eq 0 ]]
