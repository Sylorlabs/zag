#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
znc=${ZNC:-./znc}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
"$znc" tests/hash_steps.zag --no-zagd --no-foreground-cache --no-zagd-profile -o "$tmp/test"
"$tmp/test" "$znc"
# Include the maximum byte and every tail alignment.
head -c 4099 /dev/zero | LC_ALL=C tr "\000" "\377" >"$tmp/max"
"$tmp/test" "$tmp/max"
echo 'hash: scalar agreement, split extensions and complete inputs passed'
