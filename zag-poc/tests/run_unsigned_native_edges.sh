#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
compiler=$(realpath "${ZNC:-$here/../znc}")
target=()
if [[ $(uname -s):$(uname -m) == Darwin:arm64 ]]; then target=(--target macos-arm64); fi
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
cat >main.zag <<'ZAG'
fn div(a:u64,b:u64) u64 {return a/b;}
fn rem(a:u64,b:u64) u64 {return a%b;}
fn lt(a:u64,b:u64) bool {return a<b;}
fn le(a:u64,b:u64) bool {return a<=b;}
fn gt(a:u64,b:u64) bool {return a>b;}
fn ge(a:u64,b:u64) bool {return a>=b;}
fn literal_left(a:u64) bool {return 1<a;}
fn rightshift(a:u64,b:i32) u64 {return a>>b;}
fn main() i32 {
    let max:u64=18446744073709551615;
    let mid:u64=9223372036854775808;
    if (div(max,2)!=9223372036854775807) {return 1;}
    if (rem(max,2)!=1) {return 2;}
    if (div(max,mid)!=1 || rem(max,mid)!=9223372036854775807) {return 3;}
    if (div(mid,max)!=0 || rem(mid,max)!=mid) {return 4;}
    if (div(max,max)!=1 || rem(max,max)!=0) {return 5;}
    if (!lt(1,mid)||!le(1,mid)||!gt(mid,1)||!ge(mid,1)) {return 6;}
    if (lt(mid,1)||le(mid,1)||gt(1,mid)||ge(1,mid)) {return 7;}
    if (lt(max,max)||!le(max,max)||gt(max,max)||!ge(max,max)) {return 8;}
    if (!literal_left(max)||!literal_left(mid)||literal_left(1)) {return 9;}
    if (rightshift(max,63)!=1 || rightshift(mid,63)!=1) {return 10;}
    return 0;
}
ZAG
for edition in 2026 2027; do
    printf 'name = "unsigned"\nversion = "0"\nedition = "%s"\n' "$edition" > zag.mod
    "$compiler" main.zag "${target[@]}" --no-zagd --no-analyze --no-foreground-cache -o main
    ./main
done
printf 'name = "unsigned"\nversion = "0"\nedition = "2027"\n' > zag.mod
for dst in i32 i8 u32 u8; do
    printf 'fn narrow(a:u64) %s {return a as %s;} fn main() i32 {let n:%s=narrow(18446744073709551615); if(n==0){return 7;}return 8;}\n' "$dst" "$dst" "$dst" >narrow.zag
    "$compiler" narrow.zag "${target[@]}" --no-zagd --no-analyze --no-foreground-cache -o narrow
    status=0
    ./narrow >stdout 2>stderr || status=$?
    test "$status" -eq 1
    grep -Fxq 'zag safety: integer narrowing conversion out of range' stderr
done
echo 'PASS unsigned native high-bit operations and full-value narrowing traps'
