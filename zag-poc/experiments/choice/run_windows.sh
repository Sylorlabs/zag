#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
cp "$here/windows.zag" .
"$here/../../znc" windows.zag --no-zagd --no-zagd-profile --no-foreground-cache -o "$tmp/windows"
result="$("$tmp/windows")"
if [[ "$result" != $'11375\n228800' ]]; then
    printf 'Unexpected test output: %s\n' "$result" >&2
    exit 1
fi
printf 'Passed 11,375 cases and 228,800 window outputs.\n'
printf 'Saturating arithmetic counterexample verified.\n'
