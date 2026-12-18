#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
znc=$(realpath "${ZNC:-$here/../znc}")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
flags=(--no-zagd --no-foreground-cache)
# Independent exhaustive DAG enumeration. No care pruning, liveness or
# last-wire restriction. Costs 5 mean only that the minimum exceeds four.
cat >cases <<'CASES'
0000000000000000 0 65535 0
1111111111111111 65535 65535 0
0101010101010101 43690 65535 0
0000000011111111 65280 65535 0
0110100110010110 27030 65535 3
0000000000000001 32768 65535 3
1001011001101001 38505 65535 4
0010110001001000 4660 65535 5
1011010110011010 22957 65535 5
0111001101011111 64206 65535 5
1110101011001000 4951 65535 5
0110000111101001 38790 65535 5
0000000011111110 32512 65535 4
1000100010001000 4369 65535 2
1000010000010010 18465 65535 5
1110101011000100 9047 65535 5
1100110011001100 13107 65535 1
0101010110101010 21930 65535 1
0000010100000101 41120 65535 1
0000000000110011 52224 65535 1
0011111100111111 64764 65535 1
0100010001000100 8738 65535 2
0101101010101010 21850 65535 2
0110011010011001 39270 65535 2
0000001100110011 52416 65535 2
0110111101101111 63222 65535 2
0011100000111000 7196 65535 3
0000011000001010 20576 65535 3
0101000101010001 35466 65535 3
0000000100000011 49280 65535 3
1100001100001111 61635 65535 3
0100101101111000 7890 65535 4
0001001100110010 19656 65535 4
0000000001111110 32256 65535 4
0011001100101101 46284 65535 4
0000010101100111 59040 65535 4
???????????????? 0 0 0
01??01??01??01?? 8738 13107 0
?11010011?001?10 20886 56830 5
???0110100?1?1?? 10416 11256 4
1010????0110?01? 17925 28431 4
11?0?0?1?1?00101 41603 64171 5
CASES
python3 - <<'PY'
w = [0,65535,43690,52428,61680,65280]
cost = [5]*65536
for v in w:
    cost[v] = 0
def visit(n):
    for i,x in enumerate(w):
        for y in w[:i+1]:
            for t in (x&y,x|y,x^y):
                cost[t] = min(cost[t],n)
                if n<4 and t not in w:
                    w.append(t)
                    visit(n+1)
                    w.pop()
visit(1)
counts = [cost.count(i) for i in range(6)]
if counts != [6,22,126,691,3181,61510]:
    raise RuntimeError(counts)
for line in open('cases'):
    p,want,care,c = line.split()
    a=sum(1<<i for i,b in enumerate(p) if b=='1')
    m=sum(1<<i for i,b in enumerate(p) if b!='?')
    if (a,m,min(cost[x] for x in range(65536) if ((x^a)&m)==0)) != tuple(map(int,(want,care,c))):
        raise RuntimeError(p)
print('Independent four-input classes',counts)
PY
i=0
echo 'fn main() i32 {' >main
while read -r p want care cost; do
    i=$((i+1))
    "$znc" synthesize-logic4 "$p" >out
    "$znc" synthesize-logic4 "$p" >again
    cmp out again
    gates=$(awk '/^    let /{n++} END{print n+0}' out)
    if ((cost<=4)); then test "$gates" -eq "$cost"; else test "$gates" -gt 4; test "$gates" -le 13; fi
    sed "s/logic_completed/rule$i/g" out >>all.zag
    # Each 16-bit half of the arguments covers all rows in parallel.
    printf '    if(((rule%d(43690,52428,61680,65280)^%d)&%d)!=0){return %d;}\n' "$i" "$want" "$care" "$i" >>main
    printf '    if(((logic_complete4_i32("%s",43690,52428,61680,65280)^%d)&%d)!=0){return %d;}\n' "$p" "$want" "$care" "$((i+64))" >>main
done < cases
echo '    return 0; }' >>main
cat main >>all.zag
"$znc" all.zag --complete-logic "${flags[@]}" -o all
./all
cat >side.zag <<'ZAG'
fn mark(p:*i32,x:i32) i32 { p.*=p.*+1;return x; }
fn main() i32 {
    let n:i32=0;
    let x:i32=logic_complete4_i32("0000000011111111",mark(&n,1),mark(&n,2),mark(&n,3),mark(&n,42));
    if(n!=4||x!=42){return 1;}
    return 0;
}
ZAG
"$znc" side.zag --complete-logic "${flags[@]}" -o side
./side
printf 'script;\n_zag_print_i32(logic_complete4_i32("0000000011111111",1,2,3,42));\n' >simple.zag
"$znc" simple.zag --complete-logic "${flags[@]}" -o simple
test "$(./simple)" = 42
for pattern in 'xxxxxxxxxxxxxxxx' '00000000' '11111111111111111'; do
    if "$znc" synthesize-logic4 "$pattern" >out 2>err; then exit 1; fi
    test ! -s out
done
for args in '"????????????????",1,2,3' '"????????",1,2,3,4' '"????????????????",1,2,3,"oops"' '"????????????????",1,2,3,4,5'; do
    printf 'fn main() i32 { return logic_complete4_i32(%s); }\n' "$args" >bad.zag
    if "$znc" bad.zag --complete-logic "${flags[@]}" -o bad >log 2>&1; then exit 1; fi
    test ! -e bad
done
echo "PASS four-input logic: $i contracts, exact small minima, split fallback, native and Script"
