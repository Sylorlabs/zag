#!/usr/bin/env bash
# tests/run_wave11_struct_kb.sh — Wave 11 (Sections 4 & 5) Verification Gate
#
# Compiles and executes `tests/freedom_struct_kb_test.zag` using Zag's native
# compiler `${ZNC:-./znc}` (daemon-free, `ZAG_NO_ZAGD=1`) and verifies:
#   - Part A (Section 4 — Autonomous Structure Discovery):
#     1. Myhill-Nerode partition refinement quotient collapse & exact period p=16
#     2. Bit-slice independence theorem (16-bit -> 1-bit slice) & minimal grammar
#     3. Jacobian separable coords + dead-coordinate DCE (c2=7) + 16-bit live pack
#     4. Affine self-similarity, logarithmic doubling f^(2k)=f^(k)of^(k), parallel tree
#     5. Exact bit-width inequality solver (Nmax=5552, Barrett safe_max=8587968514)
#     6. Bit-packed coordinate bijection (18 bits, 16-corner roundtrip proof)
#     7. Abelian group cancellation -> verified O(N) rolling window accumulator
#     8. Negative controls: non-assoc `x - acc` & saturating `sat_i8` refused with CEX
#     9. Tamper-evident witness verification (fail-closed)
#   - Part B (Section 5 — Reusable Verified Mathematical KB):
#    10. Complete 8-field `MathDiscovery` ingestion & KB tamper-seal verification
#    11. Compositional Discovery #1: mod deferral + Barrett -> chunked deferred Barrett
#    12. Compositional Discovery #2: affine monoid + tree split -> parallel affine scan
#    13. Compositional Discovery #3: separable DCE + bitpack -> pruned 15-bit bijection
#    14. Negative composition guard (incompatible pairs fail closed)
#    15. O(1) automatic generalization to unseen specs from different programs
#    16. Invalid generalization refusals with stored counterexamples (8587968515,
#        sat_i8 [100,100,-100], non-assoc `a[i]-acc`, SSE2 arch mismatch)
#    17. Daemon-free `ZMK1` serialize/deserialize roundtrip & single-bit tamper rejection
#    18. Deterministic invalidation by hardware arch & assumption
#    19. Bounded growth stress test (100 insertions -> strict cap=64, 36 evictions)
#    20. Exact cost report (`MKB_COST`) & final `wave11-struct-kb pass=27 fail=0`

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

WORK="$(mktemp -d "${TMPDIR:-/tmp}/zag-wave11-struct-kb.XXXXXX")"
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

echo "════ wave11-struct-kb: verifying pure-Zag hygiene & running $ZNC ════"

# Static Pure-Zag checks on Wave 11 files
W11_FILES=(
  "$ROOT/selfhost/freedom_struct_discover.zag"
  "$ROOT/selfhost/freedom_math_kb.zag"
  "$ROOT/tests/freedom_struct_kb_test.zag"
)

for f in "${W11_FILES[@]}"; do
  if [[ ! -f "$f" ]]; then
    fail "missing Wave 11 source file: $f"
    exit 1
  fi
done
ok "all 3 Wave 11 pure-Zag source files present"

# Verify zero forbidden constructs (`~`, `orelse`, `for (`) outside comments
HYGIENE_BAD=0
for f in "${W11_FILES[@]}"; do
  if sed 's|//.*||' "$f" | grep -Eq '~|\borelse\b|\bfor[[:space:]]*\('; then
    fail "forbidden Zag construct (~, orelse, or for-loop) detected in $f"
    HYGIENE_BAD=1
  fi
done
if [[ "$HYGIENE_BAD" -eq 0 ]]; then
  ok "pure-Zag syntax rules verified (no ~, no orelse, no for-loops)"
fi

if [[ ! -x "$ZNC" ]]; then
  echo "XX znc binary not found or not executable: $ZNC" >&2
  exit 1
fi

BIN="$WORK/freedom_struct_kb_test"
TEST_SRC="$ROOT/tests/freedom_struct_kb_test.zag"

"$ZNC" "$TEST_SRC" --no-foreground-cache --no-analyze --no-zagd -o "$BIN"
if [[ -x "$BIN" ]]; then
  ok "compiled tests/freedom_struct_kb_test.zag with $ZNC (daemon-free)"
else
  fail "expected compiled native binary at $BIN"
  exit 1
fi

OUT="$("$BIN")"
printf '%s\n' "$OUT"

# Section 4 assertions
assert_contains "$OUT" "PASS  S4.1 Myhill-Nerode quotient collapse" "Section 4.1: Myhill-Nerode quotient & period p=16"
assert_contains "$OUT" "PASS  S4.2 Bit-slice independence proven" "Section 4.2: Bit-slice independence & minimal grammar"
assert_contains "$OUT" "PASS  S4.3 Jacobian separable coords + dead coord c2=7 DCE" "Section 4.3: Separable coords & DCE"
assert_contains "$OUT" "PASS  S4.4 Affine (a=3,b=7) self-similarity" "Section 4.4: Affine self-similarity & logarithmic doubling"
assert_contains "$OUT" "PASS  S4.5 Exact bit-width inequality solver derives Nmax=5552 & Barrett safe_max=8587968514" "Section 4.5: Deferred-modulus Nmax=5552 & Barrett bound"
assert_contains "$OUT" "PASS  S4.6 Bit-packed coordinate bijection" "Section 4.6: Bit-packed coordinate bijection"
assert_contains "$OUT" "PASS  S4.7 Wrapping i32 window proves group cancellation" "Section 4.7: O(N) rolling group accumulator"
assert_contains "$OUT" "PASS  S4.8 Negative control: non-assoc" "Section 4.8: Non-associative negative control"
assert_contains "$OUT" "PASS  S4.9 Negative control: sat_i8" "Section 4.9: Saturating sat_i8 negative control"
assert_contains "$OUT" "PASS  S4.10 Tampered Section 4 witness digest rejected" "Section 4.10: Section 4 witness tamper rejection"

# Section 5 assertions
assert_contains "$OUT" "PASS  S5.1 All 9 verified 8-field discoveries ingested" "Section 5.1: 8-field MathDiscovery ingestion & seal"
assert_contains "$OUT" "PASS  S5.2 Compositional Discovery #1: mod deferral + Barrett" "Section 5.2: Compositional Discovery #1 (Chunked Barrett)"
assert_contains "$OUT" "PASS  S5.3 Compositional Discovery #2: affine monoid + tree split" "Section 5.3: Compositional Discovery #2 (Parallel Affine Scan)"
assert_contains "$OUT" "PASS  S5.4 Compositional Discovery #3: separable DCE + bitpack" "Section 5.4: Compositional Discovery #3 (Pruned Bitpack)"
assert_contains "$OUT" "PASS  S5.5 Negative composition guard rejects incompatible" "Section 5.5: Negative composition guard"
assert_contains "$OUT" "PASS  S5.6 Unseen telemetry checksum matches composed Chunked Barrett" "Section 5.6: Unseen program reuse (telemetry)"
assert_contains "$OUT" "PASS  S5.7 Unseen financial affine prefix matches composed Parallel Affine Scan" "Section 5.7: Unseen program reuse (financial)"
assert_contains "$OUT" "PASS  S5.8 Guard refuses Barrett generalization at x=8587968515" "Section 5.8: Barrett overflow CEX guard"
assert_contains "$OUT" "PASS  S5.9 Guard refuses sat_i8 rolling window generalization" "Section 5.9: sat_i8 cancellation CEX guard"
assert_contains "$OUT" "PASS  S5.10 Guard refuses tree-split on non-assoc" "Section 5.10: Non-assoc CEX guard"
assert_contains "$OUT" "PASS  S5.11 Hardware arch guard refuses AVX2-only" "Section 5.11: Hardware arch bitmask guard"
assert_contains "$OUT" "PASS  S5.12 ZMK1 daemon-free serialize/deserialize roundtrip" "Section 5.12: ZMK1 serialization roundtrip"
assert_contains "$OUT" "PASS  S5.13 Single-bit flip in ZMK1 wire payload fails closed" "Section 5.13: ZMK1 wire tamper rejection"
assert_contains "$OUT" "PASS  S5.14 In-memory safe_max tamper caught" "Section 5.14: In-memory KB tamper rejection"
assert_contains "$OUT" "PASS  S5.15 Deterministic invalidation by arch" "Section 5.15: Deterministic arch & assumption invalidation"
assert_contains "$OUT" "PASS  S5.16 Stress test (100 insertions): strict cap=64, 36 evictions" "Section 5.16: Bounded growth & utility-LRU eviction"
assert_contains "$OUT" "PASS  S5.17 Exact cost report" "Section 5.17: Exact cost telemetry"
assert_contains "$OUT" "wave11-struct-kb pass=27 fail=0" "Summary line: wave11-struct-kb pass=27 fail=0"

# Parse and verify numeric invariants on MKB_COST line
COST_LINE="$(printf '%s\n' "$OUT" | grep -E '^MKB_COST ' | head -n 1 || true)"
if [[ -z "$COST_LINE" ]]; then
  fail "missing MKB_COST telemetry line"
else
  CAP_V="$(extract_kv "$COST_LINE" "cap")"
  WIRE_V="$(extract_kv "$COST_LINE" "wire_bytes_per_entry")"
  MAXP_V="$(extract_kv "$COST_LINE" "max_probes")"
  EVICT_V="$(extract_kv "$COST_LINE" "stress_evictions")"
  COMP_V="$(extract_kv "$COST_LINE" "compositions")"
  REF_V="$(extract_kv "$COST_LINE" "gen_refusals")"

  if [[ "$CAP_V" == "64" && "$WIRE_V" == "172" && "$EVICT_V" == "36" && "$COMP_V" == "3" && -n "$MAXP_V" && "$MAXP_V" -le 4 && -n "$REF_V" && "$REF_V" -ge 4 ]]; then
    ok "MKB_COST invariants verified (cap=64, wire=172B/entry, max_probes=${MAXP_V}, evictions=36, compositions=3, refusals=${REF_V})"
  else
    fail "MKB_COST invariant violation: $COST_LINE"
  fi
fi

echo "════ wave11-struct-kb harness: $PASS passed, $FAIL failed ════"
[[ "$FAIL" -eq 0 ]]
