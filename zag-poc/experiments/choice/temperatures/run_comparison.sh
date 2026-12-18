#!/usr/bin/env bash
# Optional independent end-to-end comparator. No foreign compiler or
# interpreter participates in building or running the Zag implementation.
set -euo pipefail
export LC_ALL=C
here=$(cd "$(dirname "$0")" && pwd)
compiler=$(realpath "${ZNC:-$here/../../../znc}")
for tool in g++ python3 node awk sort; do
    command -v "$tool" >/dev/null || { echo "Missing comparison tool: $tool" >&2; exit 2; }
done
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp "$here"/{reference.cpp,reference.py,reference.js,compare_languages.py} "$tmp/"
cd "$tmp"
"$compiler" "$here/temperatures.zag" --no-zagd --no-zagd-profile --no-foreground-cache -o zag-temperatures
if [[ -n ${ZAG_TEMPERATURE_BASE:-} ]]; then
    "$compiler" "$ZAG_TEMPERATURE_BASE" --no-zagd --no-zagd-profile --no-foreground-cache -o zag-before
fi
g++ -O3 -std=c++17 reference.cpp -o cpp-temperatures
awk -f "$here/generate.awk" >input
cat input input input input >input-million
awk -f "$here/oracle.awk" input | sort >expected
awk -f "$here/oracle.awk" input-million | sort >expected-million
printf 'Host: '; uname -sm
g++ --version | sed -n '1p'
python3 --version
node --version
python3 -I compare_languages.py
