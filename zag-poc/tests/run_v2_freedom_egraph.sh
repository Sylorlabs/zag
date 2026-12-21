#!/usr/bin/env bash
# Wave 5A gate: compile and execute the pure-Zag Freedom-Space E-Graph Core
# and Independent Proof-Certificate Verifier test suite with znc.
set -euo pipefail
cd "$(dirname "$0")/.."

ZNC=${ZNC:-./znc}
case "$ZNC" in /*) ;; *) ZNC="$PWD/${ZNC#./}";; esac

if [ ! -x "$ZNC" ]; then
  echo "run_v2_freedom_egraph: compiler not found or not executable: $ZNC" >&2
  exit 1
fi

tmp=$(mktemp -d "${TMPDIR:-/tmp}/zag-v2-freedom-egraph.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

flags=(--no-zagd --no-zagd-profile --no-foreground-cache)

echo "== Wave 5A: Freedom-Space E-Graph Core & Proof Verifier =="
echo "   compiler: $ZNC"

# 1. Type-check and compile the selfhost module + test harness natively
"$ZNC" check tests/freedom_egraph_test.zag "${flags[@]}"
"$ZNC" tests/freedom_egraph_test.zag "${flags[@]}" -o "$tmp/freedom_egraph_test"
chmod +x "$tmp/freedom_egraph_test"

# 2. Execute the native test binary and verify all assertions pass
"$tmp/freedom_egraph_test" | tee "$tmp/test.log"

grep -q '──── v2 freedom-egraph: pass=26 fail=0 ────' "$tmp/test.log"
echo "  ok  all 26 Wave 5A freedom-egraph & proof-verifier assertions passed"
