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
awk -f "$choice/catalog.awk" "$choice/recipes.txt" | cmp - "$root/selfhost/logic_catalog.zag"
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
