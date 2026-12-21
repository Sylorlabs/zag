#!/usr/bin/env bash
# tests/run_wave11_eval200.sh — Wave 11 Section 6:
# 204-Problem Independent Evaluation Across 17 Domains (102 Dev vs. 102 Frozen Held-Out)
# + Frozen Optimizer Digest Gate + Honest Typed Failure Taxonomy + Sound-Refusal Audit
# + Separated 1,020-Instance Parametric Stress Expansion.
#
# Compiles and executes `tests/freedom_eval200_test.zag` with `${ZNC:-./znc}`
# and independently validates every per-domain, Dev/Held-Out split, sound-refusal,
# proof-certificate, freeze-digest, and stress-expansion assertion.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ZNC="${ZNC:-./znc}"
if [[ "$ZNC" == "./znc" && ! -x "$ZNC" && -x "$ROOT/znc" ]]; then
  ZNC="$ROOT/znc"
fi

export ZAG_NO_ZAGD=1

WORK="$(mktemp -d)"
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

if [[ ! -x "$ZNC" ]]; then
  echo "XX znc binary not found or not executable: $ZNC" >&2
  exit 1
fi

echo "════ wave11-eval200: testing $ZNC ════"

BIN="$WORK/freedom_eval200_test"
TEST_SRC="$ROOT/tests/freedom_eval200_test.zag"
MOD_SRC="$ROOT/selfhost/freedom_eval200.zag"

if [[ ! -f "$MOD_SRC" ]]; then
  echo "XX missing module source: $MOD_SRC" >&2
  exit 1
fi
if [[ ! -f "$TEST_SRC" ]]; then
  echo "XX missing test source: $TEST_SRC" >&2
  exit 1
fi

"$ZNC" "$TEST_SRC" --no-foreground-cache --no-analyze --no-zagd -o "$BIN"
if [[ -x "$BIN" ]]; then
  ok "compiled tests/freedom_eval200_test.zag with $ZNC"
else
  fail "expected compiled binary at $BIN"
  exit 1
fi

OUT="$("$BIN")"
printf '%s\n' "$OUT"

# 1. Catalog Integrity & Freeze/Tamper Gate
assert_contains "$OUT" \
  "CATALOG_INTEGRITY total=204 domains=17 dev_per_domain=6 ho_per_domain=6 unique_ids=204 unique_names=204" \
  "Catalog integrity: 204 distinct problems across 17 domains (102 Dev + 102 Held-Out)"

assert_contains "$OUT" \
  "mutation_detected=1 hash_tamper_rejected=1 cost_forge_rejected=1" \
  "Freeze digest mutation sensitivity & proof certificate tamper rejection"

# 2. Frozen Optimizer Digest Identical Across Dev and Held-Out
FREEZE_LINE="$(printf '%s\n' "$OUT" | grep -E '^FREEZE_DIGEST ' | head -n 1 || true)"
if [[ -z "$FREEZE_LINE" ]]; then
  fail "missing FREEZE_DIGEST line"
else
  DIG_DEV="$(extract_kv "$FREEZE_LINE" "dev")"
  DIG_HO="$(extract_kv "$FREEZE_LINE" "ho")"
  F_OK="$(extract_kv "$FREEZE_LINE" "freeze_ok")"
  SUP_RULES="$(extract_kv "$FREEZE_LINE" "supplied_rules")"
  SUP_AXIOMS="$(extract_kv "$FREEZE_LINE" "supplied_axioms")"
  if [[ -n "$DIG_DEV" && "$DIG_DEV" == "$DIG_HO" && "$F_OK" == "1" && "$SUP_RULES" == "0" && "$SUP_AXIOMS" == "18" ]]; then
    ok "Frozen optimizer digest verified identical across Dev & Held-Out (digest=${DIG_DEV}, rules=0, axioms=18)"
  else
    fail "Freeze digest mismatch or invalid knowledge counts: $FREEZE_LINE"
  fi
fi

# 3. Verify All 17 Domains Reported Separately
DOM_COUNT="$(printf '%s\n' "$OUT" | grep -cE '^DOMAIN_METRICS dom=' || true)"
if [[ "$DOM_COUNT" == "17" ]]; then
  ok "All 17 required domains reported in DOMAIN_METRICS"
else
  fail "Expected 17 DOMAIN_METRICS lines, got ${DOM_COUNT}"
fi

for dom_id in 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16; do
  if printf '%s\n' "$OUT" | grep -qE "^DOMAIN_METRICS dom=${dom_id} "; then
    :
  else
    fail "Missing DOMAIN_METRICS entry for dom=${dom_id}"
  fi
done
ok "Every domain index 0..16 verified present"

# 4. Verify Strict Dev vs. Frozen Held-Out Split Summaries & Honest Non-100% Discovery
check_split() {
  local sp="$1"
  local exp_total="$2"
  local exp_feas="$3"
  local exp_disc="$4"
  local exp_fail_f="$5"
  local exp_imp="$6"
  local exp_ref="$7"
  local line=""
  line="$(printf '%s\n' "$OUT" | grep -E "^SPLIT_SUMMARY split=${sp} " | head -n 1 || true)"
  if [[ -z "$line" ]]; then
    fail "missing SPLIT_SUMMARY line for split=${sp}"
    return
  fi
  local tot="" feas="" disc="" fail_f="" imp="" ref="" fdep=""
  tot="$(extract_kv "$line" "total")"
  feas="$(extract_kv "$line" "feasible")"
  disc="$(extract_kv "$line" "discovered")"
  fail_f="$(extract_kv "$line" "failed_feasible")"
  imp="$(extract_kv "$line" "impossible")"
  ref="$(extract_kv "$line" "sound_refusals")"
  fdep="$(extract_kv "$line" "false_deploys")"
  if [[ "$tot" == "$exp_total" && "$feas" == "$exp_feas" && "$disc" == "$exp_disc" && "$fail_f" == "$exp_fail_f" && "$imp" == "$exp_imp" && "$ref" == "$exp_ref" && "$fdep" == "0" ]]; then
    ok "split=${sp}: total=${tot} discovered=${disc}/${feas} failed_feasible=${fail_f} sound_refusals=${ref}/${imp} false_deploys=0"
  else
    fail "split=${sp} mismatch: got '$line'"
  fi
}

check_split "DEV"      102 100 96 4  2  2
check_split "HELD_OUT" 102 84  51 33 18 18

# 5. Verify Exact Typed Failure Taxonomy Across Both Splits
assert_contains "$OUT" \
  "FAILURE_TAXONOMY split=DEV expr=1 prim=1 budget=1 deriv=0 proof=0 repr=1 imposs=2" \
  "Dev split exact typed failure taxonomy verified"

assert_contains "$OUT" \
  "FAILURE_TAXONOMY split=HELD_OUT expr=9 prim=6 budget=5 deriv=4 proof=3 repr=6 imposs=18" \
  "Held-Out split exact typed failure taxonomy verified (all 7 failure codes exercised)"

# 6. Verify Separated Parametric Stress Expansion (1,020 Instances)
assert_contains "$OUT" \
  "PARAMETRIC_STRESS generated=1020 verified=1020 sound_refusals=204 unexpected_fail=0" \
  "Separated parametric stress expansion: 1,020 verified instances (204 negative refusals, 0 unexpected failures)"

# 7. Final End-to-End Pass Marker
assert_contains "$OUT" \
  "WAVE11_EVAL200_PASS distinct_problems=204 domains=17 dev=102 held_out=102 dev_disc=96/100 ho_disc=51/84 sound_refusals=20/20 stress_instances=1020 freeze_ok=1" \
  "Pure-Zag Wave 11 204-problem evaluation test suite exited 0 with all assertions green"

echo "════ wave11-eval200: $PASS passed, $FAIL failed ════"
[[ "$FAIL" -eq 0 ]]
