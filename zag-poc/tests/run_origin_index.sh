#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
znc=${ZNC:-./znc}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
"$znc" tests/origin_index.zag --no-zagd --no-zagd-profile --no-foreground-cache --no-analyze -o "$tmp/index"
"$tmp/index"
echo 'origins: indexed lookup matched the reference including duplicates and absent keys'
