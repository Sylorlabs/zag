#!/usr/bin/env bash
# Run against a disposable checkout of PrismStudio. Its imports must be present.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(realpath "${1:?pass PrismStudio checkout}")
runs=${RUNS:-10}
[[ $runs =~ ^[1-9][0-9]*$ ]] || exit 2
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$root"
time "$here/../../znc" probe/scale_test.zag --no-zagd --no-zagd-profile --no-foreground-cache -o "$tmp/scale"
for ((i=0;i<runs;i++)); do
    result=$("$tmp/scale")
    printf '%s\n' "$result"
    for required in comps=5120 guides=3072 route_fail=0 long_route_ok=1; do
        [[ " $result " == *" $required "* ]] || { echo "Expected $required" >&2; exit 1; }
    done
done
