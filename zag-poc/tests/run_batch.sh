#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
znc=$(realpath "${ZNC:-$here/../znc}")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
printf 'name = "batch"\nversion = "0"\nedition = "2026"\n' > zag.mod
mkdir next
sed s/2026/2027/ zag.mod >next/zag.mod
cat >a.zag <<'ZAG'
fn add(x:i32) i32 { return x+1; }
fn twice(y:i32) i32 { if(y<1){return 11;} return y*2; }
fn main() i32 { return twice(add(20)); }
ZAG
sed 's/return x+1;/if(x==20){return 8;} return x+1;/' a.zag >b.zag
cp b.zag c.zag
cp a.zag d.zag
printf 'fn main() i32 { let wide:i64=7; return wide as i32; }\n' >wide.zag
cp a.zag e.zag
cp a.zag next/new.zag
cp a.zag f.zag
inputs=(a.zag b.zag c.zag d.zag wide.zag e.zag next/new.zag f.zag)
returns=(42 16 16 42 7 42 42 42)
"$znc" batch "${inputs[@]}" | tee report
test ! -e .zag-cache
test ! -e .zagd.semantic-ready
for name in a e f; do grep -qx "$name.zag reused=0 lowered=3" report; done
for name in b d; do grep -qx "$name.zag reused=2 lowered=1" report; done
grep -qx 'c.zag reused=3 lowered=0' report
grep -qx 'wide.zag fresh' report
grep -qx 'next/new.zag fresh' report
for i in "${!inputs[@]}"; do
    path=${inputs[$i]}
    "$znc" "$path" --no-zagd --no-foreground-cache -o "$path.fresh"
    cmp "$path.batch" "$path.fresh"
    rc=0
    "./$path.batch" || rc=$?
    test "$rc" -eq "${returns[$i]}"
done
refuse() {
    if "$znc" batch "$@" >log 2>&1; then echo "unexpected batch success $*" >&2; exit 1; fi
    test -s log
}
cp a.zag untouched.zag
refuse untouched.zag a.zag
cmp a.zag.batch a.zag.fresh
refuse untouched.zag untouched.zag
refuse untouched.zag --no-analyze
refuse untouched.zag --target arm64
refuse
ln -s missing untouched.zag.batch
refuse untouched.zag
test -L untouched.zag.batch
test ! -e missing
rm untouched.zag.batch
printf 'fn main() i32 { return missing_value; }\n' >bad.zag
cp a.zag first.zag
refuse first.zag bad.zag untouched.zag
grep -q missing_value log
cmp first.zag.batch a.zag.fresh
test ! -e bad.zag.batch
test ! -e untouched.zag.batch
head -c 65537 /dev/zero >large.zag
refuse large.zag
test ! -e large.zag.batch
many=()
for ((i=0;i<33;i++)); do cp a.zag "m$i.zag"; many+=("m$i.zag"); done
refuse "${many[@]}"
test ! -e m0.zag.batch
echo 'PASS foreground batch reuse, exact ELF, edition and fallback isolation, diagnostics, bounds and no overwrite'
