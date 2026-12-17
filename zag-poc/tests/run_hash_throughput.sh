#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
znc=$(realpath "${ZNC:-$root/znc}")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
"$znc" tests/hash_throughput.zag --no-zagd --no-foreground-cache --no-analyze -o "$tmp/probe"
input=${1:-$znc}
printf 'input_bytes=%s\n' "$(wc -c <"$input")"
"$tmp/probe" "$input" | tee "$tmp/results"
for name in previous current; do
    awk -v name="$name" '$1==name{print $2}' "$tmp/results" | sort -n |
        awk -v name="$name" 'NR==6{lo=$1}NR==7{printf "%s median_ms=%.1f\n",name,(lo+$1)/2} END {if(NR!=12)exit 1}'
done
