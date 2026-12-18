#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(realpath "$here/../../..")
znc=$(realpath "${ZNC:-$root/znc}")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
flags=(--no-zagd --no-zagd-profile --no-foreground-cache --no-analyze)
cd "$root"
"$znc" experiments/choice/session/replay.zag "${flags[@]}" -o "$tmp/replay"
cd "$tmp"
cat >base.zag <<'ZAG'
fn add(x:i32) i32 { return x+2; }
fn scale(y:i32) i32 { return y*2; }
fn main() i32 { return scale(add(19)); }
ZAG
cp base.zag repeat.zag
sed 's/x+2/x+3/' base.zag >body.zag
sed 's/19/20/' body.zag >caller.zag
sed 's/return x+3;/if(x<0){return 0;} return x+3;/' caller.zag >branch.zag
sed 's/y\*2/y\/2/' branch.zag >shift.zag
sed 's/y\/2/y\/3/' shift.zag >divide.zag
sed 's/y\/3/y%3/' divide.zag >remainder.zag
sed 's/add(/inc(/g' remainder.zag >rename.zag
sed 's/return y%3/return y+2/' rename.zag >plus.zag
printf 'fn main() i32 { let wide:i64=7; return wide as i32; }\n' >wide.zag
cp plus.zag reset.zag
cp reset.zag stable.zag
{
    printf 'fn step0(x:i32) i32 { return x+1; }\n'
    for ((i=1;i<100;i++)); do
        printf 'fn step%d(x:i32) i32 { return step%d(x)+1; }\n' "$i" "$((i-1))"
    done
    printf 'fn main() i32 { return step99(0); }\n'
} >chain.zag
sed 's/^fn step50(.*+1;/fn step50(x:i32) i32 { return step49(x)+2;/' chain.zag >changed.zag
sed 's/^fn step50(.*+1;/fn step50(x:i32) i32 { return step48(x)+1;/' chain.zag >redirect.zag
sed 's/return x+1;/if(x<1){return 4;} return x+1;/' chain.zag >grow.zag
cp chain.zag shrink.zag
cp chain.zag chain_again.zag
sed 's/return y%3;/if(y==0){return 2;} return y%3;/' remainder.zag >nested.zag
sed 's/if(x<0){return 0;} //' nested.zag >earlier.zag
cp nested.zag restored.zag
cp remainder.zag trap.zag
cat >order.zag <<'ZAG'
fn first(x:i32) i32 { return x+2; }
fn later(y:i32) i32 { let a:i32=y+8; let b:i32=y+3; return a-b; }
fn main() i32 { return later(first(2))+10; }
ZAG
sed 's/return x+2;/if(x<0){return 2;} return x+2;/;s/return a-b;/return b-a;/' order.zag >swap.zag
sed 's/return b-a;/return a-b;/' swap.zag >undo.zag
names=(base repeat body caller branch shift divide remainder rename plus wide reset stable chain changed redirect chain_again grow shrink trap nested earlier restored order swap undo)
results=(42 42 44 46 46 11 7 2 2 25 7 25 25 100 101 99 100 103 100 2 2 2 2 15 5 15)
src=()
for name in "${names[@]}"; do
    src+=("$name.zag")
    "$znc" "$name.zag" "${flags[@]}" -o "$name.fresh"
done
./replay "${src[@]}" | tee report
for i in "${!names[@]}"; do
    name=${names[$i]}
    if [[ $name == wide ]]; then
        grep -qx 'wide.zag rejected' report
        test ! -e wide.zag.session
        continue
    fi
    cmp "$name.fresh" "$name.zag.session"
    rc=0
    "./$name.zag.session" || rc=$?
    test "$rc" -eq "${results[$i]}"
done
for name in base divide rename plus reset trap order; do
    grep -qx "$name.zag reused=0 lowered=3" report
done
for name in repeat stable; do
    grep -qx "$name.zag reused=3 lowered=0" report
done
for name in body caller branch shift remainder nested earlier restored undo; do
    grep -qx "$name.zag reused=2 lowered=1" report
done
grep -qx 'swap.zag reused=1 lowered=2' report
grep -qx 'chain.zag reused=0 lowered=101' report
for name in changed redirect chain_again grow shrink; do
    grep -qx "$name.zag reused=100 lowered=1" report
done
echo 'session: exact instruction, data, ELF, exit status and invalidation checks passed'
