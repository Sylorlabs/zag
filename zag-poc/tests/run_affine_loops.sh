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

# Observe the final live state, accumulated XOR and loop counter after a
# million steps. The constants below come from an independent iterative oracle.
cat > "$work/xor.zag" <<'ZAG'
fn step(seed: u64) u64 {
    let a: u64 = seed ^ (seed << 13);
    let b: u64 = a ^ (a >> 7);
    let c: u64 = b ^ (b << 17);
    return c;
}
fn fold(seed: u64) i32 {
    let state: u64 = seed;
    let sum: u64 = 0;
    let i: i32 = 0;
    while (i < 1000000) {
        state = step(state);
        sum = sum ^ state;
        i = i + 1;
    }
    if (state != 7290476056423008982) { return 1; }
    if (sum != 2955551193493477839) { return 2; }
    if (i != 1000000) { return 3; }
    return 0;
}
fn main() i32 { return fold(88172645463325252); }
ZAG
compile "$work/xor.zag" -o "$work/xor"
"$work/xor"
"$ZNC" view "$work/xor.zag" --level native --no-zagd --no-analyze >"$work/xor-view.log"
grep -qx '// affine-loops=1' "$work/xor-view.log"

# A call that prints once per trip must retain its observable effects.
sed -e '/^fn step(seed: u64) u64 {/a\    print_str(".");' \
    -e 's/1000000/4096/g' \
    -e '/if (state != /d' -e '/if (sum != /d' "$work/xor.zag" >"$work/xor-effect.zag"
compile "$work/xor-effect.zag" -o "$work/xor-effect"
"$work/xor-effect" >"$work/effect-output"
test "$(wc -c <"$work/effect-output")" -eq 4096
"$ZNC" view "$work/xor-effect.zag" --level native --no-zagd --no-analyze >"$work/xor-effect-view.log"
grep -qx '// affine-loops=0' "$work/xor-effect-view.log"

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
