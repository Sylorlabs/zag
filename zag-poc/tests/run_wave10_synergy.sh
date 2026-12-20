#!/usr/bin/env bash
# Wave 10B: Unified 5-Pillar Synergy Architecture & Integrated End-to-End Runner
#
# Compiles and executes via Zag's native `znc` compiler:
#   1. tests/freedom_unified_synergy_test.zag     (7-mode Individual vs Combined matrix)
#   2. examples/wave10_realtime_adler_stream.zag  (RFC 1950 Adler-32 verify + A/B bench)
#   3. examples/wave10_branchless_ray_packet.zag  (3D Ray-AABB/Sphere verify + A/B bench)
#   4. examples/wave10_lz_hash_pipeline.zag       (LZ77 lossless pipeline verify + A/B bench)
#   5. Negative @noalloc/@realtime effect-checker rejection test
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

tmp="$(mktemp -d "${TMPDIR:-/tmp}/zag-wave10-synergy.XXXXXX")"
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

compile_native() {
    local src="$1" out="$2"
    "$ZNC" "$src" -o "$out" --no-zagd --no-analyze --no-foreground-cache >/dev/null
    test -x "$out"
}

echo "========================================================================"
echo "  Zag Wave 10B: Unified 5-Pillar Synergy & Integrated Programs Gate"
echo "  Compiler: $ZNC"
echo "========================================================================"
echo ""

# ── 1. 7-Mode Individual-vs-Combined Synergy Matrix ──────────────────────────
echo "[1/5] Compiling & running 7-mode synergy matrix (tests/freedom_unified_synergy_test.zag)..."
compile_native tests/freedom_unified_synergy_test.zag "$tmp/synergy_test"
"$tmp/synergy_test"
echo ""

# ── 2. Integrated Program #1: RFC 1950 Adler-32 Real-Time Stream ─────────────
echo "[2/5] Compiling & benchmarking Program #1: RFC 1950 Adler-32 Stream..."
compile_native examples/wave10_realtime_adler_stream.zag "$tmp/adler_stream"

adler_verify="$("$tmp/adler_stream" --mode verify)"
echo "  $adler_verify"
printf '%s\n' "$adler_verify" | grep -Fq "expected=1278969714 fail=0"

t0="$(now_ns)"
adler_naive_out="$("$tmp/adler_stream" --mode naive)"
t1="$(now_ns)"
adler_unified_out="$("$tmp/adler_stream" --mode unified)"
t2="$(now_ns)"

adler_naive_ns=$((t1 - t0))
adler_unified_ns=$((t2 - t1))
[ "$adler_naive_ns" -gt 0 ] || adler_naive_ns=1
[ "$adler_unified_ns" -gt 0 ] || adler_unified_ns=1

echo "  $adler_naive_out"
echo "  $adler_unified_out"

adler_csum_n="$(printf '%s\n' "$adler_naive_out" | sed -n 's/.*last_checksum=\([0-9]*\).*/\1/p')"
adler_csum_u="$(printf '%s\n' "$adler_unified_out" | sed -n 's/.*last_checksum=\([0-9]*\).*/\1/p')"
if [ -z "$adler_csum_n" ] || [ "$adler_csum_n" != "$adler_csum_u" ]; then
    echo "FAIL: Adler-32 A/B checksum mismatch ($adler_csum_n vs $adler_csum_u)" >&2
    exit 1
fi
echo "  BENCH Adler-32 (13.11 MB): naive=$(fmt_ms "$adler_naive_ns") ms ($(fmt_rate 13107200 "$adler_naive_ns") MB/s) | unified=$(fmt_ms "$adler_unified_ns") ms ($(fmt_rate 13107200 "$adler_unified_ns") MB/s) | speedup=$(fmt_ratio "$adler_naive_ns" "$adler_unified_ns")"
echo ""

# ── 3. Integrated Program #2: 3D Branchless Ray-AABB & Sphere Packet ─────────
echo "[3/5] Compiling & benchmarking Program #2: 3D Branchless Ray Packet..."
compile_native examples/wave10_branchless_ray_packet.zag "$tmp/ray_packet"

ray_verify="$("$tmp/ray_packet" --mode verify)"
echo "  $ray_verify"
printf '%s\n' "$ray_verify" | grep -Fq "unified_hits=2098"
printf '%s\n' "$ray_verify" | grep -Fq "fail=0"

t0="$(now_ns)"
ray_naive_out="$("$tmp/ray_packet" --mode naive)"
t1="$(now_ns)"
ray_unified_out="$("$tmp/ray_packet" --mode unified)"
t2="$(now_ns)"

ray_naive_ns=$((t1 - t0))
ray_unified_ns=$((t2 - t1))
[ "$ray_naive_ns" -gt 0 ] || ray_naive_ns=1
[ "$ray_unified_ns" -gt 0 ] || ray_unified_ns=1

echo "  $ray_naive_out"
echo "  $ray_unified_out"

ray_hash_n="$(printf '%s\n' "$ray_naive_out" | sed -n 's/.*dist_hash=\([0-9]*\).*/\1/p')"
ray_hash_u="$(printf '%s\n' "$ray_unified_out" | sed -n 's/.*dist_hash=\([0-9]*\).*/\1/p')"
if [ -z "$ray_hash_n" ] || [ "$ray_hash_n" != "$ray_hash_u" ]; then
    echo "FAIL: Ray packet A/B distance hash mismatch ($ray_hash_n vs $ray_hash_u)" >&2
    exit 1
fi
echo "  BENCH Ray Packet (262,144 rays): naive=$(fmt_ms "$ray_naive_ns") ms ($(fmt_rate 262144 "$ray_naive_ns") Mrays/s) | unified=$(fmt_ms "$ray_unified_ns") ms ($(fmt_rate 262144 "$ray_unified_ns") Mrays/s) | speedup=$(fmt_ratio "$ray_naive_ns" "$ray_unified_ns")"
echo ""

# ── 4. Integrated Program #3: LZ77 Hash-Chain Lossless Pipeline ──────────────
echo "[4/5] Compiling & benchmarking Program #3: LZ77 Hash-Chain Lossless Pipeline..."
compile_native examples/wave10_lz_hash_pipeline.zag "$tmp/lz_pipeline"

lz_verify="$("$tmp/lz_pipeline" --mode verify)"
echo "  $lz_verify"
printf '%s\n' "$lz_verify" | grep -Fq "adler32=868675876 fail=0"

t0="$(now_ns)"
lz_naive_out="$("$tmp/lz_pipeline" --mode naive)"
t1="$(now_ns)"
lz_unified_out="$("$tmp/lz_pipeline" --mode unified)"
t2="$(now_ns)"

lz_naive_ns=$((t1 - t0))
lz_unified_ns=$((t2 - t1))
[ "$lz_naive_ns" -gt 0 ] || lz_naive_ns=1
[ "$lz_unified_ns" -gt 0 ] || lz_unified_ns=1

echo "  $lz_naive_out"
echo "  $lz_unified_out"

lz_adler_n="$(printf '%s\n' "$lz_naive_out" | sed -n 's/.*adler32=\([0-9]*\).*/\1/p')"
lz_adler_u="$(printf '%s\n' "$lz_unified_out" | sed -n 's/.*adler32=\([0-9]*\).*/\1/p')"
if [ -z "$lz_adler_n" ] || [ "$lz_adler_n" != "$lz_adler_u" ]; then
    echo "FAIL: LZ77 pipeline A/B Adler-32 mismatch ($lz_adler_n vs $lz_adler_u)" >&2
    exit 1
fi
lz_raw_u="$(printf '%s\n' "$lz_unified_out" | sed -n 's/.*raw_bytes=\([0-9]*\).*/\1/p')"
lz_comp_u="$(printf '%s\n' "$lz_unified_out" | sed -n 's/.*comp_bytes=\([0-9]*\).*/\1/p')"
echo "  BENCH LZ77 Pipeline (655.36 KB, ratio=$(fmt_ratio "$lz_raw_u" "$lz_comp_u")): naive=$(fmt_ms "$lz_naive_ns") ms ($(fmt_rate 655360 "$lz_naive_ns") MB/s) | unified=$(fmt_ms "$lz_unified_ns") ms ($(fmt_rate 655360 "$lz_unified_ns") MB/s) | speedup=$(fmt_ratio "$lz_naive_ns" "$lz_unified_ns")"
echo ""

# ── 5. Negative @noalloc Effect-Checker Rejection Gate ───────────────────────
echo "[5/5] Verifying Zag compiler rejects allocating candidate inside @noalloc @realtime..."
bad_src="$tmp/wave10_noalloc_reject_bad.zag"
bad_bin="$tmp/wave10_noalloc_reject_bad"
cat >"$bad_src" <<ZAG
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
echo "========================================================================"
echo "  WAVE 10B UNIFIED SYNERGY GATE: ALL 5 CHECKS PASSED"
echo "========================================================================"
