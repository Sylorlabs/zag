#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
compiler=$(realpath "${ZNC:-$here/../znc}")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp "$here/defer_activation.zag" "$tmp/main.zag"
cd "$tmp"
args=()
runner=()
case "${ZAG_DEFER_TARGET:-native}" in
  native) ;;
  arm64) args=(--target arm64); runner=(qemu-aarch64-static) ;;
  *) exit 2 ;;
esac
for edition in 2026 2027; do
    printf 'name = "cleanup"\nversion = "0"\nedition = "%s"\n' "$edition" > zag.mod
    "$compiler" main.zag --no-zagd --no-foreground-cache "${args[@]}" -o "test-$edition"
    "${runner[@]}" "./test-$edition"
    echo "PASS $edition ${ZAG_DEFER_TARGET:-native} defer and errdefer activation"
done
