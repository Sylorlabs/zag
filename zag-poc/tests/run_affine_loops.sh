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
cmp "$work/plain" "$work/affine"
"$work/plain"
"$work/affine"
timeout 5 "$work/plain" full-range

cp tests/fixtures/affine_loops.zag "$work/cache.zag"
affine_view() {
    "$ZNC" view "$work/cache.zag" --level native --no-zagd --no-analyze "$@"
}
affine_view >"$work/view.log"
grep -qx '// affine-loops=5' "$work/view.log"
for disabled in --debug --hot --vectorize=on; do
    affine_view "$disabled" >"$work/view-disabled.log"
    grep -qx '// affine-loops=0' "$work/view-disabled.log"
done

compile_cached() {
    "$ZNC" "$work/cache.zag" --no-zagd --no-analyze --cache-report "$@"
}
compile_cached -o "$work/cold" >"$work/cold.log"
compile_cached -o "$work/warm" >"$work/warm.log"
grep -q 'MISS stored machine code and data; lowering_calls=1' "$work/cold.log"
grep -q 'HIT revalidated machine code and data; codegen skipped; lowering_calls=0' "$work/warm.log"
cmp "$work/plain" "$work/cold"
cmp "$work/cold" "$work/warm"
timeout 5 "$work/warm" full-range

# The debug request lowers the same source through the iterative route.
# A warm affine cache entry must not be reused for this build.
compile_cached --debug -o "$work/debug-cold" >"$work/debug-cold.log"
compile_cached --debug -o "$work/debug-warm" >"$work/debug-warm.log"
grep -q 'MISS stored machine code and data; lowering_calls=1' "$work/debug-cold.log"
grep -q 'HIT revalidated machine code and data; codegen skipped; lowering_calls=0' "$work/debug-warm.log"
cmp "$work/debug-cold" "$work/debug-warm"
"$work/debug-warm"

compile tests/fixtures/affine_loops_refusals.zag -o "$work/refuse-plain"
compile tests/fixtures/affine_loops_refusals.zag -o "$work/refuse-experiment" \
    --experimental-affine-loops >"$work/refuse.log"
grep -qx 'znc: experimental affine loops transformed=0' "$work/refuse.log"
cmp "$work/refuse-plain" "$work/refuse-experiment"
"$work/refuse-experiment" >"$work/side-effects"
test "$(grep -cx 'observable' "$work/side-effects")" = 3

reject_combination() {
    if compile "$@" -o "$work/unsupported" --experimental-affine-loops \
        >"$work/unsupported.log" 2>&1; then
        echo "unexpectedly accepted experimental affine loops with $*" >&2
        exit 1
    fi
    test ! -e "$work/unsupported"
    grep -q -- '--experimental-affine-loops requires ' "$work/unsupported.log"
}

for disabled in --vectorize=on --target=arm64 --debug; do
    reject_combination tests/fixtures/affine_loops.zag "$disabled"
done

# Machine safety modes require edition 2027. Use a source valid in those
# modes so the affine gate, rather than the edition preflight, refuses it.
printf 'name = "affine-safety-control"\nedition = "2027"\n' > "$work/zag.mod"
printf 'fn main() i32 { return 0; }\n' > "$work/safety-control.zag"
reject_combination "$work/safety-control.zag"
for disabled in --safety=checked --sanitize=memory; do
    compile "$work/safety-control.zag" "$disabled" -o "$work/safety-control"
    "$work/safety-control"
    reject_combination "$work/safety-control.zag" "$disabled"
done
printf '%s\n' 'ok: default affine lowering, cache modes, observable counter, and refusal boundaries'
