#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
compiler=$(realpath "${ZNC:-$here/../znc}")
target=()
runner=()
if [[ ${ZAG_FILE_STATUS_TARGET:-native} == arm64 ]]; then
    target=(--target arm64)
    if [[ $(uname -m) != aarch64 ]]; then
        if command -v qemu-aarch64-static >/dev/null; then runner=(qemu-aarch64-static)
        else runner=(qemu-aarch64); fi
    fi
elif [[ $(uname -s):$(uname -m) == Darwin:arm64 ]]; then
    target=(--target macos-arm64)
fi
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
"$compiler" "$here/native_file_status.zag" "${target[@]}" --no-zagd --no-zagd-profile --no-foreground-cache -o native_file_status
awk 'BEGIN {for(i=0;i<20000;i++)printf "%010d", i}' > input
: > empty
if [[ $(uname -s) == Linux ]]; then
    "${runner[@]}" ./native_file_status input /dev/full
else
    "${runner[@]}" ./native_file_status input not-present/output
fi
cmp input copy
cmp input executable
test -x executable
test -f empty-copy && test ! -s empty-copy
echo 'PASS native read/write status and complete regular-file transfer'
if [[ $(uname -s) == Linux ]]; then
    "$compiler" "$here/native_file_short_write.zag" "${target[@]}" --no-zagd --no-zagd-profile --no-foreground-cache -o short_write
    (trap '' XFSZ; ulimit -f 1; "${runner[@]}" ./short_write)
    test -s limited && test -s limited-exec
    test "$(wc -c < limited)" -lt 200000
    test "$(wc -c < limited-exec)" -lt 200000
    test ! -x limited-exec
    echo 'PASS partial write followed by file-size limit returns failure'
fi
if [[ ${ZAG_FILE_STATUS_TRACE:-0} == 1 && ${#runner[@]} == 0 ]]; then
    rm -f copy executable empty-copy
    strace -qq -e trace=read,write -e inject=read:error=EINTR:when=1 -e inject=write:error=EINTR:when=1 -o trace ./native_file_status input /dev/full
    cmp input copy
    cmp input executable
    test -x executable
    grep -E 'read\(.*EINTR.*INJECTED' trace
    grep -E 'write\(.*EINTR.*INJECTED' trace
    echo 'PASS interrupted read and write resume without losing bytes'
fi
