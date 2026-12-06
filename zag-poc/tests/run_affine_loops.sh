#!/usr/bin/env bash
# Positive tests execute both paths against a separate scalar implementation.
# Negative tests require the optimizer to leave the actual artifact unchanged.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${ZNC:=./znc}"
case "$(uname -s):$(uname -m)" in
    Linux:x86_64|Linux:amd64) ;;
    *) printf '%s\n' 'skip: affine experiment targets Linux x86-64'; exit 0 ;;
esac

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
compile() {
    "$ZNC" "$@" --no-zagd --no-analyze --no-foreground-cache
}

compile tests/fixtures/affine_loops.zag -o "$work/plain"
compile tests/fixtures/affine_loops.zag -o "$work/affine" --experimental-affine-loops >"$work/build.log"
grep -qx 'znc: experimental affine loops transformed=5' "$work/build.log"
"$work/plain"
"$work/affine"
timeout 5 "$work/affine" full-range

compile tests/fixtures/affine_loops_refusals.zag -o "$work/refuse-plain"
compile tests/fixtures/affine_loops_refusals.zag -o "$work/refuse-experiment" \
    --experimental-affine-loops >"$work/refuse.log"
grep -qx 'znc: experimental affine loops transformed=0' "$work/refuse.log"
cmp "$work/refuse-plain" "$work/refuse-experiment"
"$work/refuse-experiment" >"$work/side-effects"
test "$(grep -cx 'observable' "$work/side-effects")" = 3

for disabled in --safety=checked --sanitize=memory --vectorize=on --target=arm64 --debug; do
    if compile tests/fixtures/affine_loops.zag -o "$work/unsupported" \
        --experimental-affine-loops "$disabled" >"$work/unsupported.log" 2>&1; then
        echo "unexpectedly accepted experimental affine loops with $disabled" >&2
        exit 1
    fi
    test ! -e "$work/unsupported"
    grep -q -- '--experimental-affine-loops requires ' "$work/unsupported.log"
done
printf '%s\n' 'ok: affine runtime/static equivalence, observable counter, and refusal boundaries'
