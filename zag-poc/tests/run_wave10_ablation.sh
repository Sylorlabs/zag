#!/usr/bin/env bash
# tests/run_wave10_ablation.sh — Wave 10A Progressive Knowledge Ablation &
# Novel Autonomous Mathematical Discovery Verification Harness.
#
# Compiles and executes `tests/freedom_ablation_test.zag` using `${ZNC:-./znc}`
# and validates:
#   1. All 4 progressive ablation levels (3 -> 2 -> 1 -> 0) emit valid
#      machine-parseable `ABLATION ...` lines with `certs_ok=1`.
#   2. Strict monotonicity & honest ablation: Level 0 honestly fails tasks
#      whose axioms were stripped (`failed > 0`) while still autonomously
#      discovering all 5 bit-vector/branchless held-out tasks (`derived >= 5`).
#   3. Zero supplied rewrite rules at Levels 2, 1, and 0 (`supplied_rules=0`).
#   4. Mathematical quotient pruning ratio > 50% (`quotient_prune_pct > 50`)
#      across every ablation level.
#   5. Cross-family reusable lemma promotion across both `clear_lsb -> is_pow2`
#      and `mod_65521 -> Adler-32`, plus exhaustive 65,536-pair `sat_add_u8` proof.
#
# Pure Zag + bash (zero Python/C/JS/Rust/Zig).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ZNC="${ZNC:-./znc}"
if [[ "$ZNC" == "./znc" && ! -x "$ZNC" && -x "$ROOT/znc" ]]; then
  ZNC="$ROOT/znc"
fi

export ZAG_NO_ZAGD=1

if [[ ! -x "$ZNC" ]]; then
  echo "XX znc binary not found or not executable: $ZNC" >&2
  exit 1
fi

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

echo "════ wave10a-ablation-discover: testing $ZNC ════"

BIN="$WORK/freedom_ablation_test"
TEST_SRC="$ROOT/tests/freedom_ablation_test.zag"

if [[ ! -f "$TEST_SRC" ]]; then
  echo "XX missing test source: $TEST_SRC" >&2
  exit 1
fi

"$ZNC" "$TEST_SRC" --no-foreground-cache --no-analyze --no-zagd -o "$BIN"
if [[ -x "$BIN" ]]; then
  ok "compiled tests/freedom_ablation_test.zag with $ZNC"
else
  fail "expected compiled binary at $BIN"
  exit 1
fi

OUT="$("$BIN")"
printf '%s\n' "$OUT"

assert_contains "$OUT" "FAMILY1_DIVMOD divisors=12 universal_proof=1 add_flag_both=1 tamper_rejected=1" \
  "Family 1: constructive Euclidean div/mod over 12 unseen divisors + tamper rejection"
assert_contains "$OUT" "sat_add_u8_exhaustive=65536 lemma_promotions=2" \
  "Families 2-4: COQ discovery + exhaustive 65536-pair sat_add_u8 + 2 cross-family lemma promotions"
assert_contains "$OUT" "FAMILY5_REPR" \
  "Family 5: AoS vs SoA vs Bit-Packed representation discovery & bijection proof"
assert_contains "$OUT" "WAVE10A_ABLATION_PASS all_assertions=ok" \
  "Zag native test suite exited 0 with all internal assertions green"

# Parse and independently verify all 4 ABLATION summary lines
check_level() {
  local lvl="$1"
  local exp_derived="$2"
  local exp_failed="$3"
  local req_zero_rules="$4"
  local line=""
  line="$(printf '%s\n' "$OUT" | grep -E "^ABLATION level=${lvl} " | head -n 1 || true)"
  if [[ -z "$line" ]]; then
    fail "missing ABLATION line for level=${lvl}"
    return
  fi

  local derived="" failed="" supplied="" prune="" verified="" reuses="" certs_ok=""
  derived="$(extract_kv "$line" "derived")"
  failed="$(extract_kv "$line" "failed")"
  supplied="$(extract_kv "$line" "supplied_rules")"
  prune="$(extract_kv "$line" "quotient_prune_pct")"
  verified="$(extract_kv "$line" "verified")"
  reuses="$(extract_kv "$line" "lemma_reuses")"
  certs_ok="$(extract_kv "$line" "certs_ok")"

  if [[ "$derived" == "$exp_derived" && "$failed" == "$exp_failed" ]]; then
    ok "level=${lvl}: derived=${derived} failed=${failed} (matches honest ablation expectation)"
  else
    fail "level=${lvl}: expected derived=${exp_derived} failed=${exp_failed}, got derived=${derived} failed=${failed}"
  fi

  if [[ "$req_zero_rules" == "1" ]]; then
    if [[ "$supplied" == "0" ]]; then
      ok "level=${lvl}: supplied_rules=0 verified"
    else
      fail "level=${lvl}: expected supplied_rules=0, got ${supplied}"
    fi
  fi

  if [[ -n "$prune" && "$prune" -gt 50 ]]; then
    ok "level=${lvl}: quotient_prune_pct=${prune}% (> 50% threshold)"
  else
    fail "level=${lvl}: expected quotient_prune_pct > 50, got '${prune}'"
  fi

  if [[ "$certs_ok" == "1" && -n "$verified" && "$verified" -gt 65000 ]]; then
    ok "level=${lvl}: certs_ok=1 verified=${verified} lemma_reuses=${reuses}"
  else
    fail "level=${lvl}: certificate or sample verification failed (certs_ok=${certs_ok} verified=${verified})"
  fi
}

check_level 3 11 0 0
check_level 2 11 0 1
check_level 1 10 1 1
check_level 0  5 6 1

# Explicit check that Level 0 honestly fails tasks requiring stripped axioms
L0_LINE="$(printf '%s\n' "$OUT" | grep -E "^ABLATION level=0 " | head -n 1 || true)"
L0_FAILED="$(extract_kv "$L0_LINE" "failed")"
L0_DERIVED="$(extract_kv "$L0_LINE" "derived")"
if [[ -n "$L0_FAILED" && "$L0_FAILED" -gt 0 && -n "$L0_DERIVED" && "$L0_DERIVED" -ge 5 ]]; then
  ok "honest ablation confirmed: Level 0 fails ${L0_FAILED} stripped-axiom tasks while deriving ${L0_DERIVED} bit-vector/branchless laws"
else
  fail "honest ablation check failed on Level 0 (derived=${L0_DERIVED}, failed=${L0_FAILED})"
fi

echo "════ wave10a-ablation-discover: $PASS passed, $FAIL failed ════"
[[ "$FAIL" -eq 0 ]]
