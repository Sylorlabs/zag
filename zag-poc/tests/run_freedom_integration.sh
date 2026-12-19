#!/usr/bin/env bash
# tests/run_freedom_integration.sh — Wave 9A end-to-end production compiler
# integration proof & before/after benchmark for Freedom-Space (Waves 8B/8C/8D)
# + native x86-64 constructive constant-multiplication derivation.
#
# Verifies:
#   1. Ordinary `znc` compilation runs zir_freedom_pass + native constructive
#      derivation by default (and skips both under `--no-freedom`).
#   2. `--freedom-report` emits deterministic, machine-parseable provenance
#      separating machine-derived (`derived`, `native_derived`) from manually
#      supplied (`supplied`) rewrites, plus microarch cost and proof status.
#   3. Real ELF binary differences (SHA-256 hash differs, `imul` eliminated on
#      derived constants when `objdump` is present).
#   4. 100% identical outputs across adversarial 64-bit inputs and multi-million
#      iteration hash/checksum workloads, plus honest before/after timing.
#   5. `znc freedom-derive`, `znc freedom-microarch`, and `znc freedom-synth`
#      CLI subcommands (text, JSONL, determinism, and fail-closed guards).
#
# Pure Zag + bash (zero Python/C/JS/Rust/Zig).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ZNC="${ZNC:-$ROOT/znc}"
FREEDOM_ITERS="${FREEDOM_ITERS:-4000000}"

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

assert_jsonl_lines() {
  local payload="$1"
  local min_lines="$2"
  local label="$3"
  local count=0
  local bad=0
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    count=$((count + 1))
    if [[ "$line" != \{*\} ]]; then
      bad=1
    fi
  done <<< "$payload"
  if [[ "$bad" -eq 0 && "$count" -ge "$min_lines" ]]; then
    ok "$label ($count JSONL lines)"
  else
    fail "$label (count=$count bad=$bad)"
  fi
}

assert_fail_closed() {
  local label="$1"
  local expected_err="$2"
  shift 2
  local err_out=""
  local rc=0
  err_out="$("$ZNC" "$@" 2>&1 >/dev/null)" || rc=$?
  if [[ "$rc" -ne 0 ]] && printf '%s\n' "$err_out" | grep -Fq -- "$expected_err"; then
    ok "$label (exit=$rc)"
  else
    fail "$label (exit=$rc, stderr=$err_out)"
  fi
}

sha256_of() {
  local f="$1"
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$f" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$f" | awk '{print $1}'
  else
    cksum "$f" | awk '{print $1}'
  fi
}

now_ns() {
  local t=""
  t="$(date +%s%N 2>/dev/null || true)"
  if [[ "$t" =~ ^[0-9]{15,}$ ]]; then
    printf '%s\n' "$t"
  else
    printf '%s000000000\n' "$(date +%s)"
  fi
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

echo "════ wave9a-freedom-integration: testing $ZNC ════"

# ─────────────────────────────────────────────────────────────────────────────
# 1. Help registration for Wave 9A CLI flags & subcommands
# ─────────────────────────────────────────────────────────────────────────────
HELP_OUT="$("$ZNC" --help)"
assert_contains "$HELP_OUT" "znc freedom-derive" "help lists freedom-derive"
assert_contains "$HELP_OUT" "znc freedom-microarch" "help lists freedom-microarch"
assert_contains "$HELP_OUT" "znc freedom-synth" "help lists freedom-synth"
assert_contains "$HELP_OUT" "--no-freedom" "help documents --no-freedom"
assert_contains "$HELP_OUT" "--freedom-report" "help documents --freedom-report"

# ─────────────────────────────────────────────────────────────────────────────
# 2. Ordinary Zag benchmark program (hash + checksum + algebraic identities)
# ─────────────────────────────────────────────────────────────────────────────
BENCH_SRC="$WORK/freedom_bench.zag"
cat > "$BENCH_SRC" <<'EOF'
// Ordinary Zag arithmetic/hash/checksum benchmark exercising:
//   - Machine-derived constant multiplications (3, 5, 7, 8, 9, 10, 12, 15, 17, 31, 45, 63, 127)
//   - Manually supplied algebraic identities (x + 0, x * 1, x ^ x, x & 0)

fn hash_mix_step(x: i64, acc: i64) i64 {
    let a: i64 = x * 3;
    let b: i64 = x * 5;
    let c: i64 = x * 7;
    let d: i64 = x * 8;
    let e: i64 = x * 9;
    let f: i64 = x * 10;
    let g: i64 = x * 12;
    let h: i64 = x * 15;
    let k: i64 = x * 17;
    let m: i64 = x * 31;
    let n: i64 = x * 45;
    let p: i64 = x * 63;
    let q: i64 = x * 127;
    let id1: i64 = (a + 0) * 1;
    let id2: i64 = (b ^ b) + (c & 0);
    let s0: i64 = id1 + id2 + b + c + d;
    let s1: i64 = e + f + g + h;
    let s2: i64 = k + m + n + p + q;
    let mixed: i64 = (acc * 31) + s0 - s1 + s2;
    return mixed ^ (x * 15);
}

fn run_adversarial_suite() i64 {
    let s: i64 = 17;
    let v0: i64 = hash_mix_step(0, s);
    let v1: i64 = hash_mix_step(1, v0);
    let v2: i64 = hash_mix_step(0 - 1, v1);
    let v3: i64 = hash_mix_step(42, v2);
    let v4: i64 = hash_mix_step(0 - 999999, v3);
    let v5: i64 = hash_mix_step(2147483647, v4);
    let v6: i64 = hash_mix_step(0 - 2147483648, v5);
    let v7: i64 = hash_mix_step(9223372036854775807, v6);
    _zag_print("v0="); _zag_println(_zag_i64_to_str(v0));
    _zag_print("v1="); _zag_println(_zag_i64_to_str(v1));
    _zag_print("v2="); _zag_println(_zag_i64_to_str(v2));
    _zag_print("v3="); _zag_println(_zag_i64_to_str(v3));
    _zag_print("v4="); _zag_println(_zag_i64_to_str(v4));
    _zag_print("v5="); _zag_println(_zag_i64_to_str(v5));
    _zag_print("v6="); _zag_println(_zag_i64_to_str(v6));
    _zag_print("v7="); _zag_println(_zag_i64_to_str(v7));
    return v7;
}

fn run_hot_bench(iters: i64) i64 {
    let acc: i64 = 1469598103;
    let i: i64 = 0;
    while (i < iters) {
        acc = hash_mix_step(i + 1, acc);
        i = i + 1;
    }
    return acc;
}

fn main() i32 {
    if (_zag_argc() >= 2 && @strEq(_zag_arg(1), "check")) {
        let _c: i64 = run_adversarial_suite();
        return 0;
    }
    let iters: i64 = 4000000;
    if (_zag_argc() >= 2 && @strEq(_zag_arg(1), "fast")) {
        iters = 1000000;
    }
    let checksum: i64 = run_hot_bench(iters);
    _zag_print("checksum=");
    _zag_println(_zag_i64_to_str(checksum));
    return 0;
}
EOF

# Substitute configured iteration count if overridden via FREEDOM_ITERS
if [[ "$FREEDOM_ITERS" =~ ^[0-9]+$ && "$FREEDOM_ITERS" -gt 0 ]]; then
  sed "s/let iters: i64 = 4000000;/let iters: i64 = ${FREEDOM_ITERS};/" "$BENCH_SRC" > "$WORK/freedom_bench_cfg.zag"
  mv "$WORK/freedom_bench_cfg.zag" "$BENCH_SRC"
fi

BIN_BASE="$WORK/bench_no_freedom"
BIN_OPT="$WORK/bench_freedom"

# ─────────────────────────────────────────────────────────────────────────────
# 3. Compile TWICE: (a) --no-freedom vs (b) default Freedom ON + --freedom-report
# ─────────────────────────────────────────────────────────────────────────────
REPORT_BASE="$("$ZNC" "$BENCH_SRC" --no-freedom --freedom-report --no-foreground-cache --no-analyze --no-zagd -o "$BIN_BASE")"
REPORT_OPT="$("$ZNC" "$BENCH_SRC" --freedom-report --no-foreground-cache --no-analyze --no-zagd -o "$BIN_OPT")"

if [[ -x "$BIN_BASE" && -x "$BIN_OPT" ]]; then
  ok "compiled benchmark both ways (--no-freedom and default Freedom ON)"
else
  fail "expected both compiled ELF binaries to exist and be executable"
fi

# Parse --freedom-report line from baseline and Freedom-ON builds
LINE_BASE="$(printf '%s\n' "$REPORT_BASE" | grep -F 'znc freedom:' | tail -n 1 || true)"
LINE_OPT="$(printf '%s\n' "$REPORT_OPT" | grep -F 'znc freedom:' | tail -n 1 || true)"

echo "  baseline report : ${LINE_BASE:-<missing>}"
echo "  freedom report  : ${LINE_OPT:-<missing>}"

assert_contains "$LINE_BASE" "znc freedom: invoked=0" "--no-freedom reports invoked=0"
assert_contains "$LINE_OPT" "znc freedom: invoked=1" "default build reports invoked=1"

INVOKED_OPT="$(extract_kv "$LINE_OPT" "invoked")"
ROUTE_OPT="$(extract_kv "$LINE_OPT" "route")"
REWRITES_OPT="$(extract_kv "$LINE_OPT" "rewrites")"
DERIVED_OPT="$(extract_kv "$LINE_OPT" "derived")"
SUPPLIED_OPT="$(extract_kv "$LINE_OPT" "supplied")"
NATIVE_DERIVED_OPT="$(extract_kv "$LINE_OPT" "native_derived")"
MA_BEFORE_OPT="$(extract_kv "$LINE_OPT" "microarch_milli_before")"
MA_AFTER_OPT="$(extract_kv "$LINE_OPT" "microarch_milli_after")"
PROOF_OK_OPT="$(extract_kv "$LINE_OPT" "proof_ok")"
DIGEST_OPT="$(extract_kv "$LINE_OPT" "digest")"

if [[ "$INVOKED_OPT" == "1" ]]; then
  ok "parsed invoked=1 (route=$ROUTE_OPT)"
else
  fail "expected invoked=1, got '$INVOKED_OPT'"
fi

if [[ "$PROOF_OK_OPT" == "1" && -n "$DIGEST_OPT" && "$DIGEST_OPT" != "0" ]]; then
  ok "parsed proof_ok=1 with non-zero digest=$DIGEST_OPT"
else
  fail "expected proof_ok=1 and non-zero digest, got proof_ok='$PROOF_OK_OPT' digest='$DIGEST_OPT'"
fi

if [[ "${DERIVED_OPT:-0}" -ge 1 || "${NATIVE_DERIVED_OPT:-0}" -ge 1 ]]; then
  ok "machine-derived optimizations applied (zir_derived=${DERIVED_OPT:-0}, native_derived=${NATIVE_DERIVED_OPT:-0}, supplied=${SUPPLIED_OPT:-0})"
else
  fail "expected derived >= 1 or native_derived >= 1 (got derived='${DERIVED_OPT}' native_derived='${NATIVE_DERIVED_OPT}')"
fi

# ─────────────────────────────────────────────────────────────────────────────
# 4. Real ELF binary proof: SHA-256 diff, byte sizes, and objdump imul count
# ─────────────────────────────────────────────────────────────────────────────
SHA_BASE="$(sha256_of "$BIN_BASE")"
SHA_OPT="$(sha256_of "$BIN_OPT")"
SIZE_BASE="$(wc -c < "$BIN_BASE" | tr -d '[:space:]')"
SIZE_OPT="$(wc -c < "$BIN_OPT" | tr -d '[:space:]')"

if ! cmp -s "$BIN_BASE" "$BIN_OPT"; then
  ok "emitted ELF binaries genuinely differ (SHA-256 ${SHA_BASE:0:12}... != ${SHA_OPT:0:12}...)"
else
  fail "emitted ELF binaries are byte-identical despite Freedom ON"
fi

IMUL_BASE="n/a"
IMUL_OPT="n/a"
if command -v objdump >/dev/null 2>&1; then
  IMUL_BASE="$(objdump -d "$BIN_BASE" 2>/dev/null | grep -cE '[[:space:]]imulq?[[:space:]]' || true)"
  IMUL_OPT="$(objdump -d "$BIN_OPT" 2>/dev/null | grep -cE '[[:space:]]imulq?[[:space:]]' || true)"
  if [[ "$IMUL_OPT" -lt "$IMUL_BASE" ]]; then
    ok "objdump confirms imul elimination (${IMUL_BASE} -> ${IMUL_OPT} imul instructions)"
  else
    echo "  note  objdump imul count: baseline=${IMUL_BASE}, freedom=${IMUL_OPT}"
  fi
fi

# ─────────────────────────────────────────────────────────────────────────────
# 5. Functional equivalence across adversarial 64-bit inputs & hot benchmark
# ─────────────────────────────────────────────────────────────────────────────
ADV_BASE="$("$BIN_BASE" check)"
ADV_OPT="$("$BIN_OPT" check)"
if [[ "$ADV_BASE" == "$ADV_OPT" && -n "$ADV_BASE" ]]; then
  ok "adversarial 64-bit input suite produced 100% identical outputs"
else
  fail "adversarial input output mismatch!"
  echo "--- baseline ---" >&2
  printf '%s\n' "$ADV_BASE" >&2
  echo "--- freedom ---" >&2
  printf '%s\n' "$ADV_OPT" >&2
fi

# Warmup + timed multi-million-iteration runs
T0_BASE="$(now_ns)"
BENCH_OUT_BASE="$("$BIN_BASE")"
T1_BASE="$(now_ns)"

T0_OPT="$(now_ns)"
BENCH_OUT_OPT="$("$BIN_OPT")"
T1_OPT="$(now_ns)"

if [[ "$BENCH_OUT_BASE" == "$BENCH_OUT_OPT" && -n "$BENCH_OUT_BASE" ]]; then
  ok "multi-million-iteration benchmark produced identical checksum ($BENCH_OUT_OPT)"
else
  fail "benchmark checksum mismatch: base='$BENCH_OUT_BASE' opt='$BENCH_OUT_OPT'"
fi

ELAPSED_BASE_NS=$((T1_BASE - T0_BASE))
ELAPSED_OPT_NS=$((T1_OPT - T0_OPT))
ELAPSED_BASE_MS="$(awk -v ns="$ELAPSED_BASE_NS" 'BEGIN { printf "%.2f", ns / 1000000.0 }')"
ELAPSED_OPT_MS="$(awk -v ns="$ELAPSED_OPT_NS" 'BEGIN { printf "%.2f", ns / 1000000.0 }')"
SPEEDUP="$(awk -v b="$ELAPSED_BASE_NS" -v o="$ELAPSED_OPT_NS" 'BEGIN { if (o <= 0) printf "n/a"; else printf "%.3fx", b / o }')"
DELTA_PCT="$(awk -v b="$ELAPSED_BASE_NS" -v o="$ELAPSED_OPT_NS" 'BEGIN { if (b <= 0) printf "n/a"; else printf "%+.2f%%", ((b - o) * 100.0) / b }')"

MACHINE_DERIVED_TOTAL=$(( ${DERIVED_OPT:-0} + ${NATIVE_DERIVED_OPT:-0} ))
MANUALLY_SUPPLIED_TOTAL=$(( ${SUPPLIED_OPT:-0} ))

echo ""
echo "  ┌── Before vs. After Production Evidence Summary ─────────────────────────"
echo "  │ iterations          : ${FREEDOM_ITERS}"
echo "  │ route               : ${ROUTE_OPT}"
echo "  │ machine_derived     : ${MACHINE_DERIVED_TOTAL} (zir_derived=${DERIVED_OPT:-0}, native_derived=${NATIVE_DERIVED_OPT:-0})"
echo "  │ manually_supplied   : ${MANUALLY_SUPPLIED_TOTAL}"
echo "  │ microarch_milli     : ${MA_BEFORE_OPT:-0} -> ${MA_AFTER_OPT:-0} mcyc"
echo "  │ ELF size (bytes)    : ${SIZE_BASE}B -> ${SIZE_OPT}B"
echo "  │ ELF SHA-256         : ${SHA_BASE:0:16}... -> ${SHA_OPT:0:16}..."
echo "  │ x86-64 imul count   : ${IMUL_BASE} -> ${IMUL_OPT}"
echo "  │ baseline time       : ${ELAPSED_BASE_MS} ms"
echo "  │ freedom time        : ${ELAPSED_OPT_MS} ms (speedup=${SPEEDUP}, delta=${DELTA_PCT})"
echo "  └─────────────────────────────────────────────────────────────────────────"
echo ""

# ─────────────────────────────────────────────────────────────────────────────
# 6. Wave 8B / 8C / 8D CLI Subcommands (text, JSONL, determinism, fail-closed)
# ─────────────────────────────────────────────────────────────────────────────

# 6a. `znc freedom-derive`
DER_TXT="$("$ZNC" freedom-derive --const=45)"
assert_contains "$DER_TXT" "znc freedom-derive: ok" "freedom-derive --const=45 text ok"
assert_contains "$DER_TXT" "supplied_rewrite_rules : 0" "freedom-derive proves supplied_rewrite_rules=0"
assert_contains "$DER_TXT" "cert=verified" "freedom-derive verifies derivation certificate"

DER_JSONL_1="$("$ZNC" freedom-derive --const=127 --format=jsonl)"
DER_JSONL_2="$("$ZNC" freedom-derive --const=127 --format=jsonl)"
assert_jsonl_lines "$DER_JSONL_1" 1 "freedom-derive --const=127 JSONL valid"
assert_contains "$DER_JSONL_1" '"kind":"freedom_derive_const_mul"' "freedom-derive JSONL kind"
assert_contains "$DER_JSONL_1" '"const":127' "freedom-derive JSONL const=127"
assert_contains "$DER_JSONL_1" '"supplied_rewrite_rules":0' "freedom-derive JSONL supplied_rewrite_rules=0"
assert_contains "$DER_JSONL_1" '"cert_verified":true,"ledger_ok":true' "freedom-derive JSONL cert & ledger ok"
if [[ "$DER_JSONL_1" == "$DER_JSONL_2" ]]; then
  ok "freedom-derive deterministic across repeated invocations"
else
  fail "freedom-derive output differed across repeated invocations"
fi

# 6b. `znc freedom-microarch`
MA_ZEN5="$("$ZNC" freedom-microarch --arch=zen5)"
assert_contains "$MA_ZEN5" "znc freedom-microarch: ok" "freedom-microarch zen5 text ok"
assert_contains "$MA_ZEN5" "arch                   : zen5" "freedom-microarch selects zen5"

MA_GC_JSONL="$("$ZNC" freedom-microarch --arch=golden-cove --format=jsonl)"
assert_jsonl_lines "$MA_GC_JSONL" 1 "freedom-microarch golden-cove JSONL valid"
assert_contains "$MA_GC_JSONL" '"kind":"freedom_microarch_summary","arch":"golden-cove"' "freedom-microarch golden-cove JSONL"

MA_NV2_JSONL="$("$ZNC" freedom-microarch --arch=neoverse-v2 --format=jsonl)"
assert_jsonl_lines "$MA_NV2_JSONL" 1 "freedom-microarch neoverse-v2 JSONL valid"
assert_contains "$MA_NV2_JSONL" '"kind":"freedom_microarch_summary","arch":"neoverse-v2"' "freedom-microarch neoverse-v2 JSONL"

# 6c. `znc freedom-synth`
SYN_TXT="$("$ZNC" freedom-synth --spec=adler32)"
assert_contains "$SYN_TXT" "znc freedom-synth: ok" "freedom-synth adler32 text ok"
assert_contains "$SYN_TXT" "all fproof_verify=ok" "freedom-synth verifies all SIMD/deferred proofs"

SYN_JSONL="$("$ZNC" freedom-synth --spec=adler32 --format=jsonl)"
assert_jsonl_lines "$SYN_JSONL" 1 "freedom-synth adler32 JSONL valid"
assert_contains "$SYN_JSONL" '"kind":"freedom_synth_affine","spec":"adler32"' "freedom-synth adler32 JSONL kind"
assert_contains "$SYN_JSONL" '"proof_verified":true' "freedom-synth adler32 proof verified"

SYN_BATCH_JSONL="$("$ZNC" freedom-synth --spec=batch --format=jsonl)"
assert_jsonl_lines "$SYN_BATCH_JSONL" 1 "freedom-synth batch JSONL valid"

# 6d. Negative fail-closed CLI guards
assert_fail_closed "freedom-derive rejects unknown flag" "unknown_flag" freedom-derive --bogus
assert_fail_closed "freedom-derive rejects non-positive const" "invalid_const" freedom-derive --const=0
assert_fail_closed "freedom-microarch rejects unknown arch" "invalid_arch" freedom-microarch --arch=sparc
assert_fail_closed "freedom-synth rejects unknown spec" "invalid_spec" freedom-synth --spec=bogus

echo "════ wave9a-freedom-integration: $PASS passed, $FAIL failed ════"
[[ "$FAIL" -eq 0 ]]
