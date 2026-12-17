#!/usr/bin/env bash
set -euo pipefail
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cp -- "$here/placement.zag" "$tmp/placement.zag"
cd -- "$tmp"
"$here/../../znc" placement.zag --no-zagd --no-zagd-profile --no-foreground-cache -o "$tmp/placement"
"$tmp/placement"
