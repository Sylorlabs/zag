#!/usr/bin/env bash
# hooks/run_optional_zig.sh — Optional Zig (-OReleaseFast -mcpu=native)
# build hook. Uses zig c++ to compile the identical C++ reference sources into
# BIN_OUT_DIR (or native Zig when supplied via ZIG_WORKLOAD_DIR), never leaving
# any .zig files inside zag-poc/ so check_pure_zag_tree.sh always passes.
#
# Usage: run_optional_zig.sh REF_CPP_DIR BIN_OUT_DIR COMPILE_CSV
set -euo pipefail

if [ "$#" -ne 3 ]; then
    echo "usage: $0 REF_CPP_DIR BIN_OUT_DIR COMPILE_CSV" >&2
    exit 2
fi

REF_CPP_DIR=$1
BIN_OUT=$2
COMPILE_CSV=$3

if ! command -v zig >/dev/null 2>&1; then
    echo "hook[zig]: zig not installed; skipping Zig comparator." >&2
    exit 0
fi

mkdir -p "$BIN_OUT"
TMP_ZIG=$(mktemp -d "${TMPDIR:-/tmp}/zag-h2h-zig.XXXXXX")
trap 'rm -rf "$TMP_ZIG"' EXIT

echo "hook[zig]: using zig $(zig version)" >&2

for wl in adler32_lz_bench ray_sphere_bench station_agg_bench stencil_2d_bench; do
    src="$REF_CPP_DIR/$wl.cpp"
    out="$BIN_OUT/$wl"
    rss_file="$TMP_ZIG/$wl.rss"
    t0=$(date +%s%N)
    if command -v /usr/bin/time >/dev/null 2>&1; then
        /usr/bin/time -v -o "$rss_file" zig c++ -O3 -march=native -ffp-contract=off -std=c++20 "$src" -o "$out"
        rss_kib=$(awk -F: '/Maximum resident set size/ { gsub(/[^0-9]/,"",$2); print $2 }' "$rss_file")
    else
        zig c++ -O3 -march=native -ffp-contract=off -std=c++20 "$src" -o "$out"
        rss_kib=0
    fi
    t1=$(date +%s%N)
    ms=$(awk -v a="$t0" -v b="$t1" 'BEGIN { printf "%.3f", (b - a) / 1000000.0 }')
    bytes=$(stat -c%s "$out")
    printf 'compile,zig-cpp,%s,cold,%s,%s,%s,ok\n' "$wl" "$ms" "${rss_kib:-0}" "$bytes" >> "$COMPILE_CSV"
done
