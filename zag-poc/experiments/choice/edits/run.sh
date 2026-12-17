#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
compiler=${1:-$here/../../../znc}
compiler=$(realpath "$compiler")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
common=(--no-zagd --no-zagd-profile)
cd "$tmp"
cat > main.zag <<'ZAG'
@import("bridge.zag")
fn main() i32 { return wrapper(10); }
ZAG
bridge() {
    local annotation=${1-@pure}
    cat > bridge.zag <<ZAG
@import("leaf.zag")
fn wrapper(x: i32) i32 $annotation {
    let item: Item = leaf(x);
    return item.value;
}
ZAG
}
leaf() {
    local kind=$1
    case "$kind" in
      base|body|signature|field|effect) ;;
      *) exit 2 ;;
    esac
    local field=value params='x: i32' expr='x + 1' io=''
    case "$kind" in
      body) expr='x + 2' ;;
      signature) params='x: i32, y: i32'; expr='x + y' ;;
      field) field=renamed ;;
      effect) expr='x + 2'; io='_zag_print_i32(x);' ;;
    esac
    cat > leaf.zag <<ZAG
struct Item { $field: i32 }
fn leaf($params) Item { $io return Item { $field: $expr }; }
ZAG
}
run_timed() {
    local out=$1
    shift
    local start end
    start=$(date +%s%N)
    if "$@" > "$out" 2>&1; then rc=0; else rc=$?; fi
    end=$(date +%s%N)
    ms=$(( (end-start)/1000000 ))
}
step() {
    local name=$1 expected=$2 diagnostic=$3
    local mode operation
    for mode in cache fresh; do
        local flags=("${common[@]}")
        if [[ $mode == fresh ]]; then flags+=(--no-foreground-cache); fi
        rm -f app
        for operation in check build; do
            local log="$tmp/$mode.$operation.log"
            if [[ $operation == check ]]; then
                run_timed "$log" "$compiler" check main.zag "${flags[@]}"
            else
                run_timed "$log" "$compiler" main.zag -o app "${flags[@]}" --cache-report
            fi
            printf '%-12s %-5s %-5s %5s ms rc=%s' "$name" "$mode" "$operation" "$ms" "$rc"
            if [[ $expected == invalid ]]; then
                [[ $rc != 0 && ! -e app ]] || { echo ' unexpected success/artifact'; cat "$log"; exit 1; }
                grep -Fq "$diagnostic" "$log" || { echo ' diagnostic missing'; cat "$log"; exit 1; }
                # Compare the full diagnostics from both modes for each operation.
                if [[ $mode == cache ]]; then cp "$log" "$tmp/$operation.expected"; else
                    diff -u "$tmp/$operation.expected" "$log" || { echo ' diagnostic mismatch'; exit 1; }
                fi
                printf ' diagnostic=%s no-artifact\n' "$diagnostic"
            else
                [[ $rc == 0 ]] || { echo ' unexpected failure'; cat "$log"; exit 1; }
                if [[ $operation == build ]]; then
                    grep -Fq 'znc cache:' "$log" || { echo ' missing cache report'; cat "$log"; exit 1; }
                    local label='MISS'
                    if [[ $mode == cache && $name == unchanged ]]; then label='HIT'; fi
                    grep -Fq "znc cache: $label" "$log" || { echo ' unexpected cache label'; cat "$log"; exit 1; }
                    if [[ $label == HIT ]]; then
                        grep -Fq 'lowering_calls=0' "$log" || { echo ' unexpected lowering'; exit 1; }
                    else
                        grep -Fq 'lowering_calls=1' "$log" || { echo ' unexpected lowering'; exit 1; }
                    fi
                    printf '  '
                    grep -F 'znc cache:' "$log" | sed -E 's/ payload_substituted=.*//'
                    local actual
                    if ./app > "$tmp/$mode.stdout" 2>&1; then actual=0; else actual=$?; fi
                    [[ $actual == "$expected" ]] || { echo " unexpected exit $actual"; exit 1; }
                    if [[ $name == correction ]]; then
                        [[ $(cat "$tmp/$mode.stdout") == 10 ]] || { echo ' unexpected stdout'; exit 1; }
                    else
                        [[ ! -s "$tmp/$mode.stdout" ]] || { echo ' unexpected stdout'; exit 1; }
                    fi
                    if [[ $mode == fresh ]]; then
                        diff -u "$tmp/cache.stdout" "$tmp/fresh.stdout"
                    fi
                else
                    printf '\n'
                fi
            fi
        done
    done
}
bridge; leaf base
step base 11 ''
step unchanged 11 ''
leaf body
step body 12 ''
leaf signature
step signature invalid 'arity check FAILED'
leaf field
step field invalid 'E0206'
leaf effect
step effect invalid 'effect path [IO]: wrapper -> leaf'
bridge ''
step correction 12 ''
bridge; leaf base
step restoration 11 ''
echo 'PASS: paired checks, builds, diagnostics and executable behavior'
