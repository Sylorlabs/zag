#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
znc=$(realpath "${ZNC:-$root/znc}")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
flags=(--no-zagd --no-foreground-cache --no-analyze)
"$znc" tests/logic_preference_unit.zag "${flags[@]}" -o "$tmp/unit"
"$tmp/unit" > "$tmp/results"
# The independently enumerated and verified catalog gives each complete
# function's minimum cost and the stable tie order.
awk -f experiments/choice/verify.awk experiments/choice/recipes.txt
python3 - experiments/choice/recipes.txt "$tmp/results" <<'PY'
import sys
rows = [tuple(map(int, line.split()[:2])) for line in open(sys.argv[1])]
assert len(rows) == 256 and len(dict(rows)) == 256
seen = set()
for line in open(sys.argv[2]):
    p, pref, mode, result, gates = line.split()
    result, gates = int(result), int(gates)
    assert (p, mode) not in seen
    seen.add((p, mode))
    want = sum(1 << i for i, c in enumerate(p) if c == '1')
    care = sum(1 << i for i, c in enumerate(p) if c != '?')
    preferred = sum(1 << i for i, c in enumerate(pref) if c == '1')
    mask = sum(1 << i for i, c in enumerate(pref) if c != '?')
    candidates = [(cost, ((t ^ preferred) & mask).bit_count(), order, t)
                  for order, (t, cost) in enumerate(rows) if not ((t ^ want) & care)]
    cost, _, _, table = min(candidates)
    assert (result, gates) == (table, cost), (p, pref, result, gates, table, cost)
assert len(seen) == 6561 * 5
print("PASS 32805 independently ranked partial specifications")
PY
cd "$tmp"
cat > sample.zag <<'ZAG'
fn mark(p:*i32,v:i32) i32 { p.*=p.*+1;return v; }
fn main() i32 {
    let n:i32=0;
    let v:i32=logic_complete_prefer_i32("????????","01010101",mark(&n,42),mark(&n,7),mark(&n,9));
    if(v!=42||n!=3){return 1;}
    return 0;
}
ZAG
"$znc" sample.zag --complete-logic "${flags[@]}" -o sample
./sample
printf 'script;\n_zag_print_i32(logic_complete_prefer_i32("????????","01010101",42,7,9));\n' > script.zag
"$znc" script.zag --complete-logic "${flags[@]}" -o script
test "$(./script)" = 42
"$znc" synthesize-logic-prefer '????????' '01010101' > generated.zag
"$znc" synthesize-logic-prefer '????????' '01010101' > again.zag
cmp generated.zag again.zag
cat >> generated.zag <<'ZAG'
fn main() i32 { if(logic_completed(42,7,9)!=42){return 1;}return 0; }
ZAG
"$znc" generated.zag "${flags[@]}" -o generated
./generated
for args in '"????????","000",1,2,3' '"00000000","0???????",1,2,3' '"????????","x???????",1,2,3' '"????????",p,1,2,3' '"????????","????????",1,2' '"????????","????????",1,2,"bad"'; do
    printf 'fn main() i32 { return logic_complete_prefer_i32(%s); }\n' "$args" > bad.zag
    if "$znc" bad.zag --complete-logic "${flags[@]}" -o bad >log 2>&1; then
        echo "accepted invalid marker: $args" >&2;exit 1
    fi
    test ! -e bad
done
for args in '' '????????' '???????? xxx' '00000000 0???????'; do
    read -ra words <<< "$args"
    if "$znc" synthesize-logic-prefer "${words[@]}" >out 2>err; then exit 1;fi
    test ! -s out
done
echo 'PASS preference CLI, Zag, ZagScript, effects and invalid inputs'
