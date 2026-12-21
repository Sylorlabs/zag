#!/usr/bin/env bash
# Wave 9D Category 9 executable verification map integrity gate (pure bash).
#
# Enforces two invariants fail-closed:
#   1. Positive checks against the live tree:
#      - tests/run_v2_release_gate.sh parses cleanly (bash -n), keeps
#        unsupported() wired to fail_case, and exits with [ "$fail" -eq 0 ].
#      - Every script invoked by a run_gate line exists and passes bash -n.
#      - All 14 Wave 1-4 / Wave 9D executable gates are wired via run_gate.
#      - docs/V2_SUPPORT_MATRIX.generated.md matches generate_v2_support_matrix.sh
#        byte-for-byte with exact row-count parity (no dropped run_gate or
#        unsupported lines).
#      - docs/V2_NINE_CATEGORY_CONVERGENCE.md maps every unsupported category
#        and every Wave 1-4 gate script, states the Founder Rule #5 non-weakening
#        boundary, and makes no false v2 release or virtual-CI hardware claims.
#   2. Adversarial negative self-tests in an isolated temporary directory:
#      proves the validator fails closed on missing gate scripts, weakened
#      unsupported(), stale/tampered support matrices, malformed unsupported
#      lines, and incomplete or overclaiming convergence docs.
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT="$PWD"

tmp=$(mktemp -d "${TMPDIR:-/tmp}/zag-v2-docs-map-gate.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

pass=0
fail=0
ok()  { echo "  ok  $1"; pass=$((pass + 1)); }
bad() { echo "  XX  $1"; fail=$((fail + 1)); }

REQUIRED_WAVE_SCRIPTS=(
  "tests/run_v2_provenance_foundation.sh"
  "tests/run_v2_debug_allocator.sh"
  "tests/run_v2_mmio_contract.sh"
  "tests/run_v2_concurrency_litmus.sh"
  "tests/run_v2_cabi_bidirectional.sh"
  "tests/run_simd_cmp_minmax.sh"
  "tests/run_v2_vector_widening.sh"
  "tests/run_v2_gpu_launch_contract.sh"
  "tests/run_v2_sanitizer_hardening.sh"
  "tests/run_v2_arm64_parity.sh"
  "tests/run_v2_peephole_regalloc_perf.sh"
  "tests/run_v2_fuzz_differential.sh"
  "tests/run_v2_docs_map_gate.sh"
)

# validate_map <root_dir> [skip_script_syntax_check]
# Returns 0 only when every map, script, matrix, and honesty invariant holds.
validate_map() {
  local dir=$1
  local skip_syntax=${2:-0}
  local gate="$dir/tests/run_v2_release_gate.sh"
  local gen="$dir/tests/generate_v2_support_matrix.sh"
  local matrix="$dir/docs/V2_SUPPORT_MATRIX.generated.md"
  local conv="$dir/docs/V2_NINE_CATEGORY_CONVERGENCE.md"

  [ -f "$gate" ] || { echo "missing $gate"; return 1; }
  [ -f "$gen" ] || { echo "missing $gen"; return 1; }
  [ -f "$matrix" ] || { echo "missing $matrix"; return 1; }
  [ -f "$conv" ] || { echo "missing $conv"; return 1; }

  # 1. Release gate syntax and fail-closed plumbing.
  bash -n "$gate" || { echo "bash -n failed for $gate"; return 1; }
  awk '
    /^unsupported\(\)/ { in_fn = 1 }
    in_fn && /fail_case/ { saw_fail = 1 }
    in_fn && /pass_case/ { saw_pass = 1 }
    in_fn && /^\}/ { in_fn = 0 }
    END { exit !(saw_fail && !saw_pass) }
  ' "$gate" || { echo "unsupported() is not wired exclusively to fail_case"; return 1; }

  grep -Fq '[ "$fail" -eq 0 ]' "$gate" || {
    echo "release gate missing fail-closed exit guard [ \"\$fail\" -eq 0 ]"
    return 1
  }

  # 2. Every script referenced by run_gate exists and passes bash -n.
  local script_rel
  while IFS= read -r script_rel; do
    [ -n "$script_rel" ] || continue
    local clean_rel="${script_rel#./}"
    if [ ! -f "$dir/$clean_rel" ]; then
      echo "run_gate references missing script: $clean_rel"
      return 1
    fi
    if [ "$skip_syntax" -eq 0 ]; then
      bash -n "$dir/$clean_rel" || { echo "bash -n failed for $clean_rel"; return 1; }
    fi
  done < <(
    grep -E '^run_gate "' "$gate" |
      grep -Eo '(\./bootstrap\.sh|tests/[A-Za-z0-9_.-]+\.sh)' |
      sort -u
  )

  # 3. All required Wave 1-4 / Wave 9D executable gates must be wired via run_gate.
  local req
  for req in "${REQUIRED_WAVE_SCRIPTS[@]}"; do
    if ! grep -Eq "^run_gate \".*${req}" "$gate"; then
      echo "missing required Wave 1-4/9D run_gate entry for $req"
      return 1
    fi
  done
  if ! grep -Eq '^run_gate ".*env ZAG_SIMD_TARGET=arm64 bash tests/run_simd_cmp_minmax\.sh' "$gate"; then
    echo "missing required ARM64 NEON run_gate entry for tests/run_simd_cmp_minmax.sh"
    return 1
  fi

  # 4. Support matrix parity: exact byte diff AND exact row-count parity.
  local rendered="$tmp/rendered_matrix.md"
  (cd "$dir" && bash tests/generate_v2_support_matrix.sh) >"$rendered"
  if ! diff -u "$matrix" "$rendered" >/dev/null 2>&1; then
    echo "V2_SUPPORT_MATRIX.generated.md differs from generate_v2_support_matrix.sh output"
    return 1
  fi

  local rg_count unsup_count expected_rows actual_rows
  rg_count=$(grep -Ec '^run_gate "' "$gate" || true)
  unsup_count=$(grep -Ec '^unsupported "' "$gate" || true)
  expected_rows=$((rg_count + unsup_count))
  actual_rows=$(awk 'NR > 4 && /^\| / { c++ } END { print c + 0 }' "$matrix")
  if [ "$expected_rows" -ne "$actual_rows" ]; then
    echo "matrix row-count mismatch: expected $expected_rows (run_gate=$rg_count + unsupported=$unsup_count), got $actual_rows"
    return 1
  fi

  # Verify no unsupported line failed to render its exact category name.
  local cat_name
  while IFS= read -r cat_name; do
    [ -n "$cat_name" ] || continue
    if ! grep -Fq "| $cat_name | REQUIRED FAILURE: UNSUPPORTED — " "$matrix"; then
      echo "unsupported category missing or malformed in generated matrix: $cat_name"
      return 1
    fi
  done < <(sed -n 's/^unsupported "\([^"]*\)".*/\1/p' "$gate")

  # 5. Nine-category convergence document completeness and honesty boundary.
  if [ "$unsup_count" -gt 0 ]; then
    while IFS= read -r cat_name; do
      [ -n "$cat_name" ] || continue
      if ! grep -Fq "$cat_name" "$conv"; then
        echo "V2_NINE_CATEGORY_CONVERGENCE.md missing category: $cat_name"
        return 1
      fi
    done < <(sed -n 's/^unsupported "\([^"]*\)".*/\1/p' "$gate")

    for req in "${REQUIRED_WAVE_SCRIPTS[@]}"; do
      if ! grep -Fq "$req" "$conv"; then
        echo "V2_NINE_CATEGORY_CONVERGENCE.md missing script reference: $req"
        return 1
      fi
    done

    if ! grep -Fq "Founder Rule #5" "$conv"; then
      echo "V2_NINE_CATEGORY_CONVERGENCE.md missing Founder Rule #5 non-weakening statement"
      return 1
    fi

    if grep -Eiq 'v2 is release-ready|release-positive v2|physical gpu certified on ci|physical mmio hardware certified on ci|all nine categories pass with fail=0' "$conv"; then
      echo "V2_NINE_CATEGORY_CONVERGENCE.md contains forbidden overclaim while unsupported gates remain ($unsup_count)"
      return 1
    fi
  fi

  return 0
}

echo "── Wave 9D Category 9: v2 verification map integrity gate ──"

# ── Positive verification against the live workspace ─────────────────────────
live_rg_count=$(grep -Ec '^run_gate "' "$ROOT/tests/run_v2_release_gate.sh" || true)
live_unsup_count=$(grep -Ec '^unsupported "' "$ROOT/tests/run_v2_release_gate.sh" || true)
if validate_map "$ROOT" 0 >"$tmp/pos.log" 2>&1; then
  ok "live release gate ($live_rg_count run_gate + $live_unsup_count fail-closed unsupported), generated support matrix, and 9-category convergence map are synchronized"
else
  bad "live verification map validation failed"
  cat "$tmp/pos.log"
fi

# Helper to build an isolated mock root for adversarial negative self-tests.
make_mock_root() {
  local name=$1
  local dest="$tmp/$name"
  mkdir -p "$dest/tests" "$dest/docs"
  cp "$ROOT/tests/run_v2_release_gate.sh" "$dest/tests/run_v2_release_gate.sh"
  cp "$ROOT/tests/generate_v2_support_matrix.sh" "$dest/tests/generate_v2_support_matrix.sh"
  cp "$ROOT/docs/V2_SUPPORT_MATRIX.generated.md" "$dest/docs/V2_SUPPORT_MATRIX.generated.md"
  cp "$ROOT/docs/V2_NINE_CATEGORY_CONVERGENCE.md" "$dest/docs/V2_NINE_CATEGORY_CONVERGENCE.md"
  # Create lightweight stub scripts for referenced gate paths so negative tests
  # isolate exactly one injected fault at a time.
  local script_rel
  while IFS= read -r script_rel; do
    [ -n "$script_rel" ] || continue
    local clean_rel="${script_rel#./}"
    mkdir -p "$dest/$(dirname "$clean_rel")"
    if [ ! -e "$dest/$clean_rel" ]; then
      printf '#!/usr/bin/env bash\nexit 0\n' >"$dest/$clean_rel"
    fi
  done < <(
    grep -E '^run_gate "' "$dest/tests/run_v2_release_gate.sh" |
      grep -Eo '(\./bootstrap\.sh|tests/[A-Za-z0-9_.-]+\.sh)' |
      sort -u
  )
}

expect_reject() {
  local name=$1
  local label=$2
  local needle=$3
  if validate_map "$tmp/$name" 1 >"$tmp/$name.log" 2>&1; then
    bad "adversarial negative '$label' unexpectedly passed"
  elif grep -Fq "$needle" "$tmp/$name.log"; then
    ok "adversarial negative rejected fail-closed: $label"
  else
    bad "adversarial negative '$label' failed with unexpected reason: $(cat "$tmp/$name.log")"
  fi
}

# ── Adversarial Negative 1: Missing script referenced by run_gate ────────────
make_mock_root neg_missing_script
rm -f "$tmp/neg_missing_script/tests/run_v2_debug_allocator.sh"
expect_reject neg_missing_script \
  "missing script referenced by run_gate" \
  "run_gate references missing script: tests/run_v2_debug_allocator.sh"

# ── Adversarial Negative 2: Weakened unsupported() calling pass_case ─────────
make_mock_root neg_weakened_unsupported
sed 's/fail_case "\$1 — UNSUPPORTED: \$2"/pass_case "$1 — UNSUPPORTED: $2"/' \
  "$tmp/neg_weakened_unsupported/tests/run_v2_release_gate.sh" \
  >"$tmp/neg_weakened_unsupported/tests/run_v2_release_gate.sh.new"
mv "$tmp/neg_weakened_unsupported/tests/run_v2_release_gate.sh.new" \
  "$tmp/neg_weakened_unsupported/tests/run_v2_release_gate.sh"
expect_reject neg_weakened_unsupported \
  "unsupported() weakened to pass_case" \
  "unsupported() is not wired exclusively to fail_case"

# ── Adversarial Negative 3: Tampered support matrix omitting an unsupported ──
make_mock_root neg_stale_matrix
grep -v '| physical GPU execution |' "$tmp/neg_stale_matrix/docs/V2_SUPPORT_MATRIX.generated.md" \
  >"$tmp/neg_stale_matrix/docs/V2_SUPPORT_MATRIX.generated.md.new"
mv "$tmp/neg_stale_matrix/docs/V2_SUPPORT_MATRIX.generated.md.new" \
  "$tmp/neg_stale_matrix/docs/V2_SUPPORT_MATRIX.generated.md"
expect_reject neg_stale_matrix \
  "tampered support matrix deleting an unsupported row" \
  "V2_SUPPORT_MATRIX.generated.md differs"

# ── Adversarial Negative 4: Malformed unsupported line dropped by sed ────────
make_mock_root neg_malformed_unsup
sed 's/^unsupported "sanitizers" ".*"/unsupported "sanitizers" unquoted_reason/' \
  "$tmp/neg_malformed_unsup/tests/run_v2_release_gate.sh" \
  >"$tmp/neg_malformed_unsup/tests/run_v2_release_gate.sh.new"
mv "$tmp/neg_malformed_unsup/tests/run_v2_release_gate.sh.new" \
  "$tmp/neg_malformed_unsup/tests/run_v2_release_gate.sh"
(cd "$tmp/neg_malformed_unsup" && bash tests/generate_v2_support_matrix.sh) \
  >"$tmp/neg_malformed_unsup/docs/V2_SUPPORT_MATRIX.generated.md"
expect_reject neg_malformed_unsup \
  "malformed unsupported line silently dropped by matrix generator" \
  "matrix row-count mismatch"

# ── Adversarial Negative 5: Convergence doc falsely claiming v2 release-ready ─
make_mock_root neg_overclaim_doc
printf '\nVerdict: v2 is release-ready and physical GPU certified on CI.\n' \
  >>"$tmp/neg_overclaim_doc/docs/V2_NINE_CATEGORY_CONVERGENCE.md"
expect_reject neg_overclaim_doc \
  "convergence doc overclaiming v2 release readiness while unsupported gates remain" \
  "contains forbidden overclaim"

# ── Adversarial Negative 6: Convergence doc missing a required category ──────
make_mock_root neg_missing_cat
grep -v 'volatile/MMIO' "$tmp/neg_missing_cat/docs/V2_NINE_CATEGORY_CONVERGENCE.md" \
  >"$tmp/neg_missing_cat/docs/V2_NINE_CATEGORY_CONVERGENCE.md.new"
mv "$tmp/neg_missing_cat/docs/V2_NINE_CATEGORY_CONVERGENCE.md.new" \
  "$tmp/neg_missing_cat/docs/V2_NINE_CATEGORY_CONVERGENCE.md"
expect_reject neg_missing_cat \
  "convergence doc omitting an unsupported category" \
  "V2_NINE_CATEGORY_CONVERGENCE.md missing category: volatile/MMIO"

echo "════ v2-docs-map-gate pass=$pass fail=$fail ════"
[ "$fail" -eq 0 ]
