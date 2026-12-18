#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
compiler=$(realpath "${ZNC:-./znc}")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
"$compiler" tests/owner_oracle.zag --no-zagd --no-analyze --no-foreground-cache -o "$tmp/oracle"
cd "$tmp"
printf 'name = "owners"\nversion = "0"\nedition = "2027"\n' > zag.mod
for n in 2 8 24; do
    {
        for ((i=n;i>0;i--)); do
            printf 'fn stage%d() *u8 { return stage%d(); }\n' "$i" "$((i-1))"
        done
        printf 'fn stage0() *u8 { unsafe { return _zag_malloc(32) as *u8; } }\n'
    } >"reverse$n.zag"
    tac "reverse$n.zag" >"forward$n.zag"
done
cat >contracts.zag <<'ZAG'
fn pass(p:*mut u8) *mut u8 @consumes @returns_owner { return p; }
fn copy(p:*mut u8) *mut u8 @consumes @returns_owner { let q:*mut u8=p; return q; }
fn owned() *mut u8 { unsafe { return _zag_malloc(8) as *mut u8; } }
fn plain() i32 { return 2; }
fn mixed(x:i32,p:*mut u8) *mut u8 { if(x==0){return p;} return owned(); }
fn recurse(x:i32) *mut u8 { if(x==0){return owned();} return recurse(x-1); }
ZAG
cat >cycle.zag <<'ZAG'
fn left() *mut u8 { return right(); }
fn right() *mut u8 { return left(); }
ZAG
./oracle *.zag
echo 'PASS owner summary equality with full iteration in both declaration orders, cycles and contracts'
cat >join.zag <<'ZAG'
fn probe(x:i32) i32 {
    unsafe {
        let p:*u8=_zag_malloc(8) as *u8;
        if(x==1){_zag_free(p);return 3;}
        p[0]=4;
        let y:i32=p[0] as i32;
        _zag_free(p);
        return y;
    }
}
fn main() i32 { if(probe(1)!=3 || probe(0)!=4){return 1;}return 0; }
ZAG
"$compiler" join.zag --no-zagd --no-analyze --no-foreground-cache -o join
./join
sed 's/_zag_free(p);return 3;/_zag_free(p);/' join.zag >bad.zag
if "$compiler" bad.zag --no-zagd --no-analyze --no-foreground-cache -o bad >log 2>&1; then exit 1; fi
grep -Ei 'after free|after move or release|double free' log
test ! -e bad
echo 'PASS terminal and continuing ownership paths'
