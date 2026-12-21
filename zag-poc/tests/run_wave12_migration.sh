#!/usr/bin/env bash
# tests/run_wave12_migration.sh — Wave 12 Section 8 End-to-End Verification &
# Cross-Execution Parity Harness for Source Migration (4 Levels) and Authorized
# ELF64 / x86-64 Binary Recovery.
#
# Strict Pure-Zag Repository Hygiene:
#   Every Python, C, JS, and C++ test fixture is created strictly ephemerally
#   inside $WORK (mktemp -d) and automatically deleted on EXIT. ZERO .py/.c/.cpp/
#   .js files ever enter zag-poc/!
#
# What This Harness Verifies End-to-End:
#   1. Compiles and runs Pure-Zag `tests/zag_migrate_test.zag` (all 4 levels on
#      Python/C/JS, negative unsupported-construct refusal, privacy-safe
#      dependency classification, synthetic ELF64 + unknown-opcode tests).
#   2. Real Python Cross-Execution Parity (Levels 1..4):
#      Runs ephemeral Python program with `python3`, migrates via our Pure-Zag
#      migrator binary at L1..L4, compiles every emitted `.zag` with `$ZNC`,
#      executes the native Zag binaries, and asserts 100% BIT-EXACT PARITY.
#   3. Real C Cross-Execution Parity (Levels 1..4):
#      Compiles ephemeral C program with `g++ -O2`, runs natively, migrates at
#      L1..L4 via Pure-Zag migrator, compiles emitted `.zag` with `$ZNC`, runs
#      natively, and asserts 100% BIT-EXACT PARITY.
#   4. Real JS Cross-Execution Parity (Levels 1..4, including L3 camelCase ->
#      snake_case normalization and L4 adaptive hooks) against `node` (if found).
#   5. Real Negative Unsupported-Construct Preservation & Dependency Manifest
#      Discovery (verifying zero silent drops and strict secret/private refusal).
#   6. Real Authorized Native x86-64 ELF64 Binary Recovery Parity:
#      Compiles an authorized small x86-64 binary in `$WORK` with `g++ -O1`,
#      runs it natively for golden output, feeds its ACTUAL ELF64 bytes to our
#      Pure-Zag binary recovery tool (`--recover-elf` L1 Raw & L2 Structured),
#      compiles the recovered `.zag` files with `$ZNC`, executes them natively,
#      and asserts 100% BIT-EXACT OUTPUT PARITY with the original binary!

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ZNC="${ZNC:-./znc}"
if [[ "$ZNC" == "./znc" && ! -x "$ZNC" && -x "$ROOT/znc" ]]; then
  ZNC="$ROOT/znc"
fi

export ZAG_NO_ZAGD=1

WORK="$(mktemp -d "${TMPDIR:-/tmp}/zag-wave12-migration.XXXXXX")"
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

echo "════ wave12-section8: source migration (4 levels) & authorized ELF64 recovery ════"
echo "  host : $(uname -srm)"
echo "  znc  : $ZNC"

if [[ ! -x "$ZNC" ]]; then
  echo "XX znc binary not found or not executable: $ZNC" >&2
  exit 1
fi
if ! command -v python3 >/dev/null 2>&1; then
  echo "XX python3 required for Python cross-execution parity test" >&2
  exit 1
fi
if ! command -v g++ >/dev/null 2>&1; then
  echo "XX g++ required for C & authorized ELF64 cross-execution parity tests" >&2
  exit 1
fi

# ─────────────────────────────────────────────────────────────────────────────
# PART 1: Compile & Run Pure-Zag Self-Test Suite (`tests/zag_migrate_test.zag`)
# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "── Part 1: Pure-Zag Self-Test Suite (tests/zag_migrate_test.zag) ──"

MIG_BIN="$WORK/zag_migrate_test"
"$ZNC" "$ROOT/tests/zag_migrate_test.zag" --no-foreground-cache --no-analyze --no-zagd -o "$MIG_BIN"
SELFTEST_OUT="$("$MIG_BIN")"
printf '%s\n' "$SELFTEST_OUT"
if printf '%s\n' "$SELFTEST_OUT" | grep -Eq 'zag_migrate_test: pass=[0-9]+ fail=0'; then
  ok "Pure-Zag self-tests passed with zero failures"
else
  fail "Pure-Zag self-tests reported failure"
fi

# ─────────────────────────────────────────────────────────────────────────────
# PART 2: Real Python -> Zag Cross-Execution Parity (Levels 1..4)
# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "── Part 2: Real Python -> Zag Cross-Execution Parity (Levels 1..4) ──"

cat > "$WORK/sample_py.py" <<'EOF'
def mix_step(acc, val, salt):
    if val > 50:
        acc = ((acc * 3) + val) ^ (salt + 17)
    elif val > 20:
        acc = (acc + (val << 1)) ^ salt
    else:
        acc = acc + val + (salt & 7)
    return acc & 1048575

def weighted_pipeline(data, n):
    acc = 13
    for i in range(n):
        acc = mix_step(acc, data[i], (i * 5) + 3)
    step = 1
    while step < n:
        acc = acc ^ (data[step] + step)
        step = step + 2
    return acc

def main():
    vals = [17, 42, 99, 13, 256, 7, 81, 64]
    res1 = weighted_pipeline(vals, 8)
    res2 = mix_step(res1, 77, 19)
    print(res1)
    print(res2)

if __name__ == "__main__":
    main()
EOF

PY_GOLDEN="$(python3 "$WORK/sample_py.py")"
echo "  python3 golden : $(printf '%s' "$PY_GOLDEN" | tr '\n' ' ')"

for lvl in 1 2 3 4; do
  EMIT_ZAG="$WORK/py_l${lvl}.zag"
  EMIT_BIN="$WORK/py_l${lvl}_bin"
  M_OUT="$("$MIG_BIN" --migrate py "$lvl" "$WORK/sample_py.py" "$EMIT_ZAG")"
  echo "  L${lvl} migrate   : $M_OUT"
  "$ZNC" "$EMIT_ZAG" --no-foreground-cache --no-analyze --no-zagd -o "$EMIT_BIN"
  ZAG_OUT="$("$EMIT_BIN")"
  if [[ "$ZAG_OUT" == "$PY_GOLDEN" ]]; then
    ok "Python -> Zag L${lvl} achieved 100% bit-exact cross-execution parity"
  else
    fail "Python -> Zag L${lvl} parity mismatch: zag='$ZAG_OUT' vs py='$PY_GOLDEN'"
  fi
done

# ─────────────────────────────────────────────────────────────────────────────
# PART 3: Real C -> Zag Cross-Execution Parity (Levels 1..4)
# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "── Part 3: Real C -> Zag Cross-Execution Parity (Levels 1..4) ──"

cat > "$WORK/sample_c.c" <<'EOF'
#include <stdio.h>

long long fold_bits(long long x, long long y) {
    long long r = (x * 7) ^ (y << 2);
    if (r > 500) {
        r = (r >> 1) + (y & 31);
    } else {
        r = r + 19;
    }
    return r & 524287;
}

long long compute_pipeline(long long* arr, long long n) {
    long long acc = 29;
    for (long long i = 0; i < n; i++) {
        acc = fold_bits(acc + arr[i], i + 11);
    }
    long long k = n - 1;
    while (k >= 0) {
        acc = (acc ^ arr[k]) + (k * 3);
        k -= 2;
    }
    return acc;
}

int main(void) {
    long long arr[] = {11, 29, 53, 88, 144, 233, 377, 610};
    long long out1 = compute_pipeline(arr, 8);
    long long out2 = fold_bits(out1, 42);
    printf("out1=%lld\n", out1);
    printf("out2=%lld\n", out2);
    return 0;
}
EOF

g++ -O2 "$WORK/sample_c.c" -o "$WORK/sample_c_native"
C_GOLDEN="$("$WORK/sample_c_native")"
echo "  g++ -O2 golden : $(printf '%s' "$C_GOLDEN" | tr '\n' ' ')"

for lvl in 1 2 3 4; do
  EMIT_ZAG="$WORK/c_l${lvl}.zag"
  EMIT_BIN="$WORK/c_l${lvl}_bin"
  M_OUT="$("$MIG_BIN" --migrate c "$lvl" "$WORK/sample_c.c" "$EMIT_ZAG")"
  echo "  L${lvl} migrate   : $M_OUT"
  "$ZNC" "$EMIT_ZAG" --no-foreground-cache --no-analyze --no-zagd -o "$EMIT_BIN"
  ZAG_OUT="$("$EMIT_BIN")"
  if [[ "$ZAG_OUT" == "$C_GOLDEN" ]]; then
    ok "C -> Zag L${lvl} achieved 100% bit-exact cross-execution parity"
  else
    fail "C -> Zag L${lvl} parity mismatch: zag='$ZAG_OUT' vs c='$C_GOLDEN'"
  fi
done

# ─────────────────────────────────────────────────────────────────────────────
# PART 4: Real JS/TS -> Zag Cross-Execution Parity (Levels 1..4)
# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "── Part 4: Real JS/TS -> Zag Cross-Execution Parity (Levels 1..4) ──"

cat > "$WORK/sample_js.js" <<'EOF'
function computeFoldStep(accVal, itemVal, saltVal) {
    let mixedVal = ((accVal * 5) + itemVal) ^ saltVal;
    if (mixedVal > 200) {
        mixedVal = (mixedVal >> 1) + 7;
    } else {
        mixedVal = mixedVal + 13;
    }
    return mixedVal & 65535;
}

function runPipeline(items, count) {
    let acc = 9;
    for (let idx = 0; idx < count; idx++) {
        acc = computeFoldStep(acc, items[idx], (idx * 3) + 5);
    }
    return acc;
}

function main() {
    let items = [5, 19, 43, 91, 128, 37];
    let total = runPipeline(items, 6);
    console.log(total);
}

main();
EOF

JS_GOLDEN=""
if command -v node >/dev/null 2>&1; then
  JS_GOLDEN="$(node "$WORK/sample_js.js")"
  echo "  node golden    : $JS_GOLDEN"
fi

for lvl in 1 2 3 4; do
  EMIT_ZAG="$WORK/js_l${lvl}.zag"
  EMIT_BIN="$WORK/js_l${lvl}_bin"
  M_OUT="$("$MIG_BIN" --migrate js "$lvl" "$WORK/sample_js.js" "$EMIT_ZAG")"
  echo "  L${lvl} migrate   : $M_OUT"
  "$ZNC" "$EMIT_ZAG" --no-foreground-cache --no-analyze --no-zagd -o "$EMIT_BIN"
  ZAG_OUT="$("$EMIT_BIN")"
  if [[ -n "$JS_GOLDEN" ]]; then
    if [[ "$ZAG_OUT" == "$JS_GOLDEN" ]]; then
      ok "JS -> Zag L${lvl} achieved 100% bit-exact cross-execution parity"
    else
      fail "JS -> Zag L${lvl} parity mismatch: zag='$ZAG_OUT' vs node='$JS_GOLDEN'"
    fi
  else
    ok "JS -> Zag L${lvl} compiled and executed cleanly (out=$ZAG_OUT)"
  fi
done

# ─────────────────────────────────────────────────────────────────────────────
# PART 5: Negative Unsupported-Construct Preservation & Dependency Discovery
# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "── Part 5: Unsupported Construct Preservation & Dependency Discovery ──"

cat > "$WORK/neg_deps.js" <<'EOF'
import './local_engine'
import 'lodash'
const gpuDev = '/dev/dri/renderD128';
const themeCss = 'assets/theme.css';
const fontFile = 'assets/inter.woff2';
const appCfg = 'config/runtime.json';
const privKey = '/home/dev/.ssh/id_rsa';
const dotEnv = '.env';
const apiTok = process.env.API_KEY_SECRET;

function unsafeWidget(x) {
    let el = document.querySelector('#canvas');
    let dyn = eval('x + 1');
    return x * 2;
}
EOF

NEG_OUT="$("$MIG_BIN" --migrate js 3 "$WORK/neg_deps.js" "$WORK/neg_out.zag")"
DEP_OUT="$("$MIG_BIN" --deps js "$WORK/neg_deps.js")"
echo "  neg migrate    : $NEG_OUT"
echo "  dep manifest   : $DEP_OUT"

if grep -Fq "// UNRESOLVED_MIGRATION:" "$WORK/neg_out.zag" && \
   printf '%s\n' "$NEG_OUT" | grep -Eq 'unresolved=[2-9]' && \
   printf '%s\n' "$DEP_OUT" | grep -Eq 'skipped_private_refs=[3-9]'; then
  ok "Unsupported constructs preserved without silent drop & secrets strictly refused"
else
  fail "Negative preservation or dependency privacy refusal check failed"
fi

# ─────────────────────────────────────────────────────────────────────────────
# PART 6: Real Authorized ELF64 / x86-64 Binary Recovery Parity
# ─────────────────────────────────────────────────────────────────────────────
echo ""
echo "── Part 6: Authorized ELF64 / x86-64 Binary Recovery Parity ──"

cat > "$WORK/auth_bin.cpp" <<'EOF'
#include <cstdio>

extern "C" __attribute__((noinline))
long long recovered_kernel(long long a, long long b) {
    long long acc = (a * 3) + b;
    if (acc > 20) {
        acc = (acc ^ 7) + (b << 1);
    } else {
        acc = (acc + 11) ^ 5;
    }
    long long i = 0;
    while (i < 4) {
        acc = (acc + i) ^ (a & 15);
        i = i + 1;
    }
    return acc;
}

int main() {
    std::printf("%lld\n", recovered_kernel(3, 4));
    std::printf("%lld\n", recovered_kernel(10, 5));
    std::printf("%lld\n", recovered_kernel(25, 11));
    std::printf("%lld\n", recovered_kernel(-7, 19));
    std::printf("%lld\n", recovered_kernel(100, 42));
    return 0;
}
EOF

g++ -O1 "$WORK/auth_bin.cpp" -o "$WORK/auth_bin"
ELF_GOLDEN="$("$WORK/auth_bin")"
echo "  ELF64 golden   : $(printf '%s' "$ELF_GOLDEN" | tr '\n' ' ')"

for blvl in 1 2; do
  REC_ZAG="$WORK/elf_l${blvl}.zag"
  REC_BIN="$WORK/elf_l${blvl}_bin"
  REC_META="$("$MIG_BIN" --recover-elf "$blvl" "$WORK/auth_bin" recovered_kernel "$REC_ZAG" --emit-harness)"
  echo "  ELF L${blvl} lift    : $REC_META"
  if ! printf '%s\n' "$REC_META" | grep -Fq "valid=1 machine=62" || \
     ! printf '%s\n' "$REC_META" | grep -Fq "sym_found=1"; then
    fail "ELF64 L${blvl} failed to validate ELF64 x86-64 header or locate recovered_kernel"
    continue
  fi
  "$ZNC" "$REC_ZAG" --no-foreground-cache --no-analyze --no-zagd -o "$REC_BIN"
  REC_OUT="$("$REC_BIN")"
  if [[ "$REC_OUT" == "$ELF_GOLDEN" ]]; then
    ok "Authorized ELF64 -> Zag L${blvl} achieved 100% bit-exact output parity"
  else
    fail "Authorized ELF64 -> Zag L${blvl} parity mismatch: zag='$REC_OUT' vs elf='$ELF_GOLDEN'"
  fi
done

echo ""
echo "════ wave12-section8: $PASS passed, $FAIL failed ════"
[[ "$FAIL" -eq 0 ]]
