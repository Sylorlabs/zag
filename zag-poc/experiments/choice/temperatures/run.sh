#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
compiler="${1:-$here/../../../znc}"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
"$compiler" "$here/temperatures.zag" --no-zagd --no-zagd-profile --no-foreground-cache -o "$tmp/temperatures" >/dev/null
awk -f "$here/generate.awk" > "$tmp/input"
awk -f "$here/oracle.awk" "$tmp/input" | sort > "$tmp/expected"
for run in 1 2 3; do
    start="$(date +%s%N)"
    "$tmp/temperatures" "$tmp/input" > "$tmp/actual"
    end="$(date +%s%N)"
    cmp "$tmp/expected" "$tmp/actual"
    printf 'Run %s: %s ms (includes file IO and output)\n' "$run" "$(((end-start)/1000000))"
done
printf 'A;-1.3\nA;-1.2\nB;0.0\nB;0.1\nC;-0.2\nC;0.0' > "$tmp/edges"
printf 'A;-1.3;-1.2;-1.2\nB;0.0;0.1;0.1\nC;-0.2;-0.1;0.0\n' > "$tmp/edge_expected"
"$tmp/temperatures" "$tmp/edges" > "$tmp/actual"
cmp "$tmp/edge_expected" "$tmp/actual"
for bad in 'A;1' 'A;1.23' 'A;--1.0' ';1.0' 'A;1000.0' 'A;1.0x' 'A;1.0;2' 'A;+.1'; do
    printf '%s\n' "$bad" > "$tmp/bad"
    if "$tmp/temperatures" "$tmp/bad" > "$tmp/actual" 2>/dev/null; then
        printf 'Accepted malformed input: %s\n' "$bad" >&2
        exit 1
    fi
done
awk 'BEGIN { for (i=0; i<250001; i++) { print "Positive;999.9"; print "Negative;-999.9" } }' > "$tmp/overflow"
printf 'Negative;-999.9;-999.9;-999.9\nPositive;999.9;999.9;999.9\n' > "$tmp/overflow_expected"
"$tmp/temperatures" "$tmp/overflow" > "$tmp/actual"
cmp "$tmp/overflow_expected" "$tmp/actual"
printf 'Verified 250,000 rows, 500,002 overflow regression rows, edge cases and malformed inputs.\n'
# Exercise the maximum name length, table capacity and decimal output width.
awk 'BEGIN { for(i=4095;i>=0;i--) printf "%0100d;-999.9\n", i }' > "$tmp/capacity"
awk 'BEGIN { for(i=0;i<4096;i++) printf "%0100d;-999.9;-999.9;-999.9\n", i }' > "$tmp/sorted"
"$tmp/temperatures" "$tmp/capacity" > "$tmp/actual"
cmp "$tmp/sorted" "$tmp/actual"
printf 'extra;0.0\n' >> "$tmp/capacity"
if "$tmp/temperatures" "$tmp/capacity" > "$tmp/actual" 2>/dev/null; then exit 1; else [[ $? == 2 ]]; fi
[[ ! -s "$tmp/actual" ]]
echo 'Verified maximum-width output, 4096 stations and over-capacity rejection.'
