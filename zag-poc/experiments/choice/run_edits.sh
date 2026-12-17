#!/usr/bin/env bash
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
compiler=$(realpath "${1:-$here/../../znc}")
functions=${FUNCTIONS:-100}
rounds=${ROUNDS:-6}
[[ $functions =~ ^[1-9][0-9]*$ && $functions -le 200 ]] || { echo "FUNCTIONS must be 1..200" >&2; exit 2; }
[[ $rounds =~ ^[1-9][0-9]*$ ]] || { echo "ROUNDS must be positive" >&2; exit 2; }
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
common=(--no-zagd --no-zagd-profile)

generate() {
    local variant=$1 i value
    for ((i=0; i<functions; i++)); do
        value=1
        if [[ $variant != base && $i == 0 ]]; then value=2; fi
        printf 'fn f%d(x: i32) i32 { return x + %d; }\n' "$i" "$value"
    done
    printf 'fn main() i32 { return 0'
    for ((i=0; i<functions; i++)); do
        printf ' + f%d(0)' "$i"
    done
    if [[ $variant == invalid ]]; then printf ' + missing_name()'; fi
    printf '; }\n'
}

measure() {
    local label=$1 expected=$2 start end status
    shift 2
    start=$(date +%s%N)
    if "$@" > "$tmp/command.log" 2>&1; then status=0; else status=$?; fi
    end=$(date +%s%N)
    printf '%-20s %9s ms  status=%s' "$label" "$(( (end-start)/1000000 ))" "$status"
    if [[ $expected == success && $status != 0 || $expected == failure && $status == 0 ]]; then
        printf '\n' >&2
        cat "$tmp/command.log" >&2
        exit 1
    fi
    if grep -q 'znc cache:' "$tmp/command.log"; then
        printf '  '
        grep 'znc cache:' "$tmp/command.log" | tr '\n' ' '
    fi
    printf '\n'
}

verify() {
    local expected=$1 status
    if ./app; then status=0; else status=$?; fi
    if ((status != expected)); then
        echo "Unexpected executable status $status (expected $expected)" >&2
        exit 1
    fi
    printf '  executable status=%s verified\n' "$status"
}

printf 'compiler=%s functions=%s rounds=%s\n' "$compiler" "$functions" "$rounds"
for ((round=1; round<=rounds; round++)); do
    modes=(cache fresh)
    if ((round % 2 == 0)); then modes=(fresh cache); fi
    for mode in "${modes[@]}"; do
        mkdir -p "$tmp/$mode"
        cd "$tmp/$mode"
        flags=("${common[@]}")
        if [[ $mode == fresh ]]; then flags+=(--no-foreground-cache); fi
        printf '\n%s\n' "$mode"
        printf 'round %s\n' "$round"
        # Remove foreground records so the initial build has a cold cache.
        rm -rf .zag-cache .zagd.semantic-ready app
        generate base > main.zag
        measure initial-check success "$compiler" check main.zag "${flags[@]}"
        measure initial-build success "$compiler" main.zag -o app "${flags[@]}" --cache-report
        verify "$functions"
        measure unchanged-build success "$compiler" main.zag -o app "${flags[@]}" --cache-report
        verify "$functions"
        generate edited > main.zag
        measure edited-check success "$compiler" check main.zag "${flags[@]}"
        measure edited-build success "$compiler" main.zag -o app "${flags[@]}" --cache-report
        verify "$((functions+1))"
        rm -f app
        generate invalid > main.zag
        measure invalid-check failure "$compiler" check main.zag "${flags[@]}"
        grep -q 'missing_name' "$tmp/command.log" || { cat "$tmp/command.log" >&2; exit 1; }
        measure invalid-build failure "$compiler" main.zag -o app "${flags[@]}" --cache-report
        grep -q 'missing_name' "$tmp/command.log" || { cat "$tmp/command.log" >&2; exit 1; }
        [[ ! -e app ]] || { echo "invalid build created output" >&2; exit 1; }
        generate edited > main.zag
        measure restored-check success "$compiler" check main.zag "${flags[@]}"
        rm -f app
        measure restored-build success "$compiler" main.zag -o app "${flags[@]}" --cache-report
        verify "$((functions+1))"
    done
done
