#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
znc=${ZNC:-./znc}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
flags=(--no-zagd --no-zagd-profile --no-foreground-cache)
case "${1:-native}" in
  native) runner=() ;;
  arm64)
    flags+=(--target arm64)
    if [[ $(uname -m) == aarch64 ]]; then runner=()
    elif command -v qemu-aarch64-static >/dev/null; then runner=(qemu-aarch64-static)
    else runner=(qemu-aarch64); fi ;;
  *) exit 2 ;;
esac
"$znc" tests/unsigned_format.zag "${flags[@]}" -o "$tmp/print"
"${runner[@]}" "$tmp/print" >"$tmp/result"
diff -u tests/unsigned_format.expected "$tmp/result"
echo 'unsigned decimal: direct and string output, high-bit boundaries and signed controls passed'
