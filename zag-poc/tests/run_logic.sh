#!/usr/bin/env bash
# Native checked-source integration. All outputs go to a disposable project.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
znc=${ZNC:-$root/znc}
case "$znc" in /*) ;; *) znc="$PWD/$znc";; esac
choice="$root/experiments/choice"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
awk -f "$choice/verify.awk" "$choice/recipes.txt"
awk -f "$choice/trees.awk" > trees
awk -v source=1 -f "$choice/verify.awk" trees
awk -f "$choice/catalog.awk" trees | cmp - "$root/selfhost/logic_catalog.zag"
# A constant-one wire is legal in the circuit experiment and illegal in a source tree.
sed '5s/ 23$/ 12/' trees > damaged
if awk -v source=1 -f "$choice/verify.awk" damaged >/dev/null 2>&1; then exit 1; fi
cat > vote.zag <<'ZAG'
fn voter(x: i32, y: i32, z: i32) i32 {
    let v: i32 = ((x & y) | (x & z)) | (y & z);
    return v & (x ^ y);
}
fn full(x: i32, y: i32, z: i32) i32 {
    return ((x & y) | (x & z)) | (y & z);
}
fn repeated(x: i32, y: i32, z: i32) i32 {
    let v: i32 = ((x & y) | (x & z)) | (y & z);
    return (v & (x ^ y)) | v;
}
fn unchanged(x: i32, y: i32, z: i32) i32 { return x ^ z; }
fn excluded(x: i32, y: i32, z: i32) i32 { return (x + y) ^ z; }
fn calls(x: i32, y: i32, z: i32) i32 { return voter(x, y, z) ^ z; }
fn branch(x: i32, y: i32, z: i32) i32 {
    if (x == 0) { return y; }
    return z;
}
fn main() i32 {
    let i: i32 = 0;
    while (i < 4096) {
        let x: i32 = (i * 41291) ^ (0 - i);
        let y: i32 = (i * 7919) ^ 16843009;
        let z: i32 = 0 - (i * 3767);
        let expected: i32 = (x & y) | ((x | y) & z);
        if (full(x,y,z) != expected) { return 1; }
        if (voter(x,y,z) != (expected & (x ^ y))) { return 2; }
        if (repeated(x,y,z) != expected) { return 3; }
        i = i + 1;
    }
    if (full(170,204,240) != 232 || voter(170,204,240) != 96) { return 4; }
    return 0;
}
ZAG
cp vote.zag original
"$znc" check vote.zag --strict --advise-logic >advice
grep -q 'function=voter line=1 binding=v reference=232 care=102 chosen=240 source_ops=5 minimum_gates=0 result_wire=4' advice
grep -q 'function=full .*binding=return reference=232 care=255 chosen=232 .*minimum_gates=4' advice
grep -q 'function=repeated .*care=255 chosen=232' advice
grep -q 'suggestions=3 source_changes=false' advice
[[ ! -e .zagd.lock && ! -e .zagd.semantic-ready ]]
"$znc" vote.zag --no-zagd -o base >baseline
! grep -q 'logic-v1' baseline || exit 1
./base
"$znc" vote.zag --optimize-logic -o candidate >applied
grep -q 'replacements=3 source_changes=false' applied
./candidate
if cmp -s base candidate; then echo 'Expected a changed native artifact' >&2; exit 1; fi
"$znc" vote.zag --no-zagd -o restored >/dev/null
cmp base restored
cmp vote.zag original
sed 's/return v \& (x \^ y);/return v;/' vote.zag >changed.zag
"$znc" check changed.zag --advise-logic >changed
grep -q 'function=voter .*care=255 chosen=232' changed
echo 'fn bad(x:i32,y:i32,z:i32) i32 { return missing & x; }' >bad.zag
if "$znc" check bad.zag --advise-logic >log 2>&1; then exit 1; fi
grep -q missing log
if grep -q logic-v1 log; then exit 1; fi
for args in 'check vote.zag --optimize-logic' 'vote.zag --advise-logic' \
        'vote.zag --optimize-logic --target arm64' 'vote.zag --optimize-logic --emit-obj' \
        'vote.zag --optimize-logic --safety=checked' 'bad.zag --optimize-logic'; do
    # Split only the literal argument lists above.
    if "$znc" $args -o rejected >log 2>&1 || [[ -e rejected ]]; then
        echo "Expected rejection without output: $args" >&2
        exit 1
    fi
done
echo 'logic: independent minimum check, exact masks, edit invalidation, native replay and negative controls passed'
# Select a specific function and keep the remainder as written.
"$znc" check vote.zag --advise-logic --logic-only=voter >one
grep -q 'expression=z observed=96' one
grep -q 'suggestions=1 ' one
"$znc" vote.zag --optimize-logic --logic-only=voter -o chosen >one
grep -q 'replacements=1 ' one
./chosen
for filter in '--logic-only=missing' '--logic-only=branch' '--logic-only=' \
              '--logic-only=voter --logic-only=full' '--logic-only'; do
    if "$znc" vote.zag --optimize-logic $filter -o refused >log 2>&1 || [[ -e refused ]]; then
        echo "Unexpected selection: $filter" >&2
        exit 1
    fi
done

# Test an imported module, dependent locals, and an effectful call. Only the
# eligible root body may change, and the effectful caller must still print.
cat > lib.zag <<'ZAG'
fn imported(x:i32,y:i32,z:i32) i32 { return (x & y) | x; }
ZAG
cat > many.zag <<'ZAG'
@import("lib.zag")
fn chain(x:i32,y:i32,z:i32) i32 {
    let a:i32 = (x ^ y) | (z & y);
    let b:i32 = a & x;
    let c:i32 = b ^ b;
    return c | z;
}
fn effect(x:i32,y:i32,z:i32) i32 {
    _zag_print_i32(x);
    return (x ^ x) | z;
}
fn main() i32 {
    if (imported(23,2,5) != 23) { return 1; }
    if (effect(17,3,9) != 9) { return 2; }
    if (chain(4,2,17) != 17) { return 3; }
    return 0;
}
ZAG
"$znc" many.zag --optimize-logic -o many >applied
grep -q 'function=chain .*binding=body .*expression=z observed=240' applied
grep -q 'replacements=1 ' applied
[[ $(./many) == 17 ]]

cat > scripted.zag <<'ZAG'
script;
fn reduce(x:i32,y:i32,z:i32) i32 {
    let a:i32 = (x ^ y) | z;
    let b:i32 = a ^ a;
    return x | b;
}
_zag_print_i32(reduce(42,21,9));
ZAG
"$znc" check scripted.zag --advise-logic >advice
grep -q 'function=reduce .*expression=x observed=170' advice
"$znc" scripted.zag --optimize-logic --logic-only=reduce -o script-app >applied
grep -q 'replacements=1 ' applied
[[ $(./script-app) == 42 ]]

# Construct all zero-preserving functions independently in algebraic normal
# form. Force a redundant tail so every row must rewrite. One call per
# function evaluates all eight assignments simultaneously, including a
# second run where the high 24 bits are set.
awk '
BEGIN {
    m[1]="x"; m[2]="y"; m[3]="(x & y)"; m[4]="z"
    m[5]="(x & z)"; m[6]="(y & z)"; m[7]="((x & y) & z)"
    for (t=0;t<256;t+=2) {
        expr="0"
        for (row=0;row<8;row++) v[row]=int(t/(2^row))%2
        for (k=1;k<=4;k*=2) for (row=0;row<8;row++)
            if (int(row/k)%2) v[row]=(v[row]+v[row-k])%2
        for (row=1;row<8;row++) if(v[row]) expr="(" expr " ^ " m[row] ")"
        print "fn rule" t "(x:i32,y:i32,z:i32) i32 { return " expr " ^ (x ^ x); }"
    }
    print "fn main() i32 {"
    for (t=0;t<256;t+=2) {
        print "    if (rule" t "(170,204,240) != " t ") { return 1; }"
        print "    if (rule" t "(0-86,0-52,0-16) != (0 + " t " - " (t>=128?256:0) ")) { return 2; }"
    }
    print "    return 0;\n}"
}' > all.zag
"$znc" all.zag --optimize-logic -o all >applied
grep -q 'replacements=128 ' applied
./all
echo 'logic: all 128 source minima executed, selection, Script, imports and dependent bindings passed'
