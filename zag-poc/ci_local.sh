#!/bin/bash
# ci_local.sh — full zag CI verification on this machine, no GitHub Actions.
# Usage: bash ci_local.sh [znc-binary]   (default ./znc)
# Runs: native test suite, benchmark battery vs gcc/rust references, and
# (if ZAG_CI_FIXPOINT=1) a manual 2-stage bootstrap fixpoint with no timeouts.
set -u
cd "$(dirname "$0")"
ZNC_BIN="${1:-./znc}"
LOG=/tmp/ci-local-$(date +%s)
mkdir -p "$LOG"
echo "ci-local: znc=$ZNC_BIN log=$LOG"

echo "== native test suite =="
ZNC="$ZNC_BIN" timeout 2400 bash tests/run_native.sh > "$LOG/tests.log" 2>&1
grep "pass=" "$LOG/tests.log" | head -3 || echo "TESTS FAILED TO COMPLETE — see $LOG/tests.log"

echo "== benchmarks =="
cat > /tmp/ci-lcg.zag << 'ZEOF'
fn main() i32 {
    let x: i64 = 12345; let i: i64 = 0;
    while (i < 50000000) { x = (x * 1103515245 + 12345) % 2147483648; i = i + 1; }
    return (x % 100) as i32;
}
ZEOF
cat > /tmp/ci-inc.zag << 'ZEOF'
fn main() i32 {
    let s: i64 = 0; let i: i64 = 0;
    while (i < 300000000) { s = s + 1; i = i + 1; }
    return (s % 100) as i32;
}
ZEOF
bench() {
    local name="$1" src="$2" ref="$3"
    "$ZNC_BIN" "$src" -o /tmp/ci-bin --no-zagd --no-analyze --cpu=native >/dev/null 2>&1
    local best=99999
    for i in 1 2 3; do
        local st=$(date +%s%N); /tmp/ci-bin >/dev/null 2>&1; local en=$(date +%s%N)
        local ms=$(( (en-st)/1000000 )); [ $ms -lt $best ] && best=$ms
    done
    local refbest=""
    if [ -x "$ref" ]; then
        local rb=99999
        for i in 1 2 3; do
            local st=$(date +%s%N); "$ref" >/dev/null 2>&1; local en=$(date +%s%N)
            local ms=$(( (en-st)/1000000 )); [ $ms -lt $rb ] && rb=$ms
        done
        refbest=" vs gcc ${rb}ms"
    fi
    echo "  $name: zag ${best}ms$refbest"
}
bench lcg /tmp/ci-lcg.zag /tmp/bench/lcg-gcc
bench inc /tmp/ci-inc.zag ""
[ -f /tmp/fib38.zag ] && bench fib /tmp/fib38.zag /tmp/bench/fib-gcc
[ -f /tmp/allocbench.zag ] && bench alloc /tmp/allocbench.zag ""

if [ "${ZAG_CI_FIXPOINT:-0}" = "1" ]; then
    echo "== manual fixpoint (no timeouts; ~2x30-60min) =="
    ./znc selfhost/native/znc.zag -o "$LOG/znc-stage1" --no-analyze --no-foreground-cache --no-zagd > "$LOG/stage1.log" 2>&1 \
        && "$LOG/znc-stage1" selfhost/native/znc.zag -o "$LOG/znc-stage2" --no-analyze --no-foreground-cache --no-zagd > "$LOG/stage2.log" 2>&1 \
        && { cmp -s "$LOG/znc-stage1" "$LOG/znc-stage2" && echo "  FIXPOINT: byte-identical" || echo "  FIXPOINT MISMATCH"; }
fi
echo "ci-local done: $LOG"
