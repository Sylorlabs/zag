#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
: "${ZNC:=./znc}"

case "$(uname -s):$(uname -m)" in
    Linux:x86_64|Linux:amd64) ;;
    *) printf '%s\n' 'skip: recurrence cycles target Linux x86-64'; exit 0 ;;
esac

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
flags=(--no-zagd --no-analyze --no-foreground-cache)
budget_compare='cmp_imm kind=28 dst=1 src=0 imm=1048576 '

check() {
    local name=$1 expected=$2 cycle=$3
    shift 3
    "$ZNC" "$work/$name.zag" -o "$work/$name" "${flags[@]}"
    "$ZNC" view "$work/$name.zag" --level native "${flags[@]}" >"$work/$name.view"
    if [[ $cycle == yes ]]; then
        grep -Fq "$budget_compare" "$work/$name.view"
    elif grep -Fq "$budget_compare" "$work/$name.view"; then
        printf '%s\n' "$name unexpectedly selected cycle detection" >&2
        return 1
    fi
    timeout 15 "$work/$name" "$@" >"$work/$name.stdout" 2>"$work/$name.stderr"
    test ! -s "$work/$name.stderr"
    printf '%s\n' "$expected" | cmp - "$work/$name.stdout"
}

write_loop() {
    local name=$1 bound=$2 update=$3
    cat >"$work/$name.zag" <<ZAG
fn main() i32 {
    let value: i64 = 19;
    let i: i64 = 0;
    while (i < $bound) {
        value = $update;
        i = i + 1;
    }
    _zag_println(_zag_i64_to_str(value));
    _zag_println(_zag_i64_to_str(i));
    return 0;
}
ZAG
}

write_loop cycle 1048577 '20 - value / 2 * 2 - value % 2'
check cycle $'1\n1048577' yes
write_loop exhausted 1200000 'value / 2 * 2 + value % 2 + 1'
check exhausted $'1200019\n1200000' yes
write_loop counter 1048579 'value / 2 + i'
check counter $'2097154\n1048579' no

cp benchmarks/cases/reciprocal_i32.zag "$work/positive.zag"
check positive 1248149994 yes 4000000000 50000000
sed 's@ / 7;@ / -7;@' benchmarks/cases/reciprocal_i32_guarded.zag >"$work/negative.zag"
check negative 2908288378 yes 4000000000 50000000
cp benchmarks/cases/division_chain.zag "$work/wide.zag"
check wide -36862968210 yes

printf '%s\n' 'recurrence cycles: six ordinary CLI checks passed'
