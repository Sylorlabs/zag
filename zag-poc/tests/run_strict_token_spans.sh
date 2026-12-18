#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
compiler=${ZNC:-./znc}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/zag-strict-spans.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
"$compiler" tests/strict_token_spans.zag -o "$tmp/spans" \
    --no-zagd --no-analyze --no-foreground-cache
"$tmp/spans"
matched=0
for file in selfhost/lex.zag selfhost/parse.zag selfhost/native/znc.zag \
    selfhost/native/ncodegen.zag selfhost/typed.zag; do
    result=$("$tmp/spans" "$file")
    echo "$file: $result"
    if [ "$result" = "strict spans match" ]; then matched=$((matched + 1)); fi
done
if [ "$matched" -lt 3 ]; then
    echo "strict token path was exercised on too few compiler modules" >&2
    exit 1
fi
