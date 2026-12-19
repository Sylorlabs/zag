#!/usr/bin/env bash
# Wave 8C: Test harness for Zag's Microarchitectural Performance-First Cost Model
# Pure bash + Zag (no Python/C dependencies inside zag-poc/).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

: "${ZNC:=./znc}"
SRC_MODEL="selfhost/freedom_microarch.zag"
SRC_TEST="tests/freedom_microarch_test.zag"

if [ ! -f "$SRC_MODEL" ]; then
    echo "FAIL: missing $SRC_MODEL" >&2
    exit 1
fi
if [ ! -f "$SRC_TEST" ]; then
    echo "FAIL: missing $SRC_TEST" >&2
    exit 1
fi

# Verify pure-Zag hygiene on Wave 8C files (no stray Python/C files in scope)
for f in "$SRC_MODEL" "$SRC_TEST"; do
    case "$f" in
        *.zag) ;;
        *) echo "FAIL: non-Zag file in Wave 8C tree: $f" >&2; exit 1 ;;
    esac
done

# Verify required Wave 8C architectural symbols exist in freedom_microarch.zag
for sym in \
    "ARCH_X86_ZEN5" \
    "ARCH_X86_GOLDEN_COVE" \
    "ARCH_ARM64_NEOVERSE_V2" \
    "ARCH_VULKAN_IGPU" \
    "ARCH_VULKAN_DGPU" \
    "MicroarchProfile" \
    "MaDag" \
    "ma_evaluate_dag" \
    "ma_evaluate_parallel_workload" \
    "ma_compare_candidates" \
    "OBJ_PERF_FIRST" \
    "OBJ_SIZE_FIRST" \
    "OBJ_ENERGY_FIRST" \
    "OBJ_REALTIME_WCET" \
    "MaCalibration" \
    "ma_calib_report"; do
    if ! grep -q "$sym" "$SRC_MODEL"; then
        echo "FAIL: required symbol '$sym' missing from $SRC_MODEL" >&2
        exit 1
    fi
done

if [ ! -x "$ZNC" ]; then
    echo "FAIL: znc binary not found or not executable at $ZNC (set ZNC=/path/to/znc)" >&2
    exit 1
fi

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

BIN_OUT="$WORK_DIR/freedom_microarch_test"
"$ZNC" "$SRC_TEST" --no-zagd --no-foreground-cache -o "$BIN_OUT"

OUT="$("$BIN_OUT")"
printf '%s\n' "$OUT"

if ! printf '%s\n' "$OUT" | grep -qx 'freedom_microarch: pass=29 fail=0'; then
    echo "FAIL: unexpected test output from freedom_microarch_test" >&2
    exit 1
fi

echo "ok: Wave 8C microarchitectural cost model verified (29/29 assertions)"
