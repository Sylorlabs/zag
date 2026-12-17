#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
znc=$(realpath "${ZNC:-$root/znc}")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
"$znc" tests/collection_quality.zag --no-zagd --no-foreground-cache --no-analyze -o "$tmp/probe"
"$tmp/probe"
for mode in list map join; do
  if "$tmp/probe" "$mode" >"$tmp/log" 2>&1;then echo "oversized $mode request unexpectedly succeeded" >&2;exit 1;fi
  grep -q 'exceeds native allocation limit' "$tmp/log"
done
echo 'collection quality: resize, ownership, allocation limits and exact output passed'
