#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
znc=$(realpath "${ZNC:-$root/znc}")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
flags=(--no-zagd --no-zagd-profile --no-foreground-cache --no-analyze)
choice="$root/experiments/choice"
awk -f "$choice/verify.awk" "$choice/recipes.txt"
awk -f "$choice/catalog.awk" "$choice/recipes.txt" |
    sed 's/trees.awk/recipes.txt/;s/logic_catalog()/logic_dag_catalog()/' |
    cmp - selfhost/logic_dag_catalog.zag
"$znc" tests/logic_completion_unit.zag "${flags[@]}" -o "$tmp/unit"
cd "$tmp"
./unit
./unit --patterns all >patterns
# Independently compute the minimum over the complete circuit cost table.
# Check all partial contracts, including completely unconstrained output.
awk '
NR==FNR{cost[$1]=$2;next}
{
    if(length($1)!=8||seen[$1]++||!(($2+0) in cost)||cost[$2]!=$3)exit 1
    best=6
    for(t in cost){
        ok=1;v=t+0
        for(i=1;i<=8;i++){c=substr($1,i,1);if(c!="?"&&c+0!=v%2)ok=0;v=int(v/2)}
        if(ok&&cost[t]<best)best=cost[t]
    }
    v=$2+0
    for(i=1;i<=8;i++){c=substr($1,i,1);if(c!="?"&&c+0!=v%2)exit 1;v=int(v/2)}
    if(best!=$3)exit 1
    n++
}
END{if(n!=6561)exit 1;print n " exact partial specifications"}' "$choice/recipes.txt" patterns

# Emit 256 independent calls through the ordinary source pipeline.
awk 'BEGIN {
    for(t=0;t<256;t++){
        p="";for(i=0;i<8;i++)p=p int(t/(2^i))%2
        print "fn rule" t "(x:i32,y:i32,z:i32) i32 { return logic_complete_i32(\"" p "\",x,y,z); }"
    }
    print "fn main() i32 {"
    for(t=0;t<256;t++){
        print " if(rule" t "(170,204,240)!=" (t%2?t-256:t) "){return 1;}"
        print " if(rule" t "(-86,-52,-16)!=" (t>=128?t-256:t) "){return 2;}"
    }
    print "return 0;}"
}' >all.zag
# 64 markers per compilation unit. Compile four independent batches of 64
# to verify the same exhaustive domain without increasing that bound.
for block in 0 1 2 3; do
    lo=$((block*64)); hi=$((lo+64))
    awk -v lo="$lo" -v hi="$hi" '
    /fn rule[0-9]+\(/ {n=substr($2,5);sub(/\(.*/,"",n);if(n+0<lo||n+0>=hi)next}
    / if\(rule[0-9]+\(/ {n=$0;sub(/.*if\(rule/,"",n);sub(/\(.*/,"",n);if(n+0<lo||n+0>=hi)next}
    {print}
    ' all.zag >batch.zag
    "$znc" check batch.zag --complete-logic "${flags[@]}"
    "$znc" batch.zag --complete-logic "${flags[@]}" -o batch
    ./batch
done

# Caller evaluation and type/arity constraints remain under ordinary checks.
cat >run.zag <<'ZAG'
fn answer(x:i32) i32 { _zag_print_i32(x); return x; }
fn main() i32 {
    if(logic_complete_i32("????????",answer(1),answer(2),answer(3))!=0){return 1;}
    if(logic_complete_i32("01010101",42,9,1)!=42){return 2;}
    if(logic_complete_i32("11111111",0,0,0)!=-1){return 3;}
    return 0;
}
ZAG
"$znc" run.zag --complete-logic "${flags[@]}" -o run
test "$(./run)" = 123
cat >simple.zag <<'ZAG'
script;
let value:i32=logic_complete_i32("01010101",42,2,3);
_zag_print_i32(value);
ZAG
"$znc" simple.zag --complete-logic "${flags[@]}" -o simple
test "$(./simple)" = 42
"$znc" synthesize-logic '11111111' >literal.zag
cat >>literal.zag <<'ZAG'
fn main() i32 { if(logic_completed(1,2,3)!=-1){return 1;}return 0; }
ZAG
"$znc" literal.zag "${flags[@]}" -o literal
./literal
for body in 'logic_complete_i32("bad",1,2,3)' 'logic_complete_i32("????????",1,2)' 'logic_complete_i32("????????","bad",2,3)' 'logic_complete_i32("????????",1,2,3,4)'; do
    printf 'fn main() i32 { return %s; }\n' "$body" >bad.zag
    if "$znc" bad.zag --complete-logic "${flags[@]}" -o bad >bad.log 2>&1 || [[ -e bad ]]; then
        echo "invalid completion accepted: $body" >&2;exit 1
    fi
done
printf 'fn logic_complete_i32(p:[]u8,x:i32,y:i32,z:i32) i32 { return 9; }\nfn main() i32 { return logic_complete_i32("????????",1,2,3); }\n' >shadow.zag
if "$znc" shadow.zag --complete-logic "${flags[@]}" -o bad >bad.log 2>&1 || [[ -e bad ]]; then exit 1;fi
grep -q 'shadowed' bad.log
"$znc" shadow.zag "${flags[@]}" -o original
rc=0;./original||rc=$?;test "$rc" -eq 9
# A shadowed function must still compile normally, including after a rejected completion.
for flags in '--complete-logic --target arm64' '--complete-logic --emit-obj' '--complete-logic --optimize-logic'; do
    if "$znc" run.zag $flags --no-zagd -o bad >bad.log 2>&1 || [[ -e bad ]]; then exit 1;fi
done
echo 'logic completion: exact partial contracts, native all-table outputs, caller effects, Script and negative controls passed'
