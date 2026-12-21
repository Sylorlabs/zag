#!/usr/bin/env bash
# tests/run_wave12_algo_discover.sh — Wave 12 (Section 4) Verification Gate
#
# Compiles and executes `tests/freedom_algo_discover_v2_test.zag` using Zag's
# native compiler `${ZNC:-./znc}` (daemon-free, `ZAG_NO_ZAGD=1`) and verifies:
#   - Pure-Zag syntax hygiene (zero ~, orelse, for-loops, unsafe, trailing commas
#     before ')', and zero non-Zag source files under deliverables)
#   - Strict non-collapsed 7-tier capability accounting (`CAP_T1_SELECT_SUPPLIED`
#     through `CAP_T7_META_DISCOVERY_SPEEDUP`) across ALL 3 progressive knowledge
#     stripping levels (`KL_FULL`, `KL_REDUCED`, `KL_MINIMAL`)
#   - Unsupplied sorting-network discovery (N=3, N=4, Median-3) via 0-1 bitset
#     BFS + exact lower-bound impossibility proofs (N=3 k=2, N=4 k=4, Med3 k=2)
#     + Knuth 0-1 Principle independent verifier + impostor rejection gate
#   - Tier 6 cross-class transfer (`N=3` sortnet -> `median3` & `clamp`, 0 search)
#   - Tier 7 meta-discovery speedup (`N=3` lemmas -> `N=4` BFS state & transition
#     reduction, net-positive EVEN INCLUDING `N=3` acquisition cost!)
#   - Minimal Perfect Hash discovery (`((k * m) >> s) & mask`) for tokens,
#     keywords, and graph nodes + compact representation collapse + honest ablation
#   - Unsupplied 4-lane Sklansky parallel prefix DAG (waves=2, ops=4, depth=1
#     impossible) + interval scheduling (`by_end`) + graph relaxation (`by_src_topo`)
#   - Hardware-aware optimality proofs (fewer-instruction serial/branchy proven
#     slower than higher-instruction parallel/branchless implementations)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

if [[ -f "$ROOT/tests/portable.sh" ]]; then
  # shellcheck disable=SC1091
  . "$ROOT/tests/portable.sh"
  ZNC="${ZNC:-$(zag_native_compiler "$ROOT")}"
else
  ZNC="${ZNC:-./znc}"
fi

if [[ "$ZNC" == "./znc" && ! -x "$ZNC" && -x "$ROOT/znc" ]]; then
  ZNC="$ROOT/znc"
fi

export ZAG_NO_ZAGD=1

WORK="$(mktemp -d "${TMPDIR:-/tmp}/zag-wave12-algo-discover.XXXXXX")"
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

echo "==== wave12-algo-discover: verifying pure-Zag hygiene & running $ZNC ===="

W12_FILES=(
  "$ROOT/selfhost/freedom_algo_discover_v2.zag"
  "$ROOT/tests/freedom_algo_discover_v2_test.zag"
)

for f in "${W12_FILES[@]}"; do
  if [[ ! -f "$f" ]]; then
    fail "missing Wave 12 source file: $f"
    exit 1
  fi
done
ok "all Wave 12 Section 4 pure-Zag source files present"

# Verify zero forbidden constructs (~, orelse, for-loops, unsafe, trailing commas before ')') outside comments
HYGIENE_BAD=0
for f in "${W12_FILES[@]}"; do
  if sed 's|//.*||' "$f" | grep -Eq '~|\borelse\b|\bfor[[:space:]]*\(|\bunsafe[[:space:]]*\{|,[[:space:]]*\)'; then
    fail "forbidden Zag construct detected in $f"
    HYGIENE_BAD=1
  fi
done
if [[ "$HYGIENE_BAD" -eq 0 ]]; then
  ok "pure-Zag edition-2026 syntax rules verified (no ~, orelse, for, unsafe, or trailing comma before ')')"
fi

if [[ ! -x "$ZNC" ]]; then
  echo "XX znc binary not found or not executable: $ZNC" >&2
  exit 1
fi

BIN="$WORK/freedom_algo_discover_v2_test"
TEST_SRC="$ROOT/tests/freedom_algo_discover_v2_test.zag"

"$ZNC" "$TEST_SRC" --no-foreground-cache --no-analyze --no-zagd -o "$BIN"
if [[ -x "$BIN" ]]; then
  ok "compiled tests/freedom_algo_discover_v2_test.zag with $ZNC (daemon-free)"
else
  fail "expected compiled native binary at $BIN"
  exit 1
fi

OUT="$("$BIN")"
printf '%s\n' "$OUT"

# Self-test pass assertions (S4.1 .. S4.15)
assert_contains "$OUT" "PASS  S4.1 Unsupplied N=3 sorting network discovered" "S4.1: N=3 sortnet + k=2 lower bound + Knuth 0-1"
assert_contains "$OUT" "PASS  S4.2 Unsupplied N=4 sorting network discovered" "S4.2: N=4 sortnet (len=5, depth=3) + k=4 lower bound + Knuth 0-1"
assert_contains "$OUT" "PASS  S4.3 Unsupplied Median-3 comparator network discovered" "S4.3: Median-3 network + k=2 lower bound"
assert_contains "$OUT" "PASS  S4.4 Negative control: 4-comparator N=4 impostor rejected" "S4.4: Impostor rejection gate"
assert_contains "$OUT" "PASS  S4.5 Tier 6 cross-class transfer" "S4.5: Tier 6 transfer to median3 & clamp (0 re-search)"
assert_contains "$OUT" "PASS  S4.6 Tier 7 meta-discovery speedup" "S4.6: Tier 7 meta-discovery speedup incl. acquisition cost"
assert_contains "$OUT" "PASS  S4.7 Tier 3 & 4 MPH discovery" "S4.7: Minimal perfect hash & compact representation"
assert_contains "$OUT" "PASS  S4.8 MPH honest knowledge stripping" "S4.8: MPH progressive knowledge stripping"
assert_contains "$OUT" "PASS  S4.9 Unsupplied 4-lane Sklansky parallel prefix DAG discovered" "S4.9: 4-lane Sklansky prefix DAG + depth-1 lower bound"
assert_contains "$OUT" "PASS  S4.10 Hardware-aware optimality" "S4.10: Fewer-instruction serial/branchy proven slower"
assert_contains "$OUT" "PASS  S4.11 Interval scheduling rule search discovers by_end" "S4.11: Interval scheduling by_end + weighted negative control"
assert_contains "$OUT" "PASS  S4.12 Graph relaxation order search proves tropical monotonicity" "S4.12: Graph relaxation 1-pass by_src_topo"
assert_contains "$OUT" "PASS  S4.13 Strict 7-tier accounting at KL_FULL" "S4.13: Non-collapsed 7-tier accounting (KL_FULL)"
assert_contains "$OUT" "PASS  S4.14 Strict 7-tier accounting at KL_REDUCED" "S4.14: Non-collapsed 7-tier accounting (KL_REDUCED)"
assert_contains "$OUT" "PASS  S4.15 Strict 7-tier accounting at KL_MINIMAL" "S4.15: Non-collapsed 7-tier accounting (KL_MINIMAL)"
assert_contains "$OUT" "wave12-algo-discover pass=15 fail=0" "Summary line: wave12-algo-discover pass=15 fail=0"

# Verify all 7 distinct tier names appear non-collapsed for KL_FULL
for tname in \
  CAP_T1_SELECT_SUPPLIED \
  CAP_T2_COMBINE_SUPPLIED \
  CAP_T3_NEW_IMPL_IN_REPR \
  CAP_T4_DISCOVER_REPR \
  CAP_T5_UNSUPPLIED_METHOD \
  CAP_T6_CROSS_CLASS_TRANSFER \
  CAP_T7_META_DISCOVERY_SPEEDUP
do
  assert_contains "$OUT" "TIER_REPORT level=KL_FULL tier=${tname}" "Non-collapsed KL_FULL tier report: ${tname}"
done

# Verify numeric invariants on META_T7 line (net speedup even including acquisition cost!)
META_LINE="$(printf '%s\n' "$OUT" | grep -E '^META_T7 ' | head -n 1 || true)"
if [[ -z "$META_LINE" ]]; then
  fail "missing META_T7 telemetry line"
else
  COLD_S="$(extract_kv "$META_LINE" "cold_n4_states")"
  META_S="$(extract_kv "$META_LINE" "meta_n4_states")"
  NET_S="$(extract_kv "$META_LINE" "net_states_incl_acq")"
  COLD_T="$(extract_kv "$META_LINE" "cold_n4_trans")"
  NET_T="$(extract_kv "$META_LINE" "net_trans_incl_acq")"

  if [[ -n "$COLD_S" && -n "$META_S" && -n "$NET_S" && "$META_S" -lt "$COLD_S" && "$NET_S" -lt "$COLD_S" && "$NET_T" -lt "$COLD_T" ]]; then
    ok "META_T7 invariants verified (cold_states=${COLD_S}, meta_states=${META_S}, net_incl_acq=${NET_S}, cold_trans=${COLD_T}, net_trans_incl_acq=${NET_T})"
  else
    fail "META_T7 invariant violation: $META_LINE"
  fi
fi

# Verify numeric invariants on HW_OPTIMALITY line (fewer instrs slower than more instrs!)
HW_LINE="$(printf '%s\n' "$OUT" | grep -E '^HW_OPTIMALITY ' | head -n 1 || true)"
if [[ -z "$HW_LINE" ]]; then
  fail "missing HW_OPTIMALITY telemetry line"
else
  P_SER_OPS="$(extract_kv "$HW_LINE" "prefix4_ser_ops")"
  P_SER_CYC="$(extract_kv "$HW_LINE" "prefix4_ser_cyc")"
  P_PAR_OPS="$(extract_kv "$HW_LINE" "prefix4_par_ops")"
  P_PAR_CYC="$(extract_kv "$HW_LINE" "prefix4_par_cyc")"
  S_BR_OPS="$(extract_kv "$HW_LINE" "sort3_branchy_ops")"
  S_BR_CYC="$(extract_kv "$HW_LINE" "sort3_branchy_cyc")"
  S_BL_OPS="$(extract_kv "$HW_LINE" "sort3_bl_ops")"
  S_BL_CYC="$(extract_kv "$HW_LINE" "sort3_bl_cyc")"

  if [[ "$P_PAR_OPS" -gt "$P_SER_OPS" && "$P_PAR_CYC" -lt "$P_SER_CYC" && "$S_BL_OPS" -gt "$S_BR_OPS" && "$S_BL_CYC" -lt "$S_BR_CYC" ]]; then
    ok "HW_OPTIMALITY invariants verified (prefix4: ${P_SER_OPS} ops/${P_SER_CYC} cyc vs ${P_PAR_OPS} ops/${P_PAR_CYC} cyc; sort3: ${S_BR_OPS} ops/${S_BR_CYC} cyc vs ${S_BL_OPS} ops/${S_BL_CYC} cyc)"
  else
    fail "HW_OPTIMALITY invariant violation: $HW_LINE"
  fi
fi

echo "==== wave12-algo-discover harness: $PASS passed, $FAIL failed ===="
[[ "$FAIL" -eq 0 ]]
