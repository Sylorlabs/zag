#!/usr/bin/env bash
# Wave 7A: Performance-First Freedom-Space ZIR Pass Verification Gate
set -euo pipefail
cd "$(dirname "$0")/.."

ZNC=${ZNC:-./znc}
case "$ZNC" in
    /*) ;;
    *) ZNC="$PWD/${ZNC#./}" ;;
esac
if [ ! -x "$ZNC" ]; then
    echo "v2-zir-freedom-pass: missing compiler executable: $ZNC" >&2
    exit 2
fi

tmp=$(mktemp -d "${TMPDIR:-/tmp}/zag-v2-zfp.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

"$ZNC" tests/zir_freedom_pass_test.zag -o "$tmp/zir_freedom_pass_test" \
    --no-zagd --no-analyze --no-foreground-cache >"$tmp/build.log" 2>&1

"$tmp/zir_freedom_pass_test" | tee "$tmp/run.log"
grep -Fq 'v2-zir-freedom-pass pass=11 fail=0' "$tmp/run.log"
