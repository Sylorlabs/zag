#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
: "${ZNC:=./znc}"
case "$(uname -s):$(uname -m)" in
    Linux:x86_64|Linux:amd64) ;;
    *) printf '%s\n' 'skip: modular square experiment targets Linux x86-64'; exit 0 ;;
esac
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fixture=tests/fixtures/modular_square_loops.zag
"$ZNC" "$fixture" -o "$work/ordinary" --no-zagd --no-analyze --no-foreground-cache
"$ZNC" "$fixture" -o "$work/optimized" --experimental-affine-loops \
    --no-zagd --no-analyze --no-foreground-cache >"$work/build"
grep -qx 'znc: experimental affine loops transformed=4' "$work/build"
"$work/ordinary"
"$work/optimized"
timeout 5 "$work/optimized" full-range
printf '%s\n' 'ok: modular squaring and observable counter match the scalar reference'
