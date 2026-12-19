#!/usr/bin/env bash
# hooks/run_optional_rattle.sh — Optional Rattle comparator registration hook.
#
# Because bootstrapping anthropics/rattle from source requires 4-6 hours on 12
# cores and 32 GiB RAM (upstream docs), CI and local workstations can supply
# prebuilt Rattle binaries via RATTLE_BIN_DIR containing any subset of:
#   - adler32_lz_bench
#   - ray_sphere_bench
#   - station_agg_bench
#   - stencil_2d_bench
#
# Each binary must implement the exact CLI contract and output witness format
# documented in ../README.md. Any binary whose output disagrees with the
# verified reference witness is rejected by run_head_to_head.sh.
#
# Usage: run_optional_rattle.sh BIN_OUT_DIR COMPILE_CSV
set -euo pipefail

if [ "$#" -ne 2 ]; then
    echo "usage: $0 BIN_OUT_DIR COMPILE_CSV" >&2
    exit 2
fi

BIN_OUT=$1
COMPILE_CSV=$2

if [ -z "${RATTLE_BIN_DIR:-}" ]; then
    echo "hook[rattle]: RATTLE_BIN_DIR unset; skipping live Rattle comparator (will NOT fabricate numbers)." >&2
    exit 0
fi

if [ ! -d "$RATTLE_BIN_DIR" ]; then
    echo "hook[rattle]: RATTLE_BIN_DIR does not exist: $RATTLE_BIN_DIR" >&2
    exit 1
fi

mkdir -p "$BIN_OUT"
found=0
for wl in adler32_lz_bench ray_sphere_bench station_agg_bench stencil_2d_bench; do
    cand="$RATTLE_BIN_DIR/$wl"
    if [ -x "$cand" ]; then
        cp -f "$cand" "$BIN_OUT/$wl"
        chmod +x "$BIN_OUT/$wl"
        bytes=$(stat -c%s "$BIN_OUT/$wl")
        printf 'compile,rattle,%s,prebuilt,NA,NA,%s,prebuilt\n' "$wl" "$bytes" >> "$COMPILE_CSV"
        found=$((found + 1))
        echo "hook[rattle]: registered prebuilt $wl ($bytes bytes)" >&2
    fi
done

if [ "$found" -eq 0 ]; then
    echo "hook[rattle]: no executable workload binaries found in $RATTLE_BIN_DIR" >&2
fi
