#!/usr/bin/env bash
# tests/run_wave12_adaptive_cap.sh — Wave 12 Sections 5, 6 & 7 Verification Gate:
#   - Section 5: Portable Adaptive Executable (`ZAE1`) + Thin Platform Launcher
#                Shim + Bounded LRU Cache + Hysteresis/Cooldown + Fault Rollback
#   - Section 6: Anonymous Capability-Based Hardware Dispatch (Zero Device Labels,
#                Bounded Calibration Micro-Probes, Physical Host vs Simulated
#                Separation, Counter-Intuitive Cases A, B, C)
#   - Section 7: Whole-Application 5-Stage Multi-Device Resource Distribution
#                (4 Head-to-Head Schedulers, Fusion vs Separation, Residency vs
#                Transfer, Hard Policy Controls, Thermal & Mid-Run Failover)
#
# Compiles and executes `tests/freedom_adaptive_cap_test.zag` with `${ZNC:-./znc}`
# and independently validates every invariant and measured metric line.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ZNC="${ZNC:-./znc}"
if [[ "$ZNC" == "./znc" && ! -x "$ZNC" && -x "$ROOT/znc" ]]; then
  ZNC="$ROOT/znc"
fi

export ZAG_NO_ZAGD=1

WORK="$(mktemp -d "${TMPDIR:-/tmp}/zag-wave12-adaptive-cap.XXXXXX")"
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

extract_kv() {
  local line="$1"
  local key="$2"
  local tok=""
  for tok in $line; do
    case "$tok" in
      "${key}="*)
        printf '%s\n' "${tok#*=}"
        return 0
        ;;
    esac
  done
  printf '\n'
}

assert_contains() {
  local haystack="$1"
  local needle="$2"
  local label="$3"
  if printf '%s\n' "$haystack" | grep -Fq -- "$needle"; then
    ok "$label"
  else
    fail "$label (missing: $needle)"
  fi
}

echo "════ wave12-sections-5-6-7: portable adaptive exec & capability dispatch ════"

MOD_ZAE="$ROOT/selfhost/freedom_adaptive_exec.zag"
MOD_CAP="$ROOT/selfhost/freedom_cap_dispatch.zag"
TEST_SRC="$ROOT/tests/freedom_adaptive_cap_test.zag"

for req in "$MOD_ZAE" "$MOD_CAP" "$TEST_SRC"; do
  if [[ ! -f "$req" ]]; then
    echo "XX missing required source: $req" >&2
    exit 1
  fi
done

# 0. Static Zero-Device-Label Audit on selfhost/freedom_cap_dispatch.zag
#    (Ignoring comments and the explicitly requested AppResourcePolicy.max_cpu_pct field)
BAD_LABELS="$(sed 's|//.*||' "$MOD_CAP" \
  | sed 's/max_cpu_pct//g; s/used_cpu//g; s/tot_cpu//g' \
  | grep -inE '(^|[^a-zA-Z0-9])(cpu|gpu|npu|tpu)([^a-zA-Z0-9]|$)' || true)"
if [[ -z "$BAD_LABELS" ]]; then
  ok "Static audit: zero device-label rules (cpu/gpu/npu/tpu) in selfhost/freedom_cap_dispatch.zag"
else
  fail "Static audit found device-label tokens in selfhost/freedom_cap_dispatch.zag: $BAD_LABELS"
fi

if [[ ! -x "$ZNC" ]]; then
  echo "XX znc binary not found or not executable: $ZNC" >&2
  exit 1
fi

BIN="$WORK/freedom_adaptive_cap_test"
"$ZNC" "$TEST_SRC" --no-foreground-cache --no-analyze --no-zagd -o "$BIN"
if [[ -x "$BIN" ]]; then
  ok "compiled tests/freedom_adaptive_cap_test.zag with $ZNC"
else
  fail "expected compiled binary at $BIN"
  exit 1
fi

OUT="$("$BIN")"
printf '%s\n' "$OUT"

# ── Section 5 Checks: ZAE1 Package, 4 Envs, Bounded Cache, Rollback ──────────
assert_contains "$OUT" \
  "ZAE1_PACKAGE_SUMMARY pkg_bytes=312 kernels=3 baseline_bc_bytes=16" \
  "Section 5: compact ZAE1 portable package serialized (312 bytes, 3 kernels, 16-byte baseline)"

assert_contains "$OUT" \
  "ZAE1_RUN label=env_low_ram_cold pkg_bytes=312 shim_bytes=2048 selected=scalar_unroll4 executed=scalar_unroll4 cache_hit=0" \
  "Section 5: env_low_ram_tight_latency cold launch adapts to scalar_unroll4"

assert_contains "$OUT" \
  "ZAE1_RUN label=env_low_ram_warm pkg_bytes=312 shim_bytes=2048 selected=scalar_unroll4 executed=scalar_unroll4 cache_hit=1" \
  "Section 5: env_low_ram_tight_latency warm launch hits bounded cache"

assert_contains "$OUT" \
  "ZAE1_RUN label=env_wide_vec_cold pkg_bytes=312 shim_bytes=2048 selected=wide_vec_tiled executed=wide_vec_tiled cache_hit=0" \
  "Section 5: env_wide_vector_high_ram cold launch adapts to wide_vec_tiled"

assert_contains "$OUT" \
  "ZAE1_RUN label=env_power_saver_cold pkg_bytes=312 shim_bytes=2048 selected=power_compact executed=power_compact cache_hit=0" \
  "Section 5: env_power_saver_battery cold launch adapts to power_compact"

assert_contains "$OUT" \
  "ZAE1_RUN label=env_fault_rollback pkg_bytes=312 shim_bytes=2048 selected=faulty_corrupt executed=portable_baseline cache_hit=0" \
  "Section 5: env_fault_injected_rollback triggers immediate rollback to portable_baseline"

assert_contains "$OUT" \
  "rollback=1 parity=1" \
  "Section 5: rolled-back execution preserves bit-exact parity"

assert_contains "$OUT" \
  "ZAE1_CACHE_ENTRY_CAP entries=8 max_entries=8 used_bytes=5120 evictions=4" \
  "Section 5: bounded LRU cache enforces ZAE1_MAX_CACHE_ENTRIES=8"

assert_contains "$OUT" \
  "ZAE1_CACHE_BYTE_CAP entries=4 max_entries=8 used_bytes=7168 max_bytes=8192 evictions=11 serialized_cache_bytes=208" \
  "Section 5: bounded LRU cache enforces 8192-byte cap and compact serialized cache (208 bytes)"

assert_contains "$OUT" \
  "ZAE1_STABILITY cooldown_skips=1 hysteresis_skips=1 rollbacks=1" \
  "Section 5: cooldown & hysteresis prevent recompilation thrashing"

# ── Section 6 Checks: Anonymous Capability Dispatch & Counter-Intuitive Cases ─
assert_contains "$OUT" "CAP_DEVICE dev_id=0 kind=PHYSICAL_HOST" \
  "Section 6: physical host device explicitly separated from simulated devices"
assert_contains "$OUT" "CAP_DEVICE dev_id=1 kind=SIMULATED_ANONYMOUS" \
  "Section 6: simulated anonymous dev_1 explicitly tagged"
assert_contains "$OUT" "CAP_DEVICE dev_id=2 kind=SIMULATED_ANONYMOUS" \
  "Section 6: simulated anonymous dev_2 explicitly tagged"
assert_contains "$OUT" "CAP_PHYSICAL_HOST_LIVE dev_id=0 elems=4096" \
  "Section 6: live physical host calibration probe executed"

assert_contains "$OUT" "CAP_CASE_A_SMALL_GEOMETRY winner=dev_0" \
  "Section 6 Case A: anonymous dev_0 beats massively parallel dev_1 on small geometry kernel"
assert_contains "$OUT" "CAP_CASE_B_IRREG_REDUCE winner=dev_2" \
  "Section 6 Case B: unfamiliar anonymous streaming dev_2 beats dev_0 and dev_1"
assert_contains "$OUT" "CAP_CASE_C_DENSE_SMALL winner=dev_0" \
  "Section 6 Case C (small): dense stencil stays on dev_0 when transfer is unamortized"
assert_contains "$OUT" "CAP_CASE_C_DENSE_LARGE winner=dev_1" \
  "Section 6 Case C (large): dense stencil flips to dev_1 once working set amortizes transfer"

# ── Section 7 Checks: 4-Scheduler Comparison, Hard Controls, Failover ────────
LINE_SINGLE="$(printf '%s\n' "$OUT" | grep -E '^APP_BENCH sched=SCHED_SINGLE_DEVICE ' | head -n 1 || true)"
LINE_STATIC="$(printf '%s\n' "$OUT" | grep -E '^APP_BENCH sched=SCHED_STATIC_MAP ' | head -n 1 || true)"
LINE_NAIVE="$(printf '%s\n' "$OUT" | grep -E '^APP_BENCH sched=SCHED_NAIVE_PER_STAGE_ADAPTIVE ' | head -n 1 || true)"
LINE_COOPT="$(printf '%s\n' "$OUT" | grep -E '^APP_BENCH sched=SCHED_WHOLE_APP_CO_OPT ' | head -n 1 || true)"

US_SINGLE="$(extract_kv "$LINE_SINGLE" "total_us")"
US_STATIC="$(extract_kv "$LINE_STATIC" "total_us")"
US_NAIVE="$(extract_kv "$LINE_NAIVE" "total_us")"
US_COOPT="$(extract_kv "$LINE_COOPT" "total_us")"
XB_NAIVE="$(extract_kv "$LINE_NAIVE" "xfer_bytes")"
XB_COOPT="$(extract_kv "$LINE_COOPT" "xfer_bytes")"
FUSED_COOPT="$(extract_kv "$LINE_COOPT" "fused")"

if [[ -n "$US_COOPT" && -n "$US_NAIVE" && -n "$US_STATIC" && -n "$US_SINGLE" \
      && "$US_COOPT" -lt "$US_NAIVE" && "$US_NAIVE" -lt "$US_STATIC" && "$US_STATIC" -lt "$US_SINGLE" ]]; then
  ok "Section 7: 4-scheduler latency order verified (CO_OPT=${US_COOPT}us < NAIVE=${US_NAIVE}us < STATIC=${US_STATIC}us < SINGLE=${US_SINGLE}us)"
else
  fail "Section 7: unexpected 4-scheduler latency order (CO_OPT=${US_COOPT} NAIVE=${US_NAIVE} STATIC=${US_STATIC} SINGLE=${US_SINGLE})"
fi

if [[ -n "$XB_COOPT" && -n "$XB_NAIVE" && "$XB_COOPT" -lt "$XB_NAIVE" && "$FUSED_COOPT" -ge 2 ]]; then
  ok "Section 7: WHOLE_APP_CO_OPT cuts transfer bytes (${XB_NAIVE} -> ${XB_COOPT}) and fuses ${FUSED_COOPT} stage pairs"
else
  fail "Section 7: expected transfer reduction and >=2 fused stage pairs (xfer ${XB_NAIVE} -> ${XB_COOPT}, fused=${FUSED_COOPT})"
fi

assert_contains "$OUT" "APP_HARD_POLICY sched=SCHED_WHOLE_APP_CO_OPT ok=1 hard_ok=1" \
  "Section 7: strict AppResourcePolicy hard limits obeyed without violation"
assert_contains "$OUT" "APP_FAILOVER sched=SCHED_WHOLE_APP_CO_OPT ok=1 hard_ok=1" \
  "Section 7: mid-run device unavailability triggers graceful failover"
assert_contains "$OUT" "WAVE12_ADAPTIVE_CAP_PASS sections=5,6,7" \
  "Wave 12 Sections 5, 6 & 7 pure-Zag verification suite passed all assertions"

echo "════ wave12-sections-5-6-7: $PASS passed, $FAIL failed ════"
[[ "$FAIL" -eq 0 ]]
