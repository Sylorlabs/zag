#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
root=$PWD
znc=$(realpath "${ZNC:-$root/znc}")

if [[ ! -x "$znc" ]]; then
    echo "FAIL: znc compiler binary not found or not executable at $znc" >&2
    exit 1
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

flags=(--no-zagd --no-foreground-cache --no-analyze)

# Static architecture check: zero background daemon, zero network/cloud dependency.
if grep -En 'zagd|net_rt|http://|https://' selfhost/freedom_laws.zag; then
    echo "FAIL: freedom_laws.zag must have zero background daemon or cloud/network dependency" >&2
    exit 1
fi

# Compile and run the pure-Zag freedom laws test suite.
"$znc" check tests/freedom_laws_test.zag "${flags[@]}"
"$znc" tests/freedom_laws_test.zag "${flags[@]}" -o "$tmp/freedom_laws_test"

"$tmp/freedom_laws_test" > "$tmp/run1.out"
"$tmp/freedom_laws_test" > "$tmp/run2.out"

# Verify deterministic output across independent executions.
cmp "$tmp/run1.out" "$tmp/run2.out"
cat "$tmp/run1.out"

grep -q 'freedom_laws_test: passed=' "$tmp/run1.out"
grep -q 'failed=0' "$tmp/run1.out"

echo "PASS: Wave 5C freedom_laws_test (ambiguity counterexamples, verified law discovery, amortized O(1) compact law table)"
