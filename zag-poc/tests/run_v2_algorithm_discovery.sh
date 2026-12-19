#!/usr/bin/env bash
# Wave 5B: Automatic Algorithm & Representation Discovery Engine gate.
# Compiles and runs tests/freedom_algo_synth_test.zag natively with znc,
# verifying all 3 discovery engines, 15,629 differential equivalence cases,
# saturating arithmetic counterexamples, forged certificate rejection,
# and workload-driven representation/scan strategy flipping.
set -euo pipefail
cd "$(dirname "$0")/.."
compiler="${ZNC:-./znc}"
case "$compiler" in
  /*) ;;
  *) compiler="$PWD/${compiler#./}" ;;
esac
tmp="$(mktemp -d "${TMPDIR:-/tmp}/zag-algo-discovery.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

"$compiler" tests/freedom_algo_synth_test.zag -o "$tmp/algo_discovery" \
    --no-zagd --no-analyze --no-foreground-cache >"$tmp/build.log" 2>&1 || {
    cat "$tmp/build.log" >&2
    exit 1
}

"$tmp/algo_discovery" | tee "$tmp/run.log"
grep -q '^algorithm-discovery checks=26 diff_cases=16119 fail=0$' "$tmp/run.log"
echo "PASS algorithm discovery engine (26 checks, 16119 differential cases, 0 failures)"
