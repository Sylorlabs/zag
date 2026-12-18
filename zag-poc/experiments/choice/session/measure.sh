#!/usr/bin/env bash
# Alternate order. Time complete CLI invocations only and check every output.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
znc=$(realpath "${ZNC:-$here/../../../znc}")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
printf 'name = "edits"\nversion = "0"\nedition = "2026"\n' > zag.mod
for n in 10 100; do
    paths=()
    for ((t=0;t<8;t++)); do
        path="edit$t.zag"
        paths+=("$path")
        {
            printf 'fn step0(x:i32) i32 { '
            if ((t%2)); then printf 'if(x==0){return %d;} ' "$((t+1))"; fi
            printf 'return x+%d; }\n' "$((t+1))"
            for ((i=1;i<n;i++)); do
                printf 'fn step%d(x:i32) i32 { return step%d(x)+1; }\n' "$i" "$((i-1))"
            done
            printf 'fn main() i32 { return step%d(0); }\n' "$((n-1))"
        } >"$path"
    done
    for ((r=0;r<=6;r++)); do
        modes=(fresh batch)
        if ((r%2)); then modes=(batch fresh); fi
        for mode in "${modes[@]}"; do
            start=$(date +%s%N)
            if [[ $mode == batch ]]; then
                "$znc" batch "${paths[@]}" >report
            else
                for path in "${paths[@]}"; do
                    "$znc" "$path" --no-zagd --no-foreground-cache -o "$path.fresh" >/dev/null
                done
            fi
            stop=$(date +%s%N)
            if ((r)); then echo "$((stop-start))" >>"$n-$mode"; fi
        done
        for t in "${!paths[@]}"; do
            path=${paths[$t]}
            hits=$n
            if ((t==0)); then hits=0; fi
            grep -Fxq "$path reused=$hits lowered=$((n+1-hits))" report
            cmp "$path.fresh" "$path.batch"
            rc=0
            "./$path.batch" || rc=$?
            test "$rc" -eq "$((n+t))"
            rm "$path.fresh" "$path.batch"
        done
    done
    for mode in fresh batch; do
        sort -n "$n-$mode" | awk -v n="$n" -v mode="$mode" '
            { ms[NR]=$1/1000000 }
            END { if (NR!=6) exit 1
                printf "batch timing functions=%d edits=8 mode=%s median_ms=%.3f min_ms=%.3f max_ms=%.3f rounds=6\n", n+1,mode,(ms[3]+ms[4])/2,ms[1],ms[6]
            }'
    done
done
