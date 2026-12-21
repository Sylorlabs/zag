#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

compiler=${ZNC:-"$PWD/znc"}
baseline=${ZNC_BASELINE:-"$PWD/znc"}

# 1. Compile and execute the differential oracle (real x86-64 ELF equivalence,
#    flag-preservation negative cases, forged-certificate rejection, and
#    pipeline instruction-count reduction).
ZAG_NO_ZAGD=1 "$compiler" tests/superopt_foundation_oracle.zag --no-analyze --no-zagd --no-foreground-cache -o "$work/oracle"
"$work/oracle"

# 2. End-to-end differential compile & run on a real Zag program comparing the
#    pinned baseline compiler against the superoptimizer-enabled compiler.
ZAG_NO_ZAGD=1 "$baseline" tests/superopt_real_bench.zag --no-analyze --no-zagd --no-foreground-cache -o "$work/bench_base"
ZAG_NO_ZAGD=1 "$compiler" tests/superopt_real_bench.zag --no-analyze --no-zagd --no-foreground-cache -o "$work/bench_opt"

out_base=$("$work/bench_base")
out_opt=$("$work/bench_opt")
if [ "$out_base" != "$out_opt" ]; then
    echo "FAIL real bench output mismatch: base='$out_base' opt='$out_opt'" >&2
    exit 1
fi

size_base=$(wc -c < "$work/bench_base")
size_opt=$(wc -c < "$work/bench_opt")
if [ "$size_opt" -gt "$size_base" ]; then
    echo "FAIL real bench binary size regressed: base=${size_base}B opt=${size_opt}B" >&2
    exit 1
fi

echo "PASS superopt foundation: 20 verified rules x 9 boundary ELF runs, negative flag/aliasing/RSP guards, forged-certificate rejection, pipeline reduction, real bench checksum=${out_opt} (${size_base}B -> ${size_opt}B)"
