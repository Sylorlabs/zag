#!/usr/bin/env bash
# Standalone comparison. The compiler and all benchmark binaries run locally.
set -euo pipefail
export LC_ALL=C
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
compiler=$(realpath "${ZNC:-$root/zag-poc/znc}")
source="$root/zag-poc/experiments/choice/temperatures"
for tool in g++ python3 node; do
    command -v "$tool" >/dev/null || { echo "Missing tool: $tool" >&2; exit 2; }
done
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
echo "Host: $(uname -sm)"
"$compiler" version
g++ --version | sed -n '1p'
python3 --version
node --version
"$compiler" "$source/temperatures.zag" --no-zagd --no-zagd-profile --no-foreground-cache -o "$work/zag"
g++ -O3 -std=c++17 "$source/reference.cpp" -o "$work/cpp"
python3 "$here/bench.py" --work "$work/data" --zag "$work/zag" --cpp "$work/cpp" \
    --python "$source/reference.py" --node "$source/reference.js" "$@"
