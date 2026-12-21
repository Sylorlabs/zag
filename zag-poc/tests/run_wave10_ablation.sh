#!/usr/bin/env bash
# tests/run_wave10_ablation.sh — Wave 11 (Section 2) Unbiased Progressive Knowledge
# Ablation, Exact 7-Category Typed Failure Taxonomy, Exact Barrett Signed-64 Bound,
# Unsound Sampling Rejection Gate, 20-Problem Held-Out Discovery & Real Hardware Benchmark.
#
# Part 1 (Pure Zag Unbiased Ablation & 7-Category Failure Taxonomy Audit):
#   Compiles and executes `tests/freedom_ablation_test.zag` using `${ZNC:-./znc}`
#   and independently validates:
#     0. ZERO predetermined task-specific `if (level <= ...)` shortcuts in
#        `selfhost/freedom_ablation_discover.zag` + `attempted_mask=1048575` (20/20) at L3..L0.
#     1. Exact Barrett signed 64-bit multiplication bound (`8587968514` exact,
#        `8587968515` rejected & overflow proven).
#     2. Unsound observational sampling rejection gate (`ablation_verify_candidate_independent`
#        catches 2 adversarial 16/16-sample-matching impostors: `unsound_sampled_rejected=2`,
#        `deployed=0`).
#     3. Structured self-reporting of remaining/stripped mathematical structures across
#        Levels 3, 2, 1, 0 (`LEVEL_STRUCTURES` lines).
#     4. Exact 7-category typed failure taxonomy (`FAILURE_REASON=...` lines covering ALL 8
#        codes: FAIL_NONE through FAIL_MATHEMATICAL_IMPOSSIBILITY).
#     5. Unbiased 20-problem held-out ablation curve across Levels 3->2->1->0:
#        L3=20/20, L2=20/20 (0 rules), L1=18/20 (2 genuine failed: gf2_crc4_step, morton4),
#        L0=11/20 (9 genuine failed; gray_decode_4bit autonomously derived via G^3!).
#     6. Quotient pruning > 50%, >=3 lemma reuses at L3-L1 and >=2 at L0, valid proof certs.
#
# Part 2 (Real Hardware Timing Benchmark — Tight Loops over Millions of Iterations):
#   Generates ephemeral harnesses ONLY inside `$WORK` (under /tmp, deleted on EXIT;
#   never commits .c/.cpp/.py files inside `zag-poc/`) and benchmarks identical workloads
#   with 100% bit-exact checksum parity across:
#     (a) Naive Zag (`$ZNC --no-freedom`)
#     (b) Zag Discovered (`$ZNC`, Freedom ON)
#     (c) Expert-Written Zag (`$ZNC`, Freedom ON)
#     (d) Expert-Written C++ (`g++ -O3`, when g++ is installed; gracefully noted if absent)
#
# Optional flag:
#   --bench-cpp-only   Run only the real hardware C++ benchmark (for hosts without znc).
#                      Default CI mode fails closed if znc is absent.

set -euo pipefail

BENCH_CPP_ONLY=0
for arg in "$@"; do
  case "$arg" in
    --bench-cpp-only) BENCH_CPP_ONLY=1 ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ZNC="${ZNC:-./znc}"
if [[ "$ZNC" == "./znc" && ! -x "$ZNC" && -x "$ROOT/znc" ]]; then
  ZNC="$ROOT/znc"
fi
ITERS="${WAVE10A_BENCH_ITERS:-10000000}"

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

# ============================================================================
# PART 1: PURE ZAG WAVE 11 UNBIASED ABLATION & FAILURE TAXONOMY SUITE
# ============================================================================

if [[ "$BENCH_CPP_ONLY" -eq 0 ]]; then
  if [[ ! -x "$ZNC" ]]; then
    echo "XX znc binary not found or not executable: $ZNC" >&2
    exit 1
  fi

  echo "════ wave11-unbiased-ablation: testing $ZNC ════"

  BIN="$WORK/freedom_ablation_test"
  TEST_SRC="$ROOT/tests/freedom_ablation_test.zag"
  DISC_SRC="$ROOT/selfhost/freedom_ablation_discover.zag"

  if [[ ! -f "$TEST_SRC" ]]; then
    echo "XX missing test source: $TEST_SRC" >&2
    exit 1
  fi

  if [[ -f "$DISC_SRC" ]]; then
    if grep -En '^[[:space:]]*if[[:space:]]*\([^)]*level[[:space:]]*<=' "$DISC_SRC" >/dev/null; then
      fail "Req 0: found predetermined level-gated shortcut (if (level <= ...)) in $DISC_SRC"
    else
      ok "Req 0: zero predetermined if (level <= ...) shortcuts in selfhost/freedom_ablation_discover.zag"
    fi
  fi

  "$ZNC" "$TEST_SRC" --no-foreground-cache --no-analyze --no-zagd -o "$BIN"
  if [[ -x "$BIN" ]]; then
    ok "compiled tests/freedom_ablation_test.zag with $ZNC"
  else
    fail "expected compiled binary at $BIN"
    exit 1
  fi

  BIN_RC=0
  OUT="$("$BIN" 2>&1)" || BIN_RC=$?
  printf '%s\n' "$OUT"
  if [[ "$BIN_RC" -ne 0 ]]; then
    fail "freedom_ablation_test exited with rc=${BIN_RC}"
    exit 1
  fi

  assert_contains "$OUT" "BARRETT_SIGNED64_BOUND safe_max=8587968514 exact_at_max=1 rejected_at_8587968515=1 overflow_proven=1" \
    "Req 1: Exact Barrett signed-64 safe bound 8587968514 & overflow proof at 8587968515"
  assert_contains "$OUT" "UNSOUND_SAMPLING_GATE observational_16_of_16_impostors=2 unsound_sampled_rejected=2 deployed=0 cx1=8587968515 cx2=42" \
    "Req 2: Unsound observational sampling rejection gate rejects 2 adversarial 16/16 impostors (deployed=0)"
  assert_contains "$OUT" "LEVEL_STRUCTURES level=3 name=Level_3_Full rewrite_table=1 skeletons=1" \
    "Req 3: Level 3 supplied structures manifest reported"
  assert_contains "$OUT" "LEVEL_STRUCTURES level=2 name=Level_2_No_Rewrite_Table rewrite_table=0 skeletons=1" \
    "Req 3: Level 2 supplied structures manifest reported"
  assert_contains "$OUT" "LEVEL_STRUCTURES level=1 name=Level_1_Pure_Operator_Grammar rewrite_table=0 skeletons=0" \
    "Req 3: Level 1 supplied structures manifest reported"
  assert_contains "$OUT" "LEVEL_STRUCTURES level=0 name=Level_0_Minimal_Axioms_Only rewrite_table=0 skeletons=0 mul_euclid=0 multi_shift=0 bv_semantics=1 verifier=1" \
    "Req 3: Level 0 minimal axioms manifest reported"
  assert_contains "$OUT" "FAMILY1_DIVMOD divisors=12 universal_proof=1 add_flag_both=1 l0_d2_coq_derived=1 tamper_rejected=1" \
    "Family 1: constructive Euclidean div/mod over 12 unseen divisors + L0 d=2 COQ proof + tamper rejection"
  assert_contains "$OUT" "sat_add_u8_exhaustive=65536 lemma_promotions=2" \
    "Families 2-4: COQ discovery + exhaustive 65536-pair sat_add_u8 + lemma promotions"
  assert_contains "$OUT" "FAMILIES_ABCD_NEW sat_sub_u8_exhaustive=65536 gf2_crc4_exhaustive=256 morton4_exhaustive=16 gray_decode_l0_g3_derived=1 affine_monoid_l1_coq_derived=1 const_mul_l1_coq_derived=1 const_mul3_l0_coq_derived=1" \
    "Req 4: Unbiased Families A-D & const_mul verified (L1 const_mul/affine & L0 gray_decode G^3 derived!)"
  assert_contains "$OUT" "FAMILY5_REPR" \
    "Family 5: AoS vs SoA vs Bit-Packed representation discovery & bijection proof"

  # Assert ALL 8 typed failure taxonomy categories (0..7) are emitted & distinct
  assert_contains "$OUT" "FAILURE_REASON=FAIL_NONE" \
    "Taxonomy 0: FAILURE_REASON=FAIL_NONE emitted"
  assert_contains "$OUT" "FAILURE_REASON=FAIL_INSUFFICIENT_EXPRESSIVENESS" \
    "Taxonomy 1: FAILURE_REASON=FAIL_INSUFFICIENT_EXPRESSIVENESS emitted"
  assert_contains "$OUT" "FAILURE_REASON=FAIL_MISSING_PRIMITIVE_SEMANTICS" \
    "Taxonomy 2: FAILURE_REASON=FAIL_MISSING_PRIMITIVE_SEMANTICS emitted"
  assert_contains "$OUT" "FAILURE_REASON=FAIL_BUDGET_EXHAUSTION" \
    "Taxonomy 3: FAILURE_REASON=FAIL_BUDGET_EXHAUSTION emitted"
  assert_contains "$OUT" "FAILURE_REASON=FAIL_FAILED_DERIVATION" \
    "Taxonomy 4: FAILURE_REASON=FAIL_FAILED_DERIVATION emitted"
  assert_contains "$OUT" "FAILURE_REASON=FAIL_INVALID_PROOF" \
    "Taxonomy 5: FAILURE_REASON=FAIL_INVALID_PROOF emitted"
  assert_contains "$OUT" "FAILURE_REASON=FAIL_UNSUPPORTED_REPRESENTATION" \
    "Taxonomy 6: FAILURE_REASON=FAIL_UNSUPPORTED_REPRESENTATION emitted"
  assert_contains "$OUT" "FAILURE_REASON=FAIL_MATHEMATICAL_IMPOSSIBILITY" \
    "Taxonomy 7: FAILURE_REASON=FAIL_MATHEMATICAL_IMPOSSIBILITY emitted"
  assert_contains "$OUT" "TAXONOMY_7CAT_ALL_EXERCISED codes=0,1,2,3,4,5,6,7 distinct=1" \
    "Taxonomy summary: all 7 failure categories + FAIL_NONE exercised and verified"

  # Spot-check unbiased per-task status & typed FAILURE_REASON lines
  assert_contains "$OUT" "TASK_STATUS level=1 idx=10 task=const_mul_65521 attempted=1 status=DERIVED FAILURE_REASON=FAIL_NONE" \
    "Unbiased L1: const_mul_65521 genuinely DERIVED by general shift-add-sub COQ"
  assert_contains "$OUT" "TASK_STATUS level=1 idx=19 task=affine_monoid_compose attempted=1 status=DERIVED FAILURE_REASON=FAIL_NONE" \
    "Unbiased L1: affine_monoid_compose genuinely DERIVED by general 5-var COQ"
  assert_contains "$OUT" "TASK_STATUS level=1 idx=13 task=gf2_crc4_step attempted=1 status=NOT_DISCOVERED FAILURE_REASON=FAIL_BUDGET_EXHAUSTION" \
    "Unbiased L1: gf2_crc4_step honest FAIL_BUDGET_EXHAUSTION"
  assert_contains "$OUT" "TASK_STATUS level=1 idx=18 task=morton_part1by1_4bit attempted=1 status=NOT_DISCOVERED FAILURE_REASON=FAIL_INSUFFICIENT_EXPRESSIVENESS" \
    "Unbiased L1: morton_part1by1_4bit honest FAIL_INSUFFICIENT_EXPRESSIVENESS"
  assert_contains "$OUT" "TASK_STATUS level=0 idx=12 task=gray_decode_4bit attempted=1 status=DERIVED FAILURE_REASON=FAIL_NONE" \
    "Unbiased L0: gray_decode_4bit genuinely DERIVED via promoted gray_encode G^3"
  assert_contains "$OUT" "TASK_STATUS level=0 idx=9 task=repr_layout_pack attempted=1 status=NOT_DISCOVERED FAILURE_REASON=FAIL_UNSUPPORTED_REPRESENTATION" \
    "Unbiased L0: repr_layout_pack honest FAIL_UNSUPPORTED_REPRESENTATION"
  assert_contains "$OUT" "TASK_STATUS level=0 idx=10 task=const_mul_65521 attempted=1 status=NOT_DISCOVERED FAILURE_REASON=FAIL_BUDGET_EXHAUSTION" \
    "Unbiased L0: const_mul_65521 honest FAIL_BUDGET_EXHAUSTION after genuine COQ search"
  assert_contains "$OUT" "WAVE11_UNBIASED_ABLATION_PASS problems=20 barrett_bound=8587968514 unsound_gate=ok taxonomy_7cat=ok zero_shortcuts=1 all_assertions=ok" \
    "Zag native 20-problem unbiased test suite exited 0 with all assertions green"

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

    local total="" derived="" failed="" supplied="" unsound="" prune="" verified="" reuses="" att="" certs_ok=""
    total="$(extract_kv "$line" "total")"
    derived="$(extract_kv "$line" "derived")"
    failed="$(extract_kv "$line" "failed")"
    supplied="$(extract_kv "$line" "supplied_rules")"
    unsound="$(extract_kv "$line" "unsound_rejected")"
    prune="$(extract_kv "$line" "quotient_prune_pct")"
    verified="$(extract_kv "$line" "verified")"
    reuses="$(extract_kv "$line" "lemma_reuses")"
    att="$(extract_kv "$line" "attempted_mask")"
    certs_ok="$(extract_kv "$line" "certs_ok")"

    if [[ "$total" == "20" && "$derived" == "$exp_derived" && "$failed" == "$exp_failed" ]]; then
      ok "level=${lvl}: total=20 derived=${derived} failed=${failed} (unbiased 20-problem ablation)"
    else
      fail "level=${lvl}: expected total=20 derived=${exp_derived} failed=${exp_failed}, got total=${total} derived=${derived} failed=${failed}"
    fi

    if [[ "$att" == "1048575" ]]; then
      ok "level=${lvl}: attempted_mask=1048575 (all 20/20 tasks genuinely attempted)"
    else
      fail "level=${lvl}: expected attempted_mask=1048575, got '${att}'"
    fi

    if [[ "$req_zero_rules" == "1" ]]; then
      if [[ "$supplied" == "0" ]]; then
        ok "level=${lvl}: supplied_rules=0 verified"
      else
        fail "level=${lvl}: expected supplied_rules=0, got ${supplied}"
      fi
    fi

    if [[ -n "$unsound" && "$unsound" -ge 2 ]]; then
      ok "level=${lvl}: unsound_rejected=${unsound} (>= 1)"
    else
      fail "level=${lvl}: expected unsound_rejected >= 2, got '${unsound}'"
    fi

    if [[ -n "$prune" && "$prune" -gt 50 ]]; then
      ok "level=${lvl}: quotient_prune_pct=${prune}% (> 50% threshold)"
    else
      fail "level=${lvl}: expected quotient_prune_pct > 50, got '${prune}'"
    fi

    if [[ "$certs_ok" == "1" && -n "$verified" && "$verified" -gt 130000 ]]; then
      ok "level=${lvl}: certs_ok=1 verified=${verified} lemma_reuses=${reuses}"
    else
      fail "level=${lvl}: cert/sample verification failed (certs_ok=${certs_ok} verified=${verified})"
    fi
  }

  check_level 3 20 0 0
  check_level 2 20 0 1
  check_level 1 18 2 1
  check_level 0 11 9 1
fi

# ============================================================================
# PART 2: REAL HARDWARE TIMING BENCHMARK (NAIVE ZAG vs DISCOVERED ZAG vs
#         EXPERT ZAG vs EXPERT C++ g++ -O3) — EPHEMERAL /tmp HARNESSES ONLY!
# ============================================================================

echo ""
echo "════ wave10a-v2-hardware-bench (N=${ITERS} iterations per kernel) ════"

# Emit ephemeral Zag benchmark sources into $WORK (never into zag-poc/)
cat > "$WORK/bench_naive.zag" <<EOF
extern fn _zag_print(s: []u8) void @io;
extern fn _zag_println(s: []u8) void @io;
extern fn _zag_u64_to_str(v: u64) []u8 @alloc;

fn naive_mod_65521(x: i64) i64 {
    return x % 65521;
}

fn naive_avg_floor(a: u64, b: u64) u64 {
    return (a + b) >> (1 as u64);
}

fn naive_abs_i32(a: u64) u64 {
    let m32: u64 = 4294967295 as u64;
    let s32: u64 = 2147483648 as u64;
    if ((a & s32) != (0 as u64)) { return ((0 as u64) - a) & m32; }
    return a & m32;
}

fn naive_signum_i32(a: u64) u64 {
    let m32: u64 = 4294967295 as u64;
    let s32: u64 = 2147483648 as u64;
    let v: u64 = a & m32;
    if (v == (0 as u64)) { return 0 as u64; }
    if ((v & s32) != (0 as u64)) { return m32; }
    return 1 as u64;
}

fn naive_sat_sub_u8(a: u64, b: u64) u64 {
    let a8: u64 = a & (255 as u64);
    let b8: u64 = b & (255 as u64);
    if (a8 >= b8) { return a8 - b8; }
    return 0 as u64;
}

fn naive_gray_enc(a: u64) u64 {
    let out: u64 = 0 as u64;
    let bit: i32 = 0;
    while (bit < 8) {
        let c: u64 = (a >> (bit as u64)) & (1 as u64);
        let h: u64 = 0 as u64;
        if (bit < 7) { h = (a >> ((bit + 1) as u64)) & (1 as u64); }
        if ((c ^ h) != (0 as u64)) { out = out | ((1 as u64) << (bit as u64)); }
        bit = bit + 1;
    }
    return out;
}

fn naive_crc4(a: u64) u64 {
    let v: u64 = a & (255 as u64);
    let bit: i32 = 7;
    while (bit >= 4) {
        if (((v >> (bit as u64)) & (1 as u64)) != (0 as u64)) {
            v = v ^ ((19 as u64) << ((bit - 4) as u64));
        }
        bit = bit - 1;
    }
    return v & (15 as u64);
}

fn main() i32 {
    let n: i64 = ${ITERS};
    let i: i64 = 0;
    let acc_a: u64 = 0 as u64;
    let acc_b: u64 = 0 as u64;
    let st: u64 = 305419896 as u64;
    let m32: u64 = 4294967295 as u64;
    while (i < n) {
        st = ((st * (1664525 as u64)) + (1013904223 as u64)) & m32;
        let x: i64 = (st as i64) + 100000;
        let r: i64 = naive_mod_65521(x);
        acc_a = acc_a + (r as u64);

        let a: u64 = st;
        let b: u64 = ((st >> (11 as u64)) ^ (st << (7 as u64))) & m32;
        let mix: u64 = naive_avg_floor(a, b)
            ^ naive_abs_i32(a)
            ^ naive_signum_i32(b)
            ^ naive_sat_sub_u8(a, b)
            ^ naive_gray_enc(a & (255 as u64))
            ^ naive_crc4(b);
        acc_b = acc_b ^ mix;
        i = i + 1;
    }
    _zag_print("CHECKSUM_A=");
    _zag_print(_zag_u64_to_str(acc_a));
    _zag_print(" CHECKSUM_B=");
    _zag_println(_zag_u64_to_str(acc_b));
    return 0;
}
EOF

cat > "$WORK/bench_discovered.zag" <<EOF
extern fn _zag_print(s: []u8) void @io;
extern fn _zag_println(s: []u8) void @io;
extern fn _zag_u64_to_str(v: u64) []u8 @alloc;

// Exact Wave 10A discovered formulas:
//   - Barrett mod 65521: m=1073987640, shift=46, safe on [0, 8587968514]
//   - avg_floor: ((b ^ a) >> 1) + (b & a)
//   - branchless_abs_i32: a - ((a + a) & (a >>s 31))
//   - signum_i32: (a >>s 31) - slt_mask(0, a)
//   - sat_sub_u8: (a - b) & ult_mask(b, a)
//   - gray_encode (8-bit): a ^ (a >> 1)
//   - gf2_crc4_step: ((x & 15) ^ h ^ (h << 1) ^ b7 ^ (b7 << 1)) & 15
fn disc_mod_65521(x: i64) i64 {
    let q: i64 = (x * 1073987640) >> 46;
    let r: i64 = x - (q * 65521);
    if (r >= 65521) { r = r - 65521; }
    return r;
}

fn disc_avg_floor(a: u64, b: u64) u64 {
    return (((b ^ a) >> (1 as u64)) + (b & a)) & (4294967295 as u64);
}

fn disc_abs_i32(a: u64) u64 {
    let m32: u64 = 4294967295 as u64;
    let mask: u64 = ((0 as u64) - ((a >> (31 as u64)) & (1 as u64))) & m32;
    return (a - (((a + a) & m32) & mask)) & m32;
}

fn disc_signum_i32(a: u64) u64 {
    let m32: u64 = 4294967295 as u64;
    let s32: u64 = 2147483648 as u64;
    let v: u64 = a & m32;
    let ashr: u64 = ((0 as u64) - ((v >> (31 as u64)) & (1 as u64))) & m32;
    let pos: u64 = 0 as u64;
    if (s32 < (v ^ s32)) { pos = m32; }
    return (ashr - pos) & m32;
}

fn disc_sat_sub_u8(a: u64, b: u64) u64 {
    let a8: u64 = a & (255 as u64);
    let b8: u64 = b & (255 as u64);
    let ult: u64 = 0 as u64;
    if (b8 < a8) { ult = 255 as u64; }
    return ((a8 - b8) & (255 as u64)) & ult;
}

fn disc_gray_enc(a: u64) u64 {
    let a8: u64 = a & (255 as u64);
    return a8 ^ (a8 >> (1 as u64));
}

fn disc_crc4(a: u64) u64 {
    let x: u64 = a & (255 as u64);
    let h: u64 = x >> (4 as u64);
    let b7: u64 = x >> (7 as u64);
    return ((x & (15 as u64)) ^ h ^ (h << (1 as u64)) ^ b7 ^ (b7 << (1 as u64))) & (15 as u64);
}

fn main() i32 {
    let n: i64 = ${ITERS};
    let i: i64 = 0;
    let acc_a: u64 = 0 as u64;
    let acc_b: u64 = 0 as u64;
    let st: u64 = 305419896 as u64;
    let m32: u64 = 4294967295 as u64;
    while (i < n) {
        st = ((st * (1664525 as u64)) + (1013904223 as u64)) & m32;
        let x: i64 = (st as i64) + 100000;
        let r: i64 = disc_mod_65521(x);
        acc_a = acc_a + (r as u64);

        let a: u64 = st;
        let b: u64 = ((st >> (11 as u64)) ^ (st << (7 as u64))) & m32;
        let mix: u64 = disc_avg_floor(a, b)
            ^ disc_abs_i32(a)
            ^ disc_signum_i32(b)
            ^ disc_sat_sub_u8(a, b)
            ^ disc_gray_enc(a)
            ^ disc_crc4(b);
        acc_b = acc_b ^ mix;
        i = i + 1;
    }
    _zag_print("CHECKSUM_A=");
    _zag_print(_zag_u64_to_str(acc_a));
    _zag_print(" CHECKSUM_B=");
    _zag_println(_zag_u64_to_str(acc_b));
    return 0;
}
EOF

cat > "$WORK/bench_expert.zag" <<EOF
extern fn _zag_print(s: []u8) void @io;
extern fn _zag_println(s: []u8) void @io;
extern fn _zag_u64_to_str(v: u64) []u8 @alloc;

// Expert hand-tuned inlined Zag baseline (all 7 kernels manually fused in hot loop)
fn main() i32 {
    let n: i64 = ${ITERS};
    let i: i64 = 0;
    let acc_a: u64 = 0 as u64;
    let acc_b: u64 = 0 as u64;
    let st: u64 = 305419896 as u64;
    let m32: u64 = 4294967295 as u64;
    while (i < n) {
        st = ((st * (1664525 as u64)) + (1013904223 as u64)) & m32;
        let x: i64 = (st as i64) + 100000;
        let q: i64 = (x * 1073987640) >> 46;
        let r: i64 = x - (q * 65521);
        let ge: i64 = ((65520 - r) >> 63) & 65521;
        acc_a = acc_a + ((r - ge) as u64);

        let a: u64 = st;
        let b: u64 = ((st >> (11 as u64)) ^ (st << (7 as u64))) & m32;
        let avg: u64 = (a & b) + ((a ^ b) >> (1 as u64));
        let amask: u64 = ((0 as u64) - (a >> (31 as u64))) & m32;
        let abs_v: u64 = ((a ^ amask) - amask) & m32;
        let b_neg: u64 = ((0 as u64) - (b >> (31 as u64))) & m32;
        let b_pos: u64 = ((0 as u64) - (b & m32)) >> (31 as u64);
        let sgn_v: u64 = (b_neg | (b_pos & (1 as u64))) & m32;
        let a8: u64 = a & (255 as u64);
        let b8: u64 = b & (255 as u64);
        let d8: i64 = (a8 as i64) - (b8 as i64);
        let sub_v: u64 = ((d8 & ((0 - 1) ^ (d8 >> 63))) as u64) & (255 as u64);
        let gray_v: u64 = a8 ^ (a8 >> (1 as u64));
        let bh: u64 = b8 >> (4 as u64);
        let b7: u64 = b8 >> (7 as u64);
        let crc_v: u64 = ((b8 & (15 as u64)) ^ bh ^ (bh << (1 as u64)) ^ b7 ^ (b7 << (1 as u64))) & (15 as u64);
        acc_b = acc_b ^ (avg ^ abs_v ^ sgn_v ^ sub_v ^ gray_v ^ crc_v);
        i = i + 1;
    }
    _zag_print("CHECKSUM_A=");
    _zag_print(_zag_u64_to_str(acc_a));
    _zag_print(" CHECKSUM_B=");
    _zag_println(_zag_u64_to_str(acc_b));
    return 0;
}
EOF

# Emit ephemeral C++ expert & naive reference sources into $WORK (never into zag-poc/)
cat > "$WORK/bench_cpp.cpp" <<EOF
#include <cstdint>
#include <cstdio>
#include <cstdlib>

static inline int64_t barrett_mod_65521(int64_t x) {
    int64_t q = (x * 1073987640LL) >> 46;
    int64_t r = x - q * 65521LL;
    if (r >= 65521LL) r -= 65521LL;
    return r;
}

int main() {
    const int64_t n = ${ITERS}LL;
    uint64_t acc_a = 0;
    uint64_t acc_b = 0;
    uint64_t st = 305419896ULL;
    const uint64_t m32 = 0xFFFFFFFFULL;
    for (int64_t i = 0; i < n; ++i) {
        st = ((st * 1664525ULL) + 1013904223ULL) & m32;
        int64_t x = static_cast<int64_t>(st) + 100000LL;
        int64_t r = barrett_mod_65521(x);
        acc_a += static_cast<uint64_t>(r);

        uint32_t a = static_cast<uint32_t>(st);
        uint32_t b = static_cast<uint32_t>(((st >> 11) ^ (st << 7)) & m32);
        uint32_t avg = (a & b) + ((a ^ b) >> 1);
        int32_t sa = static_cast<int32_t>(a);
        uint32_t amask = static_cast<uint32_t>(sa >> 31);
        uint32_t abs_v = (a ^ amask) - amask;
        int32_t sb = static_cast<int32_t>(b);
        uint32_t sgn_v = static_cast<uint32_t>((sb > 0) - (sb < 0));
        uint8_t a8 = static_cast<uint8_t>(a & 0xFFU);
        uint8_t b8 = static_cast<uint8_t>(b & 0xFFU);
        uint32_t sub_v = (a8 >= b8) ? static_cast<uint32_t>(a8 - b8) : 0U;
        uint32_t gray_v = static_cast<uint32_t>(a8 ^ (a8 >> 1));
        uint32_t bh = static_cast<uint32_t>(b8 >> 4);
        uint32_t b7 = static_cast<uint32_t>(b8 >> 7);
        uint32_t crc_v = ((b8 & 15U) ^ bh ^ (bh << 1) ^ b7 ^ (b7 << 1)) & 15U;
        acc_b ^= static_cast<uint64_t>(avg ^ abs_v ^ sgn_v ^ sub_v ^ gray_v ^ crc_v);
    }
    std::printf("CHECKSUM_A=%llu CHECKSUM_B=%llu\n",
                static_cast<unsigned long long>(acc_a),
                static_cast<unsigned long long>(acc_b));
    return 0;
}
EOF

cat > "$WORK/bench_cpp_naive.cpp" <<EOF
#include <cstdint>
#include <cstdio>

__attribute__((noinline)) static int64_t naive_mod_65521(int64_t x, volatile int64_t d) {
    return x % d;
}
__attribute__((noinline)) static uint32_t naive_crc4(uint32_t a) {
    uint32_t v = a & 255U;
    for (int bit = 7; bit >= 4; --bit) {
        if ((v >> bit) & 1U) v ^= (19U << (bit - 4));
    }
    return v & 15U;
}

int main() {
    const int64_t n = ${ITERS}LL;
    volatile int64_t mod_d = 65521LL;
    uint64_t acc_a = 0;
    uint64_t acc_b = 0;
    uint64_t st = 305419896ULL;
    const uint64_t m32 = 0xFFFFFFFFULL;
    for (int64_t i = 0; i < n; ++i) {
        st = ((st * 1664525ULL) + 1013904223ULL) & m32;
        int64_t x = static_cast<int64_t>(st) + 100000LL;
        acc_a += static_cast<uint64_t>(naive_mod_65521(x, mod_d));

        uint32_t a = static_cast<uint32_t>(st);
        uint32_t b = static_cast<uint32_t>(((st >> 11) ^ (st << 7)) & m32);
        uint32_t avg = static_cast<uint32_t>((static_cast<uint64_t>(a) + static_cast<uint64_t>(b)) >> 1);
        uint32_t abs_v = (a & 0x80000000U) ? (0U - a) : a;
        uint32_t sgn_v = (b == 0U) ? 0U : ((b & 0x80000000U) ? 0xFFFFFFFFU : 1U);
        uint8_t a8 = static_cast<uint8_t>(a & 0xFFU);
        uint8_t b8 = static_cast<uint8_t>(b & 0xFFU);
        uint32_t sub_v = (a8 >= b8) ? static_cast<uint32_t>(a8 - b8) : 0U;
        uint32_t gray_v = 0U;
        for (int bit = 0; bit < 8; ++bit) {
            uint32_t c = (a8 >> bit) & 1U;
            uint32_t h = (bit < 7) ? ((a8 >> (bit + 1)) & 1U) : 0U;
            if (c ^ h) gray_v |= (1U << bit);
        }
        uint32_t crc_v = naive_crc4(b8);
        acc_b ^= static_cast<uint64_t>(avg ^ abs_v ^ sgn_v ^ sub_v ^ gray_v ^ crc_v);
    }
    std::printf("CHECKSUM_A=%llu CHECKSUM_B=%llu\n",
                static_cast<unsigned long long>(acc_a),
                static_cast<unsigned long long>(acc_b));
    return 0;
}
EOF

GOLDEN_CHECKSUM=""
BASE_NS=""

run_bench_bin() {
  local label="$1"
  local pred_cyc="$2"
  local bin_path="$3"

  local t0="" t1="" out="" elapsed_ns="" ms="" ns_op="" speedup=""
  t0="$(date +%s%N)"
  out="$("$bin_path")"
  t1="$(date +%s%N)"
  elapsed_ns=$((t1 - t0))
  if [[ "$elapsed_ns" -lt 1 ]]; then elapsed_ns=1; fi

  if [[ -z "$GOLDEN_CHECKSUM" ]]; then
    GOLDEN_CHECKSUM="$out"
  elif [[ "$out" != "$GOLDEN_CHECKSUM" ]]; then
    fail "checksum mismatch for ${label}: got '${out}', expected '${GOLDEN_CHECKSUM}'"
    return
  fi

  if [[ -z "$BASE_NS" ]]; then
    BASE_NS="$elapsed_ns"
  fi

  ms="$(awk -v ns="$elapsed_ns" 'BEGIN { printf "%.2f", ns / 1e6 }')"
  ns_op="$(awk -v ns="$elapsed_ns" -v n="$ITERS" 'BEGIN { printf "%.3f", ns / n }')"
  speedup="$(awk -v b="$BASE_NS" -v e="$elapsed_ns" 'BEGIN { printf "%.2fx", b / e }')"
  printf 'BENCH variant=%-28s pred_cyc=%-5s elapsed_ms=%-8s ns_per_op=%-7s speedup=%-7s %s\n' \
    "$label" "$pred_cyc" "$ms" "$ns_op" "$speedup" "$out"
  ok "bench ${label}: ${ns_op} ns/op (${speedup} vs baseline), bit-exact checksum verified"
}

if [[ "$BENCH_CPP_ONLY" -eq 0 && -x "$ZNC" ]]; then
  "$ZNC" "$WORK/bench_naive.zag" --no-freedom --no-foreground-cache --no-analyze --no-zagd -o "$WORK/bench_naive_zag"
  "$ZNC" "$WORK/bench_discovered.zag" --no-foreground-cache --no-analyze --no-zagd -o "$WORK/bench_disc_zag"
  "$ZNC" "$WORK/bench_expert.zag" --no-foreground-cache --no-analyze --no-zagd -o "$WORK/bench_expert_zag"

  run_bench_bin "zag_naive_no_freedom"   "126" "$WORK/bench_naive_zag"
  run_bench_bin "zag_discovered_freedom" "27"  "$WORK/bench_disc_zag"
  run_bench_bin "zag_expert_freedom"     "25"  "$WORK/bench_expert_zag"
else
  echo "BENCH variant=zag_naive_no_freedom         status=SKIPPED(--bench-cpp-only)"
  echo "BENCH variant=zag_discovered_freedom       status=SKIPPED(--bench-cpp-only)"
  echo "BENCH variant=zag_expert_freedom           status=SKIPPED(--bench-cpp-only)"
fi

if command -v g++ >/dev/null 2>&1; then
  g++ -O0 -std=c++17 "$WORK/bench_cpp_naive.cpp" -o "$WORK/bench_cpp_naive_bin"
  g++ -O3 -std=c++17 "$WORK/bench_cpp.cpp" -o "$WORK/bench_cpp_expert_bin"
  run_bench_bin "cpp_naive_g++_O0"       "126" "$WORK/bench_cpp_naive_bin"
  run_bench_bin "cpp_expert_g++_O3"      "25"  "$WORK/bench_cpp_expert_bin"
else
  echo "BENCH variant=cpp_expert_g++_O3            status=UNMEASURED(g++ not installed on this host)"
  ok "gracefully noted absence of g++ without failing"
fi

echo "════ wave10a-v2-ablation: $PASS passed, $FAIL failed ════"
[[ "$FAIL" -eq 0 ]]
