#!/usr/bin/env bash
# tests/run_wave11_eval200.sh — Wave 12 Section 2:
# Honest Blind 204-Problem Discovery Suite + True Source/Compiler/Held-Out SHA-256 Freeze
# + Independent Mutation-Catching Verifier Gate (6/6 Forged Certificate Rejection).
#
# Computes real SHA-256 digests of:
#   - selfhost/freedom_eval200.zag   (optimizer source)
#   - $ZNC                           (compiler binary)
#   - tests/eval200_frozen_heldout.zag (separate frozen held-out catalog)
# verifies zero import/leakage of the held-out catalog inside selfhost/freedom_eval200.zag,
# compiles and executes tests/freedom_eval200_test.zag, and validates all honest metrics.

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

MOD_SRC="$ROOT/selfhost/freedom_eval200.zag"
HELDOUT_SRC="$ROOT/tests/eval200_frozen_heldout.zag"
TEST_SRC="$ROOT/tests/freedom_eval200_test.zag"

for req_file in "$MOD_SRC" "$HELDOUT_SRC" "$TEST_SRC"; do
  if [[ ! -f "$req_file" ]]; then
    echo "XX missing required source: $req_file" >&2
    exit 1
  fi
done

echo "════ wave12-honest-eval200: testing $ZNC ════"

# 1. TRUE Source + Compiler + Frozen Held-Out Cryptographic SHA-256 Freeze
FREEZE_SOURCE_SHA256="$(sha256sum "$MOD_SRC" | awk '{print $1}')"
FREEZE_COMPILER_SHA256="$(sha256sum "$ZNC" | awk '{print $1}')"
FREEZE_HELDOUT_SHA256="$(sha256sum "$HELDOUT_SRC" | awk '{print $1}')"

echo "FREEZE_SOURCE_SHA256=${FREEZE_SOURCE_SHA256} FREEZE_COMPILER_SHA256=${FREEZE_COMPILER_SHA256} FREEZE_HELDOUT_SHA256=${FREEZE_HELDOUT_SHA256}"

if [[ "${#FREEZE_SOURCE_SHA256}" -eq 64 && "${#FREEZE_COMPILER_SHA256}" -eq 64 && "${#FREEZE_HELDOUT_SHA256}" -eq 64 ]]; then
  ok "Computed real 256-bit SHA-256 digests for optimizer source, compiler binary, and frozen held-out catalog"
else
  fail "Invalid SHA-256 digest length"
fi

# 2. Static Isolation & Anti-Leakage Audit on Optimizer Source
if grep -qE 'eval200_frozen_heldout|ALGO_HARD_DERIVATION_SEARCH|req_prim_mask|req_expr_tier|req_repr_tier|req_depth|req_proof_tier|expected_impossible' "$MOD_SRC"; then
  fail "Optimizer source contains forbidden held-out reference or answer-leaking metadata!"
else
  ok "Static audit: zero held-out imports and zero answer-leaking metadata in selfhost/freedom_eval200.zag"
fi

# 3. Compile with znc
BIN="$WORK/freedom_eval200_test"
"$ZNC" "$TEST_SRC" --no-foreground-cache --no-analyze --no-zagd -o "$BIN"
if [[ -x "$BIN" ]]; then
  ok "Compiled tests/freedom_eval200_test.zag with $ZNC"
else
  fail "Expected compiled binary at $BIN"
  exit 1
fi

# 4. Execute with real SHA-256 environment verification
OUT="$(EVAL200_MOD_PATH="$MOD_SRC" \
       EVAL200_SOURCE_SHA256="$FREEZE_SOURCE_SHA256" \
       EVAL200_COMPILER_SHA256="$FREEZE_COMPILER_SHA256" \
       EVAL200_HELDOUT_SHA256="$FREEZE_HELDOUT_SHA256" \
       "$BIN")"
printf '%s\n' "$OUT"

# 5. Validate Catalog Integrity, True SHA-256 Match, and 6/6 Adversarial Mutation Rejection
assert_contains "$OUT" \
  "CATALOG_INTEGRITY total=204 domains=17 dev_per_domain=6 ho_per_domain=6 unique_ids=204 unique_names=204 heldout_isolated=1" \
  "Catalog integrity: 204 distinct problems across 17 domains (102 Dev + 102 isolated Frozen Held-Out)"

assert_contains "$OUT" \
  "env_sha_match=1" \
  "Pure-Zag FIPS 180-4 SHA-256 of selfhost/freedom_eval200.zag matches sha256sum bit-for-bit"

assert_contains "$OUT" \
  "ADVERSARIAL_MUTATION_PROOF mutated=6 rejected=6/6 forged_certs_caught=100% statistical_only_rejected=1" \
  "Mandatory adversarial mutation proof: 6/6 (100%) consistently forged certificates rejected + STATISTICAL_ONLY refused"

# 6. Verify Identical Frozen Optimizer Digest Across Dev and Held-Out
FREEZE_LINE="$(printf '%s\n' "$OUT" | grep -E '^FREEZE_DIGEST ' | head -n 1 || true)"
if [[ -z "$FREEZE_LINE" ]]; then
  fail "Missing FREEZE_DIGEST line"
else
  DIG_DEV="$(extract_kv "$FREEZE_LINE" "dev")"
  DIG_HO="$(extract_kv "$FREEZE_LINE" "ho")"
  F_OK="$(extract_kv "$FREEZE_LINE" "freeze_ok")"
  SUP_RULES="$(extract_kv "$FREEZE_LINE" "supplied_rules")"
  if [[ -n "$DIG_DEV" && "$DIG_DEV" == "$DIG_HO" && "$F_OK" == "1" && "$SUP_RULES" == "0" ]]; then
    ok "Frozen source+binary+config digest identical across Dev & Held-Out (digest=${DIG_DEV}, rules=0)"
  else
    fail "Freeze digest mismatch: $FREEZE_LINE"
  fi
fi

# 7. Verify All 17 Domains Reported Separately
DOM_COUNT="$(printf '%s\n' "$OUT" | grep -cE '^DOMAIN_METRICS dom=' || true)"
if [[ "$DOM_COUNT" == "17" ]]; then
  ok "All 17 required domains reported in DOMAIN_METRICS"
else
  fail "Expected 17 DOMAIN_METRICS lines, got ${DOM_COUNT}"
fi

# 8. Verify Zero False Deployments & 100% Sound Refusals on Both Splits
for sp in DEV HELD_OUT; do
  line="$(printf '%s\n' "$OUT" | grep -E "^SPLIT_SUMMARY split=${sp} " | head -n 1 || true)"
  if [[ -z "$line" ]]; then
    fail "Missing SPLIT_SUMMARY for ${sp}"
    continue
  fi
  tot="$(extract_kv "$line" "total")"
  feas="$(extract_kv "$line" "feasible")"
  disc="$(extract_kv "$line" "discovered")"
  imp="$(extract_kv "$line" "impossible")"
  ref="$(extract_kv "$line" "sound_refusals")"
  fdep="$(extract_kv "$line" "false_deploys")"
  evals="$(extract_kv "$line" "evals")"
  if [[ "$tot" == "102" && "$fdep" == "0" && "$ref" == "$imp" && "$evals" -gt 0 ]]; then
    ok "split=${sp}: honest discovered=${disc}/${feas} sound_refusals=${ref}/${imp} false_deploys=0 real_evals=${evals}"
  else
    fail "split=${sp} failed honesty/soundness gate: $line"
  fi
done

assert_contains "$OUT" \
  "WAVE12_HONEST_EVAL200_PASS total=204 domains=17" \
  "End-to-end Wave 12 Honest Discovery suite passed"

echo "════ wave12-honest-eval200: $PASS passed, $FAIL failed ════"
[[ "$FAIL" -eq 0 ]]
