#!/usr/bin/env bash
# Wave 11 — Section 3 (updating Wave 10B runner): Mechanism-Independent
# 32-Configuration (2^5) Synergy, Pareto Frontier, Factorial Interaction &
# Real Hardware Wall-Clock Benchmark Runner
#
# Compiles and executes via Zag's native `znc` compiler:
#   1. tests/freedom_unified_synergy_test.zag     (Mechanism-independent 2^5 truth table,
#                                                  5 primary + 4 held-out workloads,
#                                                  4D/5D Pareto frontier, 2^5 interactions)
#   2. examples/wave10_realtime_adler_stream.zag  (--no-freedom vs Freedom ON vs g++ -O3)
#   3. examples/wave10_branchless_ray_packet.zag  (--no-freedom vs Freedom ON vs g++ -O3)
#   4. examples/wave10_lz_hash_pipeline.zag       (--no-freedom vs Freedom ON vs g++ -O3)
#   5. Negative @noalloc/@realtime effect-checker rejection test
#
# All temporary C++ reference sources/binaries are generated strictly inside $tmp
# at runtime (never placed inside zag-poc/).
set -euo pipefail

cd "$(dirname "$0")/.."

if [ -f "./tests/portable.sh" ]; then
    # shellcheck disable=SC1091
    . ./tests/portable.sh
    ZNC="${ZNC:-$(zag_native_compiler "$PWD")}"
else
    ZNC="${ZNC:-./znc}"
fi

case "$ZNC" in
    /*) ;;
    *) ZNC="$PWD/${ZNC#./}" ;;
esac

if [ ! -x "$ZNC" ]; then
    echo "run_wave10_synergy: native compiler not found or not executable: $ZNC" >&2
    exit 1
fi

BENCH_REPS="${WAVE10_BENCH_REPS:-5}"
if [ "$BENCH_REPS" -lt 1 ] 2>/dev/null; then
    BENCH_REPS=5
fi

tmp="$(mktemp -d "${TMPDIR:-/tmp}/zag-wave11-synergy.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

now_ns() {
    local ts
    ts="$(date +%s%N 2>/dev/null || true)"
    case "$ts" in
        ''|*[!0-9]*)
            if command -v perl >/dev/null 2>&1; then
                perl -MTime::HiRes=time -e 'printf "%.0f\n", time() * 1000000000'
            else
                printf '%s000000000\n' "$(date +%s)"
            fi
            ;;
        *)
            printf '%s\n' "$ts"
            ;;
    esac
}

fmt_ms() {
    awk -v ns="$1" 'BEGIN { printf "%.2f", ns / 1000000.0 }'
}

fmt_ratio() {
    awk -v a="$1" -v b="$2" 'BEGIN { if (b <= 0) b = 1; printf "%.2fx", a / b }'
}

fmt_rate() {
    awk -v units="$1" -v ns="$2" 'BEGIN { if (ns <= 0) ns = 1; printf "%.2f", (units * 1000.0) / ns }'
}

# Honest comparative verdict with a 2% noise dead-band (no spin, reports ties & losses plainly)
cmp_verdict() {
    awk -v base="$1" -v cand="$2" -v cand_label="$3" -v base_label="$4" 'BEGIN {
        if (cand <= 0) cand = 1;
        r = base / cand;
        if (r > 1.02) { printf "%s faster (%.2fx)", cand_label, r; }
        else if (r < 0.98) { printf "%s faster (%.2fx)", base_label, cand / base; }
        else { printf "TIE (%.2fx, within 2%%)", r; }
    }'
}

compile_native_freedom_on() {
    local src="$1" out="$2"
    "$ZNC" "$src" -o "$out" --no-zagd --no-analyze --no-foreground-cache >/dev/null
    test -x "$out"
}

compile_native_no_freedom() {
    local src="$1" out="$2"
    "$ZNC" "$src" -o "$out" --no-freedom --no-zagd --no-analyze --no-foreground-cache >/dev/null
    test -x "$out"
}

# Benchmarks a binary over 1 warmup + BENCH_REPS timed runs.
# Prints: "<median_ns>|<last_stdout_line>"
# Fails immediately if any run exits non-zero or produces a different output line.
bench_median() {
    local bin="$1" mode_arg="$2"
    local warm_out first_out cur_out t0 t1 dt
    local times_file="$tmp/times_$$_${RANDOM}.txt"
    : >"$times_file"

    warm_out="$("$bin" --mode "$mode_arg")"
    first_out="$warm_out"

    local r=0
    while [ "$r" -lt "$BENCH_REPS" ]; do
        t0="$(now_ns)"
        cur_out="$("$bin" --mode "$mode_arg")"
        t1="$(now_ns)"
        if [ "$cur_out" != "$first_out" ]; then
            echo "FAIL: non-deterministic output for $bin --mode $mode_arg" >&2
            echo "  run0: $first_out" >&2
            echo "  run$r: $cur_out" >&2
            exit 1
        fi
        dt=$((t1 - t0))
        [ "$dt" -gt 0 ] || dt=1
        printf '%s\n' "$dt" >>"$times_file"
        r=$((r + 1))
    done

    local med_idx=$(( (BENCH_REPS + 1) / 2 ))
    local med_ns
    med_ns="$(sort -n "$times_file" | sed -n "${med_idx}p")"
    rm -f "$times_file"
    printf '%s|%s\n' "$med_ns" "$first_out"
}

HAS_GPP=0
GPP_VER="unavailable"
if command -v g++ >/dev/null 2>&1; then
    HAS_GPP=1
    GPP_VER="$(g++ --version | head -n 1)"
fi

echo "================================================================================"
echo "  Zag Wave 11 (Section 3): Mechanism-Independent 2^5 Synergy & Wall-Clock Gate"
echo "  Compiler   : $ZNC"
echo "  Host       : $(uname -srm)"
echo "  Bench reps : $BENCH_REPS timed runs (+1 warmup), median reported"
echo "  C++ ref    : $GPP_VER"
echo "================================================================================"
echo ""

# ── 1. Mechanism-Independent 32-Configuration (2^5) Synergy & Interaction Suite ─
echo "[1/5] Compiling & running mechanism-independent 32-config (2^5) suite (tests/freedom_unified_synergy_test.zag)..."
compile_native_freedom_on tests/freedom_unified_synergy_test.zag "$tmp/synergy_test"
synergy_out="$("$tmp/synergy_test")"
printf '%s\n' "$synergy_out"
printf '%s\n' "$synergy_out" | grep -Fq "wave11-mechanism-independent-synergy: PASS"
echo ""

# ── Optional C++ Reference Generator (strictly inside $tmp) ──────────────────
build_cpp_references() {
    cat >"$tmp/ref_adler_stream.cpp" <<'CPP'
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

static inline int64_t barrett_mod_65521(int64_t x) {
    int64_t q = (x * INT64_C(1073987640)) >> 46;
    int64_t r = x - (q * 65521);
    if (r >= 65521) r -= 65521;
    return r;
}

__attribute__((noinline))
static int64_t adler32_naive(const uint8_t* buf, int32_t n) {
    int64_t s1 = 1, s2 = 0;
    for (int32_t i = 0; i < n; ++i) {
        s1 = (s1 + static_cast<int64_t>(buf[i])) % 65521;
        s2 = (s2 + s1) % 65521;
    }
    return ((s2 << 16) | s1) & INT64_C(4294967295);
}

__attribute__((noinline))
static int64_t adler32_unified(const uint8_t* buf, int32_t n) {
    int64_t s1 = 1, s2 = 0;
    int32_t idx = 0;
    while (idx < n) {
        int32_t rem = n - idx;
        int32_t chunk = (rem > 5552) ? 5552 : rem;
        int32_t end = idx + chunk;
        int32_t end4 = idx + ((chunk / 4) * 4);
        while (idx < end4) {
            int64_t b0 = buf[idx], b1 = buf[idx + 1], b2 = buf[idx + 2], b3 = buf[idx + 3];
            s1 += b0; s2 += s1;
            s1 += b1; s2 += s1;
            s1 += b2; s2 += s1;
            s1 += b3; s2 += s1;
            idx += 4;
        }
        while (idx < end) {
            s1 += buf[idx];
            s2 += s1;
            ++idx;
        }
        s1 = barrett_mod_65521(s1);
        s2 = barrett_mod_65521(s2);
    }
    return ((s2 << 16) | s1) & INT64_C(4294967295);
}

static int64_t adler_frame_packet(int64_t* hdr, const uint8_t* payload, int32_t n, int64_t seq, int use_unified) {
    int64_t csum = use_unified ? adler32_unified(payload, n) : adler32_naive(payload, n);
    hdr[0] = 1514227505;
    hdr[1] = seq;
    hdr[2] = n;
    hdr[3] = csum;
    return csum;
}

int main(int argc, char** argv) {
    int mode = 0;
    for (int i = 1; i < argc; ++i) {
        if (std::strcmp(argv[i], "--mode") == 0 && i + 1 < argc) {
            ++i;
            if (std::strcmp(argv[i], "naive") == 0) mode = 1;
            else if (std::strcmp(argv[i], "unified") == 0) mode = 2;
            else mode = 0;
        }
    }
    const int32_t payload_len = 65536;
    const int32_t bench_iters = 200;
    std::vector<uint8_t> payload(payload_len);
    for (int32_t i = 0; i < payload_len; ++i) {
        payload[i] = static_cast<uint8_t>(((i * 131) + ((i >> 3) * 17) + 29) & 255);
    }
    int64_t hdr[4] = {0, 0, 0, 0};

    if (mode == 0) {
        int fail = 0;
        const int32_t lens[7] = {0, 1, 5551, 5552, 5553, 16384, 65536};
        for (int ci = 0; ci < 7; ++ci) {
            int64_t cn = adler_frame_packet(hdr, payload.data(), lens[ci], ci, 0);
            int64_t cu = adler_frame_packet(hdr, payload.data(), lens[ci], ci, 1);
            if (cn != cu) ++fail;
        }
        int64_t fn = adler32_naive(payload.data(), payload_len);
        int64_t fu = adler32_unified(payload.data(), payload_len);
        if (fn != fu || fu != INT64_C(1278969714)) ++fail;
        std::printf("adler32-verify: bytes=65536 naive=%lld unified=%lld expected=1278969714 fail=%d\n",
                    static_cast<long long>(fn), static_cast<long long>(fu), fail);
        return fail == 0 ? 0 : 1;
    }

    int use_unified = (mode == 2) ? 1 : 0;
    int64_t acc = 0, total_bytes = 0;
    for (int32_t it = 0; it < bench_iters; ++it) {
        asm volatile("" : : "r"(payload.data()) : "memory");
        int64_t csum = adler_frame_packet(hdr, payload.data(), payload_len, it, use_unified);
        acc = (acc ^ csum) + (hdr[3] & 65535);
        total_bytes += payload_len;
    }
    std::printf("%s: bytes=%lld last_checksum=%lld acc=%lld\n",
                use_unified ? "adler32-unified" : "adler32-naive",
                static_cast<long long>(total_bytes),
                static_cast<long long>(hdr[3]),
                static_cast<long long>(acc));
    return 0;
}
CPP

    cat >"$tmp/ref_ray_packet.cpp" <<'CPP'
#include <cstdint>
#include <cstdio>
#include <cstring>

struct RaySphere {
    int64_t cx, cy, cz, r_sq;
    int64_t min_x, max_x, min_y, max_y, min_z, max_z;
};

static inline int64_t ray_bmin_i64(int64_t a, int64_t b) {
    int64_t d = a - b;
    int64_t mask = d >> 63;
    return b + (d & mask);
}

static inline int64_t ray_bmax_i64(int64_t a, int64_t b) {
    int64_t d = a - b;
    int64_t mask = d >> 63;
    return a - (d & mask);
}

static inline int64_t ray_hash_step(int64_t h, int64_t v) {
    int64_t masked = v & INT64_C(2147483647);
    return (((h ^ masked) * 131) + 17) & INT64_C(2147483647);
}

__attribute__((noinline))
static void ray_trace_packet_naive(const RaySphere* spheres, int32_t n_spheres, const int64_t* dirs,
                                   int64_t* out_hits, int64_t* out_hash) {
    const int64_t scale = 720720;
    int64_t hits = 0, dist_hash = 1234567;
    for (int32_t pz = 0; pz < 8; ++pz) {
        for (int32_t py = 0; py < 64; ++py) {
            for (int32_t px = 0; px < 64; ++px) {
                int64_t ox = ((px - 32) * 8) + (pz * 3);
                int64_t oy = ((py - 32) * 8) - (pz * 2);
                int64_t oz = 0;
                int64_t dx = dirs[(px + (pz * 3)) & 31];
                int64_t dy = dirs[(py + (pz * 5)) & 31];
                int64_t dz = 1 + ((px + py + pz) & 15);
                int64_t best_t = INT64_C(2000000000000);
                int hit_any = 0;
                for (int32_t si = 0; si < n_spheres; ++si) {
                    const RaySphere& s = spheres[si];
                    int64_t t0x = ((s.min_x - ox) * scale) / dx;
                    int64_t t1x = ((s.max_x - ox) * scale) / dx;
                    if (t0x > t1x) { int64_t tmp = t0x; t0x = t1x; t1x = tmp; }
                    int64_t t0y = ((s.min_y - oy) * scale) / dy;
                    int64_t t1y = ((s.max_y - oy) * scale) / dy;
                    if (t0y > t1y) { int64_t tmp = t0y; t0y = t1y; t1y = tmp; }
                    int64_t t0z = ((s.min_z - oz) * scale) / dz;
                    int64_t t1z = ((s.max_z - oz) * scale) / dz;
                    if (t0z > t1z) { int64_t tmp = t0z; t0z = t1z; t1z = tmp; }
                    int64_t tmin = t0x;
                    if (t0y > tmin) tmin = t0y;
                    if (t0z > tmin) tmin = t0z;
                    int64_t tmax = t1x;
                    if (t1y < tmax) tmax = t1y;
                    if (t1z < tmax) tmax = t1z;
                    if (tmax >= tmin && tmax >= 0) {
                        int64_t ocx = ox - s.cx, ocy = oy - s.cy, ocz = oz - s.cz;
                        int64_t a = (dx * dx) + (dy * dy) + (dz * dz);
                        int64_t b = (ocx * dx) + (ocy * dy) + (ocz * dz);
                        int64_t c = (ocx * ocx) + (ocy * ocy) + (ocz * ocz) - s.r_sq;
                        int64_t disc = (b * b) - (a * c);
                        if (disc >= 0 && b < 0) {
                            int64_t t_approx = ((0 - b) * scale) / a;
                            if (t_approx < best_t) {
                                best_t = t_approx;
                                hit_any = 1;
                            }
                        }
                    }
                }
                if (hit_any) {
                    ++hits;
                    dist_hash = ray_hash_step(dist_hash, best_t);
                }
            }
        }
    }
    *out_hits = hits;
    *out_hash = dist_hash;
}

__attribute__((noinline))
static void ray_trace_packet_unified(const RaySphere* spheres, int32_t n_spheres, const int64_t* dirs,
                                     int64_t* out_hits, int64_t* out_hash) {
    const int64_t scale = 720720;
    int64_t hits = 0, dist_hash = 1234567;
    for (int32_t pz = 0; pz < 8; ++pz) {
        for (int32_t py = 0; py < 64; ++py) {
            for (int32_t px = 0; px < 64; ++px) {
                int64_t ox = ((px - 32) * 8) + (pz * 3);
                int64_t oy = ((py - 32) * 8) - (pz * 2);
                int64_t oz = 0;
                int64_t dx = dirs[(px + (pz * 3)) & 31];
                int64_t dy = dirs[(py + (pz * 5)) & 31];
                int64_t dz = 1 + ((px + py + pz) & 15);
                int64_t inv_dx = scale / dx;
                int64_t inv_dy = scale / dy;
                int64_t inv_dz = scale / dz;
                int64_t a = (dx * dx) + (dy * dy) + (dz * dz);
                int64_t best_t = INT64_C(2000000000000);
                int hit_any = 0;
                for (int32_t si = 0; si < n_spheres; ++si) {
                    const RaySphere& s = spheres[si];
                    int64_t tx0 = (s.min_x - ox) * inv_dx;
                    int64_t tx1 = (s.max_x - ox) * inv_dx;
                    int64_t ty0 = (s.min_y - oy) * inv_dy;
                    int64_t ty1 = (s.max_y - oy) * inv_dy;
                    int64_t tz0 = (s.min_z - oz) * inv_dz;
                    int64_t tz1 = (s.max_z - oz) * inv_dz;
                    int64_t tmin = ray_bmax_i64(ray_bmax_i64(ray_bmin_i64(tx0, tx1), ray_bmin_i64(ty0, ty1)), ray_bmin_i64(tz0, tz1));
                    int64_t tmax = ray_bmin_i64(ray_bmin_i64(ray_bmax_i64(tx0, tx1), ray_bmax_i64(ty0, ty1)), ray_bmax_i64(tz0, tz1));
                    if (tmax >= tmin && tmax >= 0) {
                        int64_t ocx = ox - s.cx, ocy = oy - s.cy, ocz = oz - s.cz;
                        int64_t b = (ocx * dx) + (ocy * dy) + (ocz * dz);
                        int64_t c = (ocx * ocx) + (ocy * ocy) + (ocz * ocz) - s.r_sq;
                        int64_t disc = (b * b) - (a * c);
                        if (disc >= 0 && b < 0) {
                            int64_t t_approx = ((0 - b) * scale) / a;
                            best_t = ray_bmin_i64(best_t, t_approx);
                            hit_any = 1;
                        }
                    }
                }
                if (hit_any) {
                    ++hits;
                    dist_hash = ray_hash_step(dist_hash, best_t);
                }
            }
        }
    }
    *out_hits = hits;
    *out_hash = dist_hash;
}

int main(int argc, char** argv) {
    int mode = 0;
    for (int i = 1; i < argc; ++i) {
        if (std::strcmp(argv[i], "--mode") == 0 && i + 1 < argc) {
            ++i;
            if (std::strcmp(argv[i], "naive") == 0) mode = 1;
            else if (std::strcmp(argv[i], "unified") == 0) mode = 2;
            else mode = 0;
        }
    }
    int64_t dirs[32];
    for (int i = 0; i < 16; ++i) { dirs[i] = i - 16; dirs[i + 16] = i + 1; }
    RaySphere spheres[16];
    for (int i = 0; i < 16; ++i) {
        int64_t ii = i;
        int64_t cx = ((ii % 4) * 240) - 360;
        int64_t cy = (((ii / 4) % 4) * 240) - 360;
        int64_t cz = 600 + (ii * 45);
        int64_t r = 70 + ((ii % 5) * 18);
        spheres[i] = {cx, cy, cz, r * r, cx - r, cx + r, cy - r, cy + r, cz - r, cz + r};
    }

    if (mode == 0) {
        int64_t nh = 0, nd = 0, uh = 0, ud = 0;
        ray_trace_packet_naive(spheres, 16, dirs, &nh, &nd);
        ray_trace_packet_unified(spheres, 16, dirs, &uh, &ud);
        int fail = (nh != uh || nd != ud || uh != 2098) ? 1 : 0;
        std::printf("ray-packet-verify: rays=32768 objects=16 naive_hits=%lld unified_hits=%lld naive_hash=%lld unified_hash=%lld fail=%d\n",
                    static_cast<long long>(nh), static_cast<long long>(uh),
                    static_cast<long long>(nd), static_cast<long long>(ud), fail);
        return fail;
    }

    int64_t total_rays = 0, total_hits = 0, last_hash = 0;
    for (int it = 0; it < 8; ++it) {
        asm volatile("" : : "r"(spheres), "r"(dirs) : "memory");
        int64_t ph = 0, pd = 0;
        if (mode == 2) ray_trace_packet_unified(spheres, 16, dirs, &ph, &pd);
        else ray_trace_packet_naive(spheres, 16, dirs, &ph, &pd);
        total_rays += 32768;
        total_hits += ph;
        last_hash = pd;
    }
    std::printf("%s: rays=%lld hits=%lld dist_hash=%lld\n",
                (mode == 2) ? "ray-packet-unified" : "ray-packet-naive",
                static_cast<long long>(total_rays),
                static_cast<long long>(total_hits),
                static_cast<long long>(last_hash));
    return 0;
}
CPP

    cat >"$tmp/ref_lz_pipeline.cpp" <<'CPP'
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <vector>

static inline int64_t lz_barrett_mod_65521(int64_t x) {
    int64_t q = (x * INT64_C(1073987640)) >> 46;
    int64_t r = x - (q * 65521);
    if (r >= 65521) r -= 65521;
    return r;
}

static inline int32_t lz_bmin_i32(int32_t a, int32_t b) {
    int64_t aa = a, bb = b, d = aa - bb;
    int64_t mask = d >> 63;
    return static_cast<int32_t>(bb + (d & mask));
}

static inline int32_t lz_shiftadd_hash3(uint8_t b0, uint8_t b1, uint8_t b2) {
    int64_t k = (static_cast<int64_t>(b0) << 16) | (static_cast<int64_t>(b1) << 8) | static_cast<int64_t>(b2);
    int64_t t = (k << 16) + (k << 6) - k;
    return static_cast<int32_t>(((t ^ (t >> 12)) + (t << 3)) & 4095);
}

static int64_t lz_adler32_unified(const uint8_t* buf, int32_t n) {
    int64_t s1 = 1, s2 = 0;
    int32_t idx = 0;
    while (idx < n) {
        int32_t chunk = n - idx;
        if (chunk > 5552) chunk = 5552;
        int32_t end = idx + chunk;
        while (idx < end) { s1 += buf[idx]; s2 += s1; ++idx; }
        s1 = lz_barrett_mod_65521(s1);
        s2 = lz_barrett_mod_65521(s2);
    }
    return ((s2 << 16) | s1) & INT64_C(4294967295);
}

static int64_t lz_adler32_naive(const uint8_t* buf, int32_t n) {
    int64_t s1 = 1, s2 = 0;
    for (int32_t i = 0; i < n; ++i) {
        s1 = (s1 + buf[i]) % 65521;
        s2 = (s2 + s1) % 65521;
    }
    return ((s2 << 16) | s1) & INT64_C(4294967295);
}

__attribute__((noinline))
static int32_t lz_compress_naive(const uint8_t* src, int32_t n, uint8_t* out, int64_t* prime_tbl) {
    const int32_t window = 2048, max_match = 130;
    int32_t out_pos = 0, lit_start = 0, lit_len = 0;
    for (int32_t ti = 0; ti < 4093; ++ti) prime_tbl[ti] = -1;
    int32_t i = 0;
    while (i < n) {
        int32_t best_len = 0, best_dist = 0;
        if (i + 3 <= n) {
            int64_t h_naive = ((static_cast<int64_t>(src[i]) * 65599) + (static_cast<int64_t>(src[i + 1]) * 257) + src[i + 2]) % 4093;
            prime_tbl[h_naive] = i;
            int32_t start = (i - window < 0) ? 0 : (i - window);
            for (int32_t cand = i - 1; cand >= start; --cand) {
                if (src[cand] == src[i] && src[cand + 1] == src[i + 1] && src[cand + 2] == src[i + 2]) {
                    int32_t ml = 3;
                    int32_t limit = (n - i > max_match) ? max_match : (n - i);
                    while (ml < limit && src[cand + ml] == src[i + ml]) ++ml;
                    if (ml > best_len) {
                        best_len = ml;
                        best_dist = i - cand;
                        if (best_len == max_match) cand = start;
                    }
                }
            }
        }
        if (best_len >= 3) {
            if (lit_len > 0) {
                out[out_pos++] = static_cast<uint8_t>(lit_len - 1);
                for (int32_t li = 0; li < lit_len; ++li) out[out_pos++] = src[lit_start + li];
                lit_len = 0;
            }
            out[out_pos++] = static_cast<uint8_t>(128 + (best_len - 3));
            out[out_pos++] = static_cast<uint8_t>((best_dist >> 8) & 255);
            out[out_pos++] = static_cast<uint8_t>(best_dist & 255);
            i += best_len;
        } else {
            if (lit_len == 0) lit_start = i;
            ++lit_len;
            if (lit_len == 128) {
                out[out_pos++] = 127;
                for (int32_t li = 0; li < 128; ++li) out[out_pos++] = src[lit_start + li];
                lit_len = 0;
            }
            ++i;
        }
    }
    if (lit_len > 0) {
        out[out_pos++] = static_cast<uint8_t>(lit_len - 1);
        for (int32_t li = 0; li < lit_len; ++li) out[out_pos++] = src[lit_start + li];
    }
    return out_pos;
}

__attribute__((noinline))
static int32_t lz_compress_unified(const uint8_t* src, int32_t n, uint8_t* out, int64_t* head, int64_t* prev) {
    const int32_t window = 2048, max_match = 130;
    int32_t out_pos = 0, lit_start = 0, lit_len = 0;
    for (int32_t hi = 0; hi < 4096; ++hi) head[hi] = -1;
    for (int32_t pi = 0; pi < 2048; ++pi) prev[pi] = -1;
    int32_t i = 0;
    while (i < n) {
        int32_t best_len = 0, best_dist = 0;
        if (i + 3 <= n) {
            int32_t h = lz_shiftadd_hash3(src[i], src[i + 1], src[i + 2]);
            int32_t cand = static_cast<int32_t>(head[h]);
            prev[i & 2047] = cand;
            head[h] = i;
            int32_t limit = lz_bmin_i32(n - i, max_match);
            int32_t steps = 0;
            while (cand >= 0 && (i - cand) <= window && steps < 16) {
                if (src[cand] == src[i] && src[cand + 1] == src[i + 1] && src[cand + 2] == src[i + 2]) {
                    int32_t ml = 3;
                    while (ml < limit && src[cand + ml] == src[i + ml]) ++ml;
                    if (ml > best_len) {
                        best_len = ml;
                        best_dist = i - cand;
                        if (best_len == limit) steps = 16;
                    }
                }
                int32_t nxt = static_cast<int32_t>(prev[cand & 2047]);
                cand = (nxt >= cand) ? -1 : nxt;
                ++steps;
            }
        }
        if (best_len >= 3) {
            if (lit_len > 0) {
                out[out_pos++] = static_cast<uint8_t>(lit_len - 1);
                for (int32_t li = 0; li < lit_len; ++li) out[out_pos++] = src[lit_start + li];
                lit_len = 0;
            }
            out[out_pos++] = static_cast<uint8_t>(128 + (best_len - 3));
            out[out_pos++] = static_cast<uint8_t>((best_dist >> 8) & 255);
            out[out_pos++] = static_cast<uint8_t>(best_dist & 255);
            for (int32_t k = 1; k < best_len && (i + k + 3) <= n; ++k) {
                int32_t hk = lz_shiftadd_hash3(src[i + k], src[i + k + 1], src[i + k + 2]);
                prev[(i + k) & 2047] = head[hk];
                head[hk] = i + k;
            }
            i += best_len;
        } else {
            if (lit_len == 0) lit_start = i;
            ++lit_len;
            if (lit_len == 128) {
                out[out_pos++] = 127;
                for (int32_t li = 0; li < 128; ++li) out[out_pos++] = src[lit_start + li];
                lit_len = 0;
            }
            ++i;
        }
    }
    if (lit_len > 0) {
        out[out_pos++] = static_cast<uint8_t>(lit_len - 1);
        for (int32_t li = 0; li < lit_len; ++li) out[out_pos++] = src[lit_start + li];
    }
    return out_pos;
}

__attribute__((noinline))
static int32_t lz_decompress(const uint8_t* comp, int32_t comp_len, uint8_t* dst, int32_t max_dst) {
    int32_t p = 0, dp = 0;
    while (p < comp_len) {
        int32_t hdr = comp[p++];
        if (hdr < 128) {
            int32_t cnt = hdr + 1;
            for (int32_t k = 0; k < cnt && dp < max_dst && p < comp_len; ++k) dst[dp++] = comp[p++];
        } else {
            int32_t ml = (hdr - 128) + 3;
            if (p + 1 >= comp_len) return -1;
            int32_t dist = (static_cast<int32_t>(comp[p]) << 8) | comp[p + 1];
            p += 2;
            if (dist <= 0 || dist > dp) return -1;
            for (int32_t k = 0; k < ml && dp < max_dst; ++k) { dst[dp] = dst[dp - dist]; ++dp; }
        }
    }
    return dp;
}

static void lz_write_slice(uint8_t* dst, int32_t* pos, int32_t limit, const char* s) {
    size_t slen = std::strlen(s);
    for (size_t i = 0; i < slen && *pos < limit; ++i) dst[(*pos)++] = static_cast<uint8_t>(s[i]);
}

static void lz_write_digits(uint8_t* dst, int32_t* pos, int32_t limit, int32_t val, int32_t width) {
    int32_t div = 1;
    for (int32_t w = 1; w < width; ++w) div *= 10;
    while (div >= 1 && *pos < limit) {
        dst[(*pos)++] = static_cast<uint8_t>(48 + ((val / div) % 10));
        div /= 10;
    }
}

int main(int argc, char** argv) {
    int mode = 0;
    for (int i = 1; i < argc; ++i) {
        if (std::strcmp(argv[i], "--mode") == 0 && i + 1 < argc) {
            ++i;
            if (std::strcmp(argv[i], "naive") == 0) mode = 1;
            else if (std::strcmp(argv[i], "unified") == 0) mode = 2;
            else mode = 0;
        }
    }
    const int32_t src_len = 32768, max_comp = 40960, bench_iters = 20;
    std::vector<uint8_t> src(src_len), comp_n(max_comp), comp_u(max_comp), dec(src_len);
    std::vector<int64_t> head(4096), prev(2048), prime_tbl(4093);

    int32_t pos = 0, frame = 0;
    while (pos < src_len) {
        lz_write_slice(src.data(), &pos, src_len, "{\"node\":\"zag-rt-04\",\"sensor\":\"imu_accel\",\"status\":\"OK\",\"crc\":\"barrett65521\",\"seq\":");
        lz_write_digits(src.data(), &pos, src_len, frame, 4);
        lz_write_slice(src.data(), &pos, src_len, ",\"val\":");
        lz_write_digits(src.data(), &pos, src_len, ((frame * 37) + 13) % 997, 3);
        lz_write_slice(src.data(), &pos, src_len, "}\n");
        ++frame;
    }

    if (mode == 0) {
        int fail = 0;
        int64_t sa = lz_adler32_unified(src.data(), src_len);
        int64_t san = lz_adler32_naive(src.data(), src_len);
        if (sa != san || sa != INT64_C(868675876)) ++fail;
        int32_t cn = lz_compress_naive(src.data(), src_len, comp_n.data(), prime_tbl.data());
        int32_t dn = lz_decompress(comp_n.data(), cn, dec.data(), src_len);
        if (dn != src_len || std::memcmp(src.data(), dec.data(), src_len) != 0) ++fail;
        if (lz_adler32_naive(dec.data(), dn) != sa) ++fail;
        int32_t cu = lz_compress_unified(src.data(), src_len, comp_u.data(), head.data(), prev.data());
        int32_t du = lz_decompress(comp_u.data(), cu, dec.data(), src_len);
        if (du != src_len || std::memcmp(src.data(), dec.data(), src_len) != 0) ++fail;
        int64_t dua = lz_adler32_unified(dec.data(), du);
        if (dua != sa) ++fail;
        std::printf("lz77-verify: raw_bytes=%d naive_comp=%d unified_comp=%d adler32=%lld fail=%d\n",
                    src_len, cn, cu, static_cast<long long>(dua), fail);
        return fail == 0 ? 0 : 1;
    }

    int64_t total_raw = 0, total_comp = 0, last_adler = 0;
    for (int32_t it = 0; it < bench_iters; ++it) {
        asm volatile("" : : "r"(src.data()) : "memory");
        int32_t clen = 0, dlen = 0;
        int64_t csum = 0;
        if (mode == 2) {
            clen = lz_compress_unified(src.data(), src_len, comp_u.data(), head.data(), prev.data());
            dlen = lz_decompress(comp_u.data(), clen, dec.data(), src_len);
            csum = lz_adler32_unified(dec.data(), dlen);
        } else {
            clen = lz_compress_naive(src.data(), src_len, comp_n.data(), prime_tbl.data());
            dlen = lz_decompress(comp_n.data(), clen, dec.data(), src_len);
            csum = lz_adler32_naive(dec.data(), dlen);
        }
        total_raw += src_len;
        total_comp += clen;
        last_adler = csum;
    }
    std::printf("%s: raw_bytes=%lld comp_bytes=%lld adler32=%lld\n",
                (mode == 2) ? "lz77-unified" : "lz77-naive",
                static_cast<long long>(total_raw),
                static_cast<long long>(total_comp),
                static_cast<long long>(last_adler));
    return 0;
}
CPP

    g++ -O3 -std=c++17 "$tmp/ref_adler_stream.cpp" -o "$tmp/ref_adler_stream"
    g++ -O3 -std=c++17 "$tmp/ref_ray_packet.cpp"   -o "$tmp/ref_ray_packet"
    g++ -O3 -std=c++17 "$tmp/ref_lz_pipeline.cpp"  -o "$tmp/ref_lz_pipeline"
}

if [ "$HAS_GPP" -eq 1 ]; then
    build_cpp_references
fi

# Accumulate markdown-friendly summary rows for final table
SUMMARY_FILE="$tmp/wallclock_summary.txt"
: >"$SUMMARY_FILE"

run_program_ab_bench() {
    local step="$1" label="$2" src="$3" bin_stem="$4" verify_grep="$5" csum_regex="$6" units="$7" unit_label="$8" cpp_bin="$9"

    echo "[$step/5] Compiling & benchmarking $label ($src)..."
    local bin_nf="$tmp/${bin_stem}_nofreedom"
    local bin_on="$tmp/${bin_stem}_freedom"

    compile_native_no_freedom "$src" "$bin_nf"
    compile_native_freedom_on "$src" "$bin_on"

    local sz_nf sz_on bin_diff="identical"
    sz_nf="$(wc -c <"$bin_nf" | tr -d ' ')"
    sz_on="$(wc -c <"$bin_on" | tr -d ' ')"
    if ! cmp -s "$bin_nf" "$bin_on"; then
        bin_diff="differs"
    fi
    echo "  ELF size: --no-freedom=${sz_nf}B | Freedom ON=${sz_on}B (bytes: $bin_diff)"

    local v_nf v_on
    v_nf="$("$bin_nf" --mode verify)"
    v_on="$("$bin_on" --mode verify)"
    echo "  verify (--no-freedom): $v_nf"
    echo "  verify (Freedom ON)  : $v_on"
    printf '%s\n' "$v_nf" | grep -Fq "$verify_grep"
    printf '%s\n' "$v_on" | grep -Fq "$verify_grep"
    if [ "$v_nf" != "$v_on" ]; then
        echo "FAIL: $label verify output mismatch between --no-freedom and Freedom ON" >&2
        exit 1
    fi

    if [ "$HAS_GPP" -eq 1 ]; then
        local v_cpp
        v_cpp="$("$cpp_bin" --mode verify)"
        echo "  verify (g++ -O3)     : $v_cpp"
        printf '%s\n' "$v_cpp" | grep -Fq "$verify_grep"
        if [ "$v_cpp" != "$v_on" ]; then
            echo "FAIL: $label verify output mismatch between Zag and g++ -O3" >&2
            exit 1
        fi
    fi

    local m
    for m in naive unified; do
        local res_nf res_on ns_nf out_nf ns_on out_on c_nf c_on
        res_nf="$(bench_median "$bin_nf" "$m")"
        ns_nf="${res_nf%%|*}"
        out_nf="${res_nf#*|}"

        res_on="$(bench_median "$bin_on" "$m")"
        ns_on="${res_on%%|*}"
        out_on="${res_on#*|}"

        c_nf="$(printf '%s\n' "$out_nf" | sed -n "$csum_regex")"
        c_on="$(printf '%s\n' "$out_on" | sed -n "$csum_regex")"
        if [ -z "$c_nf" ] || [ "$c_nf" != "$c_on" ] || [ "$out_nf" != "$out_on" ]; then
            echo "FAIL: $label ($m) checksum/output mismatch between --no-freedom and Freedom ON" >&2
            echo "  --no-freedom: $out_nf" >&2
            echo "  Freedom ON  : $out_on" >&2
            exit 1
        fi

        local cpp_ms="SKIPPED" cpp_verdict="N/A (no g++)"
        if [ "$HAS_GPP" -eq 1 ]; then
            local res_cpp ns_cpp out_cpp c_cpp
            res_cpp="$(bench_median "$cpp_bin" "$m")"
            ns_cpp="${res_cpp%%|*}"
            out_cpp="${res_cpp#*|}"
            c_cpp="$(printf '%s\n' "$out_cpp" | sed -n "$csum_regex")"
            if [ -z "$c_cpp" ] || [ "$c_cpp" != "$c_on" ]; then
                echo "FAIL: $label ($m) checksum mismatch between Zag ($c_on) and g++ -O3 ($c_cpp)" >&2
                exit 1
            fi
            cpp_ms="$(fmt_ms "$ns_cpp") ms"
            cpp_verdict="$(cmp_verdict "$ns_cpp" "$ns_on" "Zag" "g++ -O3")"
        fi

        local free_verdict
        free_verdict="$(cmp_verdict "$ns_nf" "$ns_on" "Freedom ON" "--no-freedom")"
        echo "  WALL-CLOCK [$m]: Zag(--no-freedom)=$(fmt_ms "$ns_nf") ms ($(fmt_rate "$units" "$ns_nf") $unit_label) | Zag(Freedom ON)=$(fmt_ms "$ns_on") ms ($(fmt_rate "$units" "$ns_on") $unit_label) [$free_verdict] | C++(g++ -O3)=$cpp_ms [$cpp_verdict] | csum=$c_on"
        printf '| %-14s | %-7s | %8s ms | %8s ms | %-28s | %10s | %-24s | `%s` |\n' \
            "$label" "$m" "$(fmt_ms "$ns_nf")" "$(fmt_ms "$ns_on")" "$free_verdict" "$cpp_ms" "$cpp_verdict" "$c_on" >>"$SUMMARY_FILE"
    done
    echo ""
}

# ── 2. Program #1: RFC 1950 Adler-32 Real-Time Stream ────────────────────────
run_program_ab_bench 2 "Adler-32" \
    "examples/wave10_realtime_adler_stream.zag" "adler_stream" \
    "expected=1278969714 fail=0" \
    's/.*last_checksum=\([0-9]*\).*/\1/p' \
    13107200 "MB/s" "$tmp/ref_adler_stream"

# ── 3. Program #2: 3D Branchless Ray-AABB & Sphere Packet ────────────────────
run_program_ab_bench 3 "Ray-Packet-3D" \
    "examples/wave10_branchless_ray_packet.zag" "ray_packet" \
    "unified_hits=2098" \
    's/.*dist_hash=\([0-9]*\).*/\1/p' \
    262144 "Mrays/s" "$tmp/ref_ray_packet"

# ── 4. Program #3: LZ77 Hash-Chain Lossless Pipeline ─────────────────────────
run_program_ab_bench 4 "LZ77-Pipeline" \
    "examples/wave10_lz_hash_pipeline.zag" "lz_pipeline" \
    "adler32=868675876 fail=0" \
    's/.*adler32=\([0-9]*\).*/\1/p' \
    655360 "MB/s" "$tmp/ref_lz_pipeline"

# ── 5. Negative @noalloc Effect-Checker Rejection Gate ───────────────────────
echo "[5/5] Verifying Zag compiler rejects allocating candidate inside @noalloc @realtime..."
bad_src="$tmp/wave10_noalloc_reject_bad.zag"
bad_bin="$tmp/wave10_noalloc_reject_bad"
cat >"$bad_src" <<'ZAG'
@import("std:rt")

fn adler32_illegal_heap_lut(n: i32) i64 @noalloc @realtime {
    let lut: *i8 = _zag_malloc(524288);
    _zag_free(lut);
    return n as i64;
}

fn main() i32 {
    let r: i64 = adler32_illegal_heap_lut(64);
    if (r == 64) { return 0; }
    return 1;
}
ZAG

set +e
bad_out="$("$ZNC" "$bad_src" -o "$bad_bin" --no-zagd --no-analyze --no-foreground-cache 2>&1)"
bad_rc=$?
set -e

if [ "$bad_rc" -eq 0 ] || [ -e "$bad_bin" ]; then
    echo "FAIL: znc accepted an allocating @noalloc @realtime function (exit=$bad_rc)!" >&2
    printf '%s\n' "$bad_out" >&2
    exit 1
fi
if ! printf '%s\n' "$bad_out" | grep -Eq 'Alloc|noalloc|realtime|E0002'; then
    echo "FAIL: znc rejected negative test, but without an effect diagnostic:" >&2
    printf '%s\n' "$bad_out" >&2
    exit 1
fi
echo "  PASS  znc rejected allocating @noalloc @realtime candidate (exit=$bad_rc, no binary emitted)"
echo ""

echo "================================================================================"
echo "  REAL HARDWARE WALL-CLOCK SUMMARY (median of $BENCH_REPS runs, bit-exact parity)"
echo "================================================================================"
echo "| Workload       | Kernel  | Zag --no-free | Zag Freedom | Freedom ON vs --no-freedom   | C++ g++ -O3 | Zag Freedom vs C++       | Checksum     |"
echo "|----------------|---------|--------------:|------------:|------------------------------|------------:|--------------------------|--------------|"
cat "$SUMMARY_FILE"
echo ""
echo "================================================================================"
echo "  WAVE 11 (SECTION 3) MECHANISM-INDEPENDENT SYNERGY GATE: ALL 5 CHECKS PASSED"
echo "================================================================================"
