#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
znc="$here/../../znc"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
flags=(--no-zagd --no-zagd-profile --no-foreground-cache)
# Keep all artifacts and compiler-created metadata outside the source tree.
mkdir -p experiments/choice std
cp "$here"/../../std/{list,rt}.zag std/
cp "$here/synthesize.zag" experiments/choice/
"$znc" experiments/choice/synthesize.zag "${flags[@]}" -o synthesize
./synthesize > book
cmp book "$here/recipes.txt"
awk -f "$here/verify.awk" book
# These malformed catalogs must fail even though they contain 256 rows.
for mutation in '6s/212/112/' '6s/212/299/' '6s/1 212/2 212 205/'; do
    sed "$mutation" book > bad
    if awk -f "$here/verify.awk" bad >/dev/null 2>&1; then
        echo "Verifier accepted damaged recipe $mutation" >&2
        exit 1
    fi
done
awk -v all=1 -f "$here/emit.awk" book > all.zag
"$znc" all.zag "${flags[@]}" -o all
./all
echo 'Executed 256 generated functions on all eight input assignments.'
awk 'BEGIN {print "fn fill(rank: []i32, cost: []i32, truth: []i32) void {"}
    {print "    rank[" $1 "] = " NR-1 "; cost[" NR-1 "] = " $2 "; truth[" NR-1 "] = " $1 ";"}
    END {print "}"}' book > check.zag
cat "$here/contracts.zag" >> check.zag
"$znc" check.zag "${flags[@]}" -o check
result=$(./check)
[[ $result == "6561 4277 7612" ]] || { echo "unexpected contract results $result" >&2; exit 1; }
echo "6,561 contracts verified. 4,277 improve over zero-fill, saving 7,612 gates in aggregate."
cp "$here/observe.zag" .
"$znc" observe.zag "${flags[@]}" -o observe
observed=$(./observe)
[[ $observed == "16777216 153" ]] || exit 1
echo "Caller observations matched all 16,777,216 comparisons."
awk -v want=232 -v care="${observed#* }" -f "$here/emit.awk" book > delegated.zag
grep -q "return x;" delegated.zag
cat >>delegated.zag <<'EOF'
fn main() i32 {
    let value: i32 = selected(170, 204, 240);
    if ((value & 153) != (232 & 153)) { return 1; }
    return 0;
}
EOF
"$znc" delegated.zag "${flags[@]}" -o delegated
./delegated
if awk -v want=256 -v care=255 -f "$here/emit.awk" book >/dev/null 2>&1; then exit 1; fi
