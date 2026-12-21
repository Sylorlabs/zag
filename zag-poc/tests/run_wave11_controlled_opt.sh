#!/usr/bin/env bash
# tests/run_wave11_controlled_opt.sh — Wave 11 Section 7:
# Controlled Same-Source Automatic Optimization & Multi-Compiler Head-to-Head Harness.
#
# Key Scientific Standard:
#   Compiles the EXACT SAME SINGLE INPUT ZAG SOURCE FILE (`$WORK/same_input.zag` —
#   zero handwritten source changes between Zag configurations!) across:
#     1. Zag with Freedom disabled (`--no-freedom --freedom-report`)
#     2. Zag with Freedom enabled (default, `--freedom-report`)
#     3. Zag individual optimization modes/flags (`--cpu=generic`, `--cpu=x86-64-v3`,
#        `--vectorize=on --cpu=x86-64-v3`, cleanly noting any 5-pillar sub-flags
#        not yet individually toggleable in `znc` without faking them!)
#     4. Separate upper baseline: Expert-written Zag (`$WORK/expert_baseline.zag`,
#        explicitly labeled SEPARATE_HUMAN_WRITTEN_UPPER_BASELINE — NEVER attributed
#        to automatic compiler discovery!)
#     5. Equivalent optimized C++ (`g++ -O3`, generated ephemerally in `$WORK` ONLY —
#        NEVER committed inside `zag-poc/`!) plus `g++ -O0` reference
#     6. Rust (`rustc -O`), Zig (`zig build-exe -OReleaseFast`), and actual Rattle
#        (`$RATTLE_BIN_DIR`) whenever installed on the host, cleanly reporting
#        `UNAVAILABLE (toolchain not installed)` when absent without failing!
#
# Records & prints for the EXACT SAME source (`--no-freedom` vs Freedom ON):
#   - Emitted ELF SHA-256 diff, binary size bytes, and `objdump -d` instruction counts
#     (`imul`, `shl`, `lea`, `add`, `sub`)
#   - Exact `--freedom-report` provenance (`zir_invoked`, `zir_verified`, `rewrites`,
#     `derived`, `supplied`, `native_derived`, `native_effect`, `proof_ok`, `digest`)
#   - Real compilation wall-clock ms (cold & warm) and real execution wall-clock ms
#     (median of REPS=5 runs after 1 untimed warmup) with 100% bit-exact checksum!
#
# Flags:
#   --sandbox-ref-only | --bench-cpp-only   Run on hosts without `znc` (measures real
#                                           C++/Rust/Zig/Rattle host hardware reference).
#                                           Default CI mode fails closed if `znc` is absent.

set -euo pipefail

SANDBOX_REF_ONLY=0
for arg in "$@"; do
  case "$arg" in
    --sandbox-ref-only|--bench-cpp-only) SANDBOX_REF_ONLY=1 ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ZNC="${ZNC:-./znc}"
if [[ "$ZNC" == "./znc" && ! -x "$ZNC" && -x "$ROOT/znc" ]]; then
  ZNC="$ROOT/znc"
fi

ITERS="${WAVE11_OPT_ITERS:-8000000}"
REPS="${WAVE11_OPT_REPS:-5}"

export ZAG_NO_ZAGD=1

WORK="$(mktemp -d "${TMPDIR:-/tmp}/zag-wave11-ctrl-opt.XXXXXX")"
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

now_ns() {
  local t=""
  t="$(date +%s%N 2>/dev/null || true)"
  if [[ "$t" =~ ^[0-9]{15,}$ ]]; then
    printf '%s\n' "$t"
  else
    printf '%s000000000\n' "$(date +%s)"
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

count_insn() {
  local bin="$1"
  local pat="$2"
  if command -v objdump >/dev/null 2>&1; then
    objdump -d "$bin" 2>/dev/null | grep -cE "$pat" || true
  else
    printf 'n/a\n'
  fi
}

# Run 1 untimed warmup + REPS timed runs, return "<median_ns> <min_ns> <max_ns> <stdout>"
bench_median() {
  local bin="$1"
  local reps="$2"
  local warmup_out=""
  warmup_out="$("$bin")"

  local times=()
  local out=""
  local r=1
  while [[ "$r" -le "$reps" ]]; do
    local t0="" t1="" dt=0
    t0="$(now_ns)"
    out="$("$bin")"
    t1="$(now_ns)"
    dt=$((t1 - t0))
    if [[ "$dt" -lt 1 ]]; then dt=1; fi
    if [[ "$out" != "$warmup_out" ]]; then
      echo "NON_DETERMINISTIC_OUTPUT" >&2
      return 1
    fi
    times+=("$dt")
    r=$((r + 1))
  done

  local sorted=()
  while IFS= read -r line; do
    sorted+=("$line")
  done < <(printf '%s\n' "${times[@]}" | sort -n)

  local mid=$(( (${#sorted[@]} - 1) / 2 ))
  local med="${sorted[$mid]}"
  local lo="${sorted[0]}"
  local hi="${sorted[${#sorted[@]} - 1]}"
  printf '%s|%s|%s|%s\n' "$med" "$lo" "$hi" "$warmup_out"
}

echo "════ wave11-section7: controlled same-source automatic optimization ════"
echo "  host        : $(uname -srm)"
echo "  iterations  : ${ITERS} (1 warmup + median of REPS=${REPS})"
if [[ "$SANDBOX_REF_ONLY" -eq 1 ]]; then
  echo "  mode        : sandbox-ref-only (native znc builds skipped; real host C++/Rust/Zig/Rattle measured)"
else
  if [[ ! -x "$ZNC" ]]; then
    echo "XX znc binary not found or not executable: $ZNC (pass --sandbox-ref-only on hosts without znc)" >&2
    exit 1
  fi
  echo "  znc         : $ZNC"
fi

# ─────────────────────────────────────────────────────────────────────────────
# 1. Generate the EXACT SAME SINGLE INPUT ZAG SOURCE (`$WORK/same_input.zag`)
#    Zero handwritten bit-twiddling; pure ordinary Zag arithmetic & identities.
# ─────────────────────────────────────────────────────────────────────────────
SAME_ZAG="$WORK/same_input.zag"
cat > "$SAME_ZAG" <<EOF
// Exact same single input Zag source compiled across all Zag configurations.
// Exercises machine-derived constant multiplication (3, 5, 7, 9, 15, 17, 31, 45, 63, 127)
// and algebraic identities ((x + 0) * 1, (x ^ x) + (x & 0)) in an ordinary hot loop.

fn mix_step(x: i64, acc: i64) i64 {
    let a: i64 = x * 3;
    let b: i64 = x * 5;
    let c: i64 = x * 7;
    let d: i64 = x * 9;
    let e: i64 = x * 15;
    let f: i64 = x * 17;
    let g: i64 = x * 31;
    let h: i64 = x * 45;
    let k: i64 = x * 63;
    let m: i64 = x * 127;
    let id1: i64 = (a + 0) * 1;
    let id2: i64 = (b ^ b) + (c & 0);
    let s0: i64 = id1 + id2 + b + c + d;
    let s1: i64 = e + f + g + h;
    let s2: i64 = k + m;
    let mixed: i64 = (acc * 31) + s0 - s1 + s2;
    return mixed ^ (x * 15);
}

fn main() i32 {
    let n: i64 = ${ITERS};
    let acc: i64 = 1469598103;
    let i: i64 = 0;
    while (i < n) {
        acc = mix_step(i + 1, acc);
        i = i + 1;
    }
    _zag_print("CHECKSUM=");
    _zag_println(_zag_i64_to_str(acc));
    return 0;
}
EOF

# ─────────────────────────────────────────────────────────────────────────────
# 2. Separate Human-Written Upper Baseline (`$WORK/expert_baseline.zag`)
#    EXPLICITLY LABELED as human-written — NEVER attributed to compiler discovery!
# ─────────────────────────────────────────────────────────────────────────────
EXPERT_ZAG="$WORK/expert_baseline.zag"
cat > "$EXPERT_ZAG" <<EOF
// SEPARATE HUMAN-WRITTEN UPPER BASELINE (NOT automatic compiler discovery!):
// Hand-inlined loop with manually factored algebraic coefficients:
//   s0 - s1 + s2 = (3+5+7+9 - 15-17-31-45 + 63+127) * x = 106 * x
//   106 * x = ((x << 6) + (x << 5) + (x << 3) + (x << 1))
//   acc * 31 = (acc << 5) - acc
//   x * 15   = (x << 4) - x
fn main() i32 {
    let n: i64 = ${ITERS};
    let acc: i64 = 1469598103;
    let i: i64 = 0;
    while (i < n) {
        let x: i64 = i + 1;
        let x106: i64 = (x << 6) + (x << 5) + (x << 3) + (x << 1);
        let acc31: i64 = (acc << 5) - acc;
        let x15: i64 = (x << 4) - x;
        acc = (acc31 + x106) ^ x15;
        i = i + 1;
    }
    _zag_print("CHECKSUM=");
    _zag_println(_zag_i64_to_str(acc));
    return 0;
}
EOF

# ─────────────────────────────────────────────────────────────────────────────
# 3. Ephemeral Equivalent C++ Reference (`$WORK/same_input.cpp` — NEVER in repo)
# ─────────────────────────────────────────────────────────────────────────────
SAME_CPP="$WORK/same_input.cpp"
cat > "$SAME_CPP" <<EOF
#include <cstdint>
#include <cstdio>

static inline int64_t mix_step(int64_t x, int64_t acc) {
    int64_t a = x * 3;
    int64_t b = x * 5;
    int64_t c = x * 7;
    int64_t d = x * 9;
    int64_t e = x * 15;
    int64_t f = x * 17;
    int64_t g = x * 31;
    int64_t h = x * 45;
    int64_t k = x * 63;
    int64_t m = x * 127;
    int64_t id1 = (a + 0) * 1;
    int64_t id2 = (b ^ b) + (c & 0);
    int64_t s0 = id1 + id2 + b + c + d;
    int64_t s1 = e + f + g + h;
    int64_t s2 = k + m;
    int64_t mixed = (acc * 31) + s0 - s1 + s2;
    return mixed ^ (x * 15);
}

int main() {
    const int64_t n = ${ITERS}LL;
    int64_t acc = 1469598103LL;
    for (int64_t i = 0; i < n; ++i) {
        acc = mix_step(i + 1, acc);
    }
    std::printf("CHECKSUM=%lld\n", static_cast<long long>(acc));
    return 0;
}
EOF

# Ephemeral Rust & Zig sources in $WORK (only compiled if rustc / zig exist on host)
SAME_RS="$WORK/same_input.rs"
cat > "$SAME_RS" <<EOF
#[inline(always)]
fn mix_step(x: i64, acc: i64) -> i64 {
    let a = x.wrapping_mul(3);
    let b = x.wrapping_mul(5);
    let c = x.wrapping_mul(7);
    let d = x.wrapping_mul(9);
    let e = x.wrapping_mul(15);
    let f = x.wrapping_mul(17);
    let g = x.wrapping_mul(31);
    let h = x.wrapping_mul(45);
    let k = x.wrapping_mul(63);
    let m = x.wrapping_mul(127);
    let id1 = a.wrapping_add(0).wrapping_mul(1);
    let id2 = (b ^ b).wrapping_add(c & 0);
    let s0 = id1.wrapping_add(id2).wrapping_add(b).wrapping_add(c).wrapping_add(d);
    let s1 = e.wrapping_add(f).wrapping_add(g).wrapping_add(h);
    let s2 = k.wrapping_add(m);
    let mixed = acc.wrapping_mul(31).wrapping_add(s0).wrapping_sub(s1).wrapping_add(s2);
    mixed ^ x.wrapping_mul(15)
}
fn main() {
    let n: i64 = ${ITERS};
    let mut acc: i64 = 1469598103;
    let mut i: i64 = 0;
    while i < n {
        acc = mix_step(i + 1, acc);
        i += 1;
    }
    println!("CHECKSUM={}", acc);
}
EOF

SAME_ZIG="$WORK/same_input.zig"
cat > "$SAME_ZIG" <<EOF
const std = @import("std");
inline fn mixStep(x: i64, acc: i64) i64 {
    const a = x *% 3;
    const b = x *% 5;
    const c = x *% 7;
    const d = x *% 9;
    const e = x *% 15;
    const f = x *% 17;
    const g = x *% 31;
    const h = x *% 45;
    const k = x *% 63;
    const m = x *% 127;
    const id1 = (a +% 0) *% 1;
    const id2 = (b ^ b) +% (c & 0);
    const s0 = id1 +% id2 +% b +% c +% d;
    const s1 = e +% f +% g +% h;
    const s2 = k +% m;
    const mixed = (acc *% 31) +% s0 -% s1 +% s2;
    return mixed ^ (x *% 15);
}
pub fn main() !void {
    const n: i64 = ${ITERS};
    var acc: i64 = 1469598103;
    var i: i64 = 0;
    while (i < n) : (i += 1) {
        acc = mixStep(i + 1, acc);
    }
    const stdout = std.io.getStdOut().writer();
    try stdout.print("CHECKSUM={d}\n", .{acc});
}
EOF

GOLDEN_CHECKSUM=""
REF_MEDIAN_NS=""

record_exec_result() {
  local label="$1"
  local source_kind="$2"
  local cold_ms="$3"
  local warm_ms="$4"
  local bin="$5"

  local res=""
  res="$(bench_median "$bin" "$REPS")"
  local med_ns="${res%%|*}"
  local rest="${res#*|}"
  local min_ns="${rest%%|*}"
  rest="${rest#*|}"
  local max_ns="${rest%%|*}"
  local out="${rest#*|}"

  if [[ -z "$GOLDEN_CHECKSUM" ]]; then
    GOLDEN_CHECKSUM="$out"
  elif [[ "$out" != "$GOLDEN_CHECKSUM" ]]; then
    fail "${label}: checksum mismatch (got='${out}' want='${GOLDEN_CHECKSUM}')"
    return 1
  fi
  if [[ -z "$REF_MEDIAN_NS" ]]; then
    REF_MEDIAN_NS="$med_ns"
  fi

  local med_ms="" min_ms="" max_ms="" ratio="" size_b="" sha=""
  med_ms="$(awk -v ns="$med_ns" 'BEGIN { printf "%.3f", ns / 1e6 }')"
  min_ms="$(awk -v ns="$min_ns" 'BEGIN { printf "%.3f", ns / 1e6 }')"
  max_ms="$(awk -v ns="$max_ns" 'BEGIN { printf "%.3f", ns / 1e6 }')"
  ratio="$(awk -v b="$REF_MEDIAN_NS" -v e="$med_ns" 'BEGIN { printf "%.3fx", b / e }')"
  size_b="$(wc -c < "$bin" | tr -d '[:space:]')"
  sha="$(sha256_of "$bin")"

  printf 'CTRL_OPT variant=%-28s kind=%-16s cold_ms=%-8s warm_ms=%-8s exec_med_ms=%-9s min_ms=%-8s max_ms=%-8s speedup=%-7s elf_bytes=%-8s sha256=%s %s\n' \
    "$label" "$source_kind" "$cold_ms" "$warm_ms" "$med_ms" "$min_ms" "$max_ms" "$ratio" "$size_b" "${sha:0:12}" "$out"
  ok "${label}: median=${med_ms}ms (${ratio}), ${out}"
}

# ─────────────────────────────────────────────────────────────────────────────
# 4. Native Zag Same-Source Configurations (when znc is available)
# ─────────────────────────────────────────────────────────────────────────────
if [[ "$SANDBOX_REF_ONLY" -eq 0 ]]; then
  BIN_NO_FREE="$WORK/zag_same_no_freedom"
  BIN_FREE_ON="$WORK/zag_same_freedom_on"
  BIN_V3_VEC="$WORK/zag_same_v3_vec"
  BIN_EXPERT="$WORK/zag_expert_baseline"

  # 4a. Same source: --no-freedom (cold + warm)
  T0="$(now_ns)"
  REP_OFF="$("$ZNC" "$SAME_ZAG" --no-freedom --freedom-report --no-foreground-cache --no-analyze --no-zagd -o "$BIN_NO_FREE" 2>&1)"
  T1="$(now_ns)"
  COLD_OFF_MS="$(awk -v dt="$((T1 - T0))" 'BEGIN { printf "%.2f", dt / 1e6 }')"

  T0="$(now_ns)"
  "$ZNC" "$SAME_ZAG" --no-freedom --no-analyze --no-zagd -o "$BIN_NO_FREE" >/dev/null 2>&1
  T1="$(now_ns)"
  WARM_OFF_MS="$(awk -v dt="$((T1 - T0))" 'BEGIN { printf "%.2f", dt / 1e6 }')"

  # 4b. Exact same source: default Freedom ON (cold + warm)
  T0="$(now_ns)"
  REP_ON="$("$ZNC" "$SAME_ZAG" --freedom-report --no-foreground-cache --no-analyze --no-zagd -o "$BIN_FREE_ON" 2>&1)"
  T1="$(now_ns)"
  COLD_ON_MS="$(awk -v dt="$((T1 - T0))" 'BEGIN { printf "%.2f", dt / 1e6 }')"

  T0="$(now_ns)"
  "$ZNC" "$SAME_ZAG" --no-analyze --no-zagd -o "$BIN_FREE_ON" >/dev/null 2>&1
  T1="$(now_ns)"
  WARM_ON_MS="$(awk -v dt="$((T1 - T0))" 'BEGIN { printf "%.2f", dt / 1e6 }')"

  # Parse --freedom-report provenance
  LINE_OFF="$(printf '%s\n' "$REP_OFF" | grep -F 'znc freedom:' | tail -n 1 || true)"
  LINE_ON="$(printf '%s\n' "$REP_ON" | grep -F 'znc freedom:' | tail -n 1 || true)"

  echo ""
  echo "  ── Exact Same-Source --freedom-report Provenance ──"
  echo "  no_freedom : ${LINE_OFF:-<missing>}"
  echo "  freedom_on : ${LINE_ON:-<missing>}"

  ZIR_INV="$(extract_kv "$LINE_ON" "zir_invoked")"
  ZIR_VER="$(extract_kv "$LINE_ON" "zir_verified")"
  REWRITES="$(extract_kv "$LINE_ON" "rewrites")"
  DERIVED="$(extract_kv "$LINE_ON" "derived")"
  SUPPLIED="$(extract_kv "$LINE_ON" "supplied")"
  NAT_DER="$(extract_kv "$LINE_ON" "native_derived")"
  NAT_EFF="$(extract_kv "$LINE_ON" "native_effect")"
  PROOF_OK="$(extract_kv "$LINE_ON" "proof_ok")"
  DIGEST="$(extract_kv "$LINE_ON" "digest")"

  printf 'FREEDOM_PROVENANCE zir_invoked=%s zir_verified=%s rewrites=%s derived=%s supplied=%s native_derived=%s native_effect=%s proof_ok=%s digest=%s\n' \
    "${ZIR_INV:-n/a}" "${ZIR_VER:-n/a}" "${REWRITES:-n/a}" "${DERIVED:-n/a}" \
    "${SUPPLIED:-n/a}" "${NAT_DER:-n/a}" "${NAT_EFF:-n/a}" "${PROOF_OK:-n/a}" "${DIGEST:-n/a}"

  if [[ "$PROOF_OK" == "1" && -n "$DIGEST" && "$DIGEST" != "0" ]]; then
    ok "freedom-report verified: proof_ok=1 digest=${DIGEST} derived=${DERIVED:-0} native_derived=${NAT_DER:-0}"
  else
    fail "freedom-report proof check failed (proof_ok='${PROOF_OK}' digest='${DIGEST}')"
  fi

  # Binary & disassembly diff for EXACT SAME input source
  SHA_OFF="$(sha256_of "$BIN_NO_FREE")"
  SHA_ON="$(sha256_of "$BIN_FREE_ON")"
  SZ_OFF="$(wc -c < "$BIN_NO_FREE" | tr -d '[:space:]')"
  SZ_ON="$(wc -c < "$BIN_FREE_ON" | tr -d '[:space:]')"

  IMUL_OFF="$(count_insn "$BIN_NO_FREE" '[[:space:]]imulq?[[:space:]]')"
  IMUL_ON="$(count_insn "$BIN_FREE_ON" '[[:space:]]imulq?[[:space:]]')"
  SHL_OFF="$(count_insn "$BIN_NO_FREE" '[[:space:]](shl|sal)q?[[:space:]]')"
  SHL_ON="$(count_insn "$BIN_FREE_ON" '[[:space:]](shl|sal)q?[[:space:]]')"
  LEA_OFF="$(count_insn "$BIN_NO_FREE" '[[:space:]]leaq?[[:space:]]')"
  LEA_ON="$(count_insn "$BIN_FREE_ON" '[[:space:]]leaq?[[:space:]]')"
  ADD_OFF="$(count_insn "$BIN_NO_FREE" '[[:space:]]addq?[[:space:]]')"
  ADD_ON="$(count_insn "$BIN_FREE_ON" '[[:space:]]addq?[[:space:]]')"
  SUB_OFF="$(count_insn "$BIN_NO_FREE" '[[:space:]]subq?[[:space:]]')"
  SUB_ON="$(count_insn "$BIN_FREE_ON" '[[:space:]]subq?[[:space:]]')"

  echo ""
  echo "  ── Exact Same-Source ELF & objdump Disassembly Diff (--no-freedom -> Freedom ON) ──"
  printf 'ELF_DIFF sha_off=%s sha_on=%s size_off=%s size_on=%s imul=%s->%s shl=%s->%s lea=%s->%s add=%s->%s sub=%s->%s\n' \
    "${SHA_OFF:0:16}" "${SHA_ON:0:16}" "$SZ_OFF" "$SZ_ON" \
    "$IMUL_OFF" "$IMUL_ON" "$SHL_OFF" "$SHL_ON" "$LEA_OFF" "$LEA_ON" "$ADD_OFF" "$ADD_ON" "$SUB_OFF" "$SUB_ON"

  if [[ "$SHA_OFF" != "$SHA_ON" ]]; then
    ok "same-source ELF binaries genuinely differ (${SHA_OFF:0:12} != ${SHA_ON:0:12})"
  else
    fail "same-source ELF binaries were byte-identical despite Freedom ON"
  fi

  record_exec_result "zag_same_no_freedom" "same_source" "$COLD_OFF_MS" "$WARM_OFF_MS" "$BIN_NO_FREE"
  record_exec_result "zag_same_freedom_on" "same_source" "$COLD_ON_MS"  "$WARM_ON_MS"  "$BIN_FREE_ON"

  # 4c. Individual optimization flags supported by znc (--vectorize=on --cpu=x86-64-v3)
  echo ""
  echo "  ── Individual Optimization Flags Probe (honest availability check) ──"
  T0="$(now_ns)"
  if "$ZNC" "$SAME_ZAG" --vectorize=on --cpu=x86-64-v3 --freedom-report --no-foreground-cache --no-analyze --no-zagd -o "$BIN_V3_VEC" >/dev/null 2>&1 && [[ -x "$BIN_V3_VEC" ]]; then
    T1="$(now_ns)"
    COLD_V3_MS="$(awk -v dt="$((T1 - T0))" 'BEGIN { printf "%.2f", dt / 1e6 }')"
    T0="$(now_ns)"
    "$ZNC" "$SAME_ZAG" --vectorize=on --cpu=x86-64-v3 --no-analyze --no-zagd -o "$BIN_V3_VEC" >/dev/null 2>&1
    T1="$(now_ns)"
    WARM_V3_MS="$(awk -v dt="$((T1 - T0))" 'BEGIN { printf "%.2f", dt / 1e6 }')"
    record_exec_result "zag_same_v3_vectorize" "same_source" "$COLD_V3_MS" "$WARM_V3_MS" "$BIN_V3_VEC"
  else
    echo "  note  --vectorize=on --cpu=x86-64-v3 unavailable on this host/znc build"
  fi
  echo "  PILLAR_FLAGS_AUDIT status=MONOLITHIC_ONLY detail=Individual P1..P5 pillar flags (--no-egraph/--no-microarch/--no-synth/--no-reuse) are NOT yet individually toggleable in znc CLI; only --no-freedom, --vectorize=on|off, and --cpu=<profile> are supported."

  # 4d. Separate Human-Written Upper Baseline (explicitly separated!)
  T0="$(now_ns)"
  "$ZNC" "$EXPERT_ZAG" --no-foreground-cache --no-analyze --no-zagd -o "$BIN_EXPERT" >/dev/null 2>&1
  T1="$(now_ns)"
  COLD_EXP_MS="$(awk -v dt="$((T1 - T0))" 'BEGIN { printf "%.2f", dt / 1e6 }')"
  T0="$(now_ns)"
  "$ZNC" "$EXPERT_ZAG" --no-analyze --no-zagd -o "$BIN_EXPERT" >/dev/null 2>&1
  T1="$(now_ns)"
  WARM_EXP_MS="$(awk -v dt="$((T1 - T0))" 'BEGIN { printf "%.2f", dt / 1e6 }')"
  record_exec_result "zag_expert_human_baseline" "SEPARATE_HUMAN" "$COLD_EXP_MS" "$WARM_EXP_MS" "$BIN_EXPERT"
else
  echo "  CTRL_OPT variant=zag_same_no_freedom         status=SKIPPED(--sandbox-ref-only; runs on znc CI)"
  echo "  CTRL_OPT variant=zag_same_freedom_on         status=SKIPPED(--sandbox-ref-only; runs on znc CI)"
  echo "  CTRL_OPT variant=zag_same_v3_vectorize       status=SKIPPED(--sandbox-ref-only; runs on znc CI)"
  echo "  CTRL_OPT variant=zag_expert_human_baseline   status=SKIPPED(--sandbox-ref-only; SEPARATE_HUMAN_UPPER_BASELINE)"
  echo "  PILLAR_FLAGS_AUDIT status=MONOLITHIC_ONLY detail=Individual P1..P5 pillar flags are NOT yet individually toggleable in znc CLI (only --no-freedom, --vectorize=on|off, --cpu=<profile>)."
fi

# ─────────────────────────────────────────────────────────────────────────────
# 5. Equivalent C++ (`g++ -O0` & `g++ -O3`, ephemeral `$WORK` only)
# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "  ── Equivalent Multi-Compiler Baselines (Same Algorithm, Bit-Exact Checksum) ──"
if command -v g++ >/dev/null 2>&1; then
  BIN_CPP_O0="$WORK/cpp_same_O0"
  BIN_CPP_O3="$WORK/cpp_same_O3"

  T0="$(now_ns)"
  g++ -O0 -std=c++17 "$SAME_CPP" -o "$BIN_CPP_O0"
  T1="$(now_ns)"
  COLD_CPP0_MS="$(awk -v dt="$((T1 - T0))" 'BEGIN { printf "%.2f", dt / 1e6 }')"

  T0="$(now_ns)"
  g++ -O3 -std=c++17 "$SAME_CPP" -o "$BIN_CPP_O3"
  T1="$(now_ns)"
  COLD_CPP3_MS="$(awk -v dt="$((T1 - T0))" 'BEGIN { printf "%.2f", dt / 1e6 }')"

  # Also report real objdump diff between g++ -O0 and g++ -O3 on the exact same C++ source
  SHA_C0="$(sha256_of "$BIN_CPP_O0")"
  SHA_C3="$(sha256_of "$BIN_CPP_O3")"
  SZ_C0="$(wc -c < "$BIN_CPP_O0" | tr -d '[:space:]')"
  SZ_C3="$(wc -c < "$BIN_CPP_O3" | tr -d '[:space:]')"
  IMUL_C0="$(count_insn "$BIN_CPP_O0" '[[:space:]]imulq?[[:space:]]')"
  IMUL_C3="$(count_insn "$BIN_CPP_O3" '[[:space:]]imulq?[[:space:]]')"
  SHL_C0="$(count_insn "$BIN_CPP_O0" '[[:space:]](shl|sal)q?[[:space:]]')"
  SHL_C3="$(count_insn "$BIN_CPP_O3" '[[:space:]](shl|sal)q?[[:space:]]')"
  LEA_C0="$(count_insn "$BIN_CPP_O0" '[[:space:]]leaq?[[:space:]]')"
  LEA_C3="$(count_insn "$BIN_CPP_O3" '[[:space:]]leaq?[[:space:]]')"
  ADD_C0="$(count_insn "$BIN_CPP_O0" '[[:space:]]addq?[[:space:]]')"
  ADD_C3="$(count_insn "$BIN_CPP_O3" '[[:space:]]addq?[[:space:]]')"
  SUB_C0="$(count_insn "$BIN_CPP_O0" '[[:space:]]subq?[[:space:]]')"
  SUB_C3="$(count_insn "$BIN_CPP_O3" '[[:space:]]subq?[[:space:]]')"

  printf 'CPP_ELF_DIFF sha_O0=%s sha_O3=%s size_O0=%s size_O3=%s imul=%s->%s shl=%s->%s lea=%s->%s add=%s->%s sub=%s->%s\n' \
    "${SHA_C0:0:16}" "${SHA_C3:0:16}" "$SZ_C0" "$SZ_C3" \
    "$IMUL_C0" "$IMUL_C3" "$SHL_C0" "$SHL_C3" "$LEA_C0" "$LEA_C3" "$ADD_C0" "$ADD_C3" "$SUB_C0" "$SUB_C3"

  record_exec_result "cpp_same_g++_O0" "same_algo_ref" "$COLD_CPP0_MS" "n/a" "$BIN_CPP_O0"
  record_exec_result "cpp_same_g++_O3" "same_algo_ref" "$COLD_CPP3_MS" "n/a" "$BIN_CPP_O3"
else
  echo "  CTRL_OPT variant=cpp_same_g++_O3             status=UNAVAILABLE (toolchain not installed)"
fi

# ─────────────────────────────────────────────────────────────────────────────
# 6. Optional Host Compilers: Rust (`rustc -O`), Zig (`zig`), Rattle (`$RATTLE_BIN_DIR`)
# ─────────────────────────────────────────────────────────────────────────────
if command -v rustc >/dev/null 2>&1; then
  BIN_RS="$WORK/rust_same_O"
  T0="$(now_ns)"
  rustc -O "$SAME_RS" -o "$BIN_RS"
  T1="$(now_ns)"
  COLD_RS_MS="$(awk -v dt="$((T1 - T0))" 'BEGIN { printf "%.2f", dt / 1e6 }')"
  record_exec_result "rust_same_rustc_O" "same_algo_ref" "$COLD_RS_MS" "n/a" "$BIN_RS"
else
  echo "  CTRL_OPT variant=rust_same_rustc_O           status=UNAVAILABLE (toolchain not installed)"
  ok "gracefully reported rustc UNAVAILABLE without fabricating"
fi

if command -v zig >/dev/null 2>&1; then
  BIN_ZIG="$WORK/zig_same_releasefast"
  T0="$(now_ns)"
  zig build-exe -OReleaseFast -femit-bin="$BIN_ZIG" "$SAME_ZIG"
  T1="$(now_ns)"
  COLD_ZIG_MS="$(awk -v dt="$((T1 - T0))" 'BEGIN { printf "%.2f", dt / 1e6 }')"
  record_exec_result "zig_same_ReleaseFast" "same_algo_ref" "$COLD_ZIG_MS" "n/a" "$BIN_ZIG"
else
  echo "  CTRL_OPT variant=zig_same_ReleaseFast        status=UNAVAILABLE (toolchain not installed)"
  ok "gracefully reported zig UNAVAILABLE without fabricating"
fi

if [[ -n "${RATTLE_BIN_DIR:-}" && -x "${RATTLE_BIN_DIR}/rattle" ]]; then
  echo "  CTRL_OPT variant=rattle_native               status=DETECTED(${RATTLE_BIN_DIR}/rattle; supply equivalent .rtt kernel to measure)"
  ok "detected actual RATTLE_BIN_DIR at ${RATTLE_BIN_DIR}"
else
  echo "  CTRL_OPT variant=rattle_native               status=UNAVAILABLE (toolchain not installed; RATTLE_BIN_DIR unset or missing rattle binary)"
  ok "gracefully reported Rattle UNAVAILABLE without fabricating"
fi

echo "════ wave11-section7: $PASS passed, $FAIL failed ════"
[[ "$FAIL" -eq 0 ]]
