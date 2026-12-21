#!/usr/bin/env bash
# Wave 3C ARM64 parity verification suite:
#   - Checked @atomicFence(0..4) AArch64 opcode verification (DMB ISHLD 0xD50339BF
#     for Acquire, DMB ISH 0xD5033BBF for Release/AcqRel/SeqCst, no barrier for
#     Relaxed) and execution under qemu-aarch64-static.
#   - Structured --sanitize=memory diagnostics on ARM64 Linux ELF:
#     [kind=<kind>, align=<align>, width=<width>] for null-deref, misaligned,
#     oob-underflow, oob-overflow (including zero-byte allocations),
#     use-after-free, double-free, and invalid-free, while preserving all
#     existing `zag safety:` / `zag sanitizer:` prefixes.
set -euo pipefail

cd "$(dirname "$0")/.."

ZNC="${ZNC:-./znc}"
case "$ZNC" in
  /*) ;;
  *) ZNC="$(pwd)/${ZNC#./}" ;;
esac

if [ ! -x "$ZNC" ]; then
  echo "arm64 parity: compiler is not executable: $ZNC" >&2
  exit 2
fi

QEMU="${QEMU_AARCH64:-qemu-aarch64-static}"
if ! command -v "$QEMU" >/dev/null 2>&1; then
  if command -v qemu-aarch64 >/dev/null 2>&1; then
    QEMU="qemu-aarch64"
  else
    echo "arm64 parity: qemu-aarch64-static (or qemu-aarch64) not found on PATH" >&2
    exit 2
  fi
fi

OBJDUMP=""
if command -v aarch64-linux-gnu-objdump >/dev/null 2>&1; then
  OBJDUMP="aarch64-linux-gnu-objdump"
elif command -v llvm-objdump >/dev/null 2>&1; then
  OBJDUMP="llvm-objdump"
fi

work=$(mktemp -d "${TMPDIR:-/tmp}/zag-arm64-parity.XXXXXX")
trap 'rm -rf -- "$work"' EXIT

pass=0
fail=0

pass_case() { echo "  ok  $1"; pass=$((pass + 1)); }
fail_case() { echo "  XX  $1"; fail=$((fail + 1)); }

make_case() {
  local name=$1
  local source=$2
  mkdir -p "$work/$name"
  printf 'name = "%s"\nversion = "0"\nedition = "2027"\n' "$name" >"$work/$name/zag.mod"
  printf '%s\n' "$source" >"$work/$name/main.zag"
}

compile_arm64() {
  local name=$1
  shift
  if ! (
    cd "$work/$name"
    "$ZNC" main.zag --target arm64 --no-zagd --no-analyze --no-foreground-cache "$@" -o out >build.log 2>&1
  ); then
    echo "arm64 parity: $name failed to compile" >&2
    sed -n '1,80p' "$work/$name/build.log" >&2
    return 1
  fi
  [ -x "$work/$name/out" ]
}

# Scan the binary for a 32-bit little-endian AArch64 instruction word (hex without 0x, e.g. d50339bf).
binary_has_arm64_word() {
  local bin=$1
  local word_hex=$2
  local words
  words=$(od -An -tx4 -v "$bin" | tr -s ' \n' '\n')
  printf '%s\n' "$words" | grep -iq "^${word_hex}$"
}

expect_exit() {
  local name=$1
  local expected=$2
  shift 2
  if ! compile_arm64 "$name" "$@"; then
    fail_case "$name (compile)"
    return
  fi
  set +e
  "$QEMU" "$work/$name/out" >"$work/$name/out.log" 2>"$work/$name/err.log"
  local actual=$?
  set -e
  if [ "$actual" -eq "$expected" ]; then
    pass_case "$name"
  else
    fail_case "$name (exit=$actual, expected=$expected)"
    sed -n '1,20p' "$work/$name/err.log" >&2
  fi
}

expect_trap() {
  local name=$1
  local expected_substr=$2
  shift 2
  if ! compile_arm64 "$name" "$@"; then
    fail_case "$name (compile)"
    return
  fi
  set +e
  "$QEMU" "$work/$name/out" >"$work/$name/out.log" 2>"$work/$name/err.log"
  local actual=$?
  set -e
  if [ "$actual" -ne 0 ] && grep -Fq "$expected_substr" "$work/$name/err.log"; then
    pass_case "$name"
  else
    fail_case "$name (exit=$actual, missing '$expected_substr')"
    sed -n '1,20p' "$work/$name/err.log" >&2
  fi
}

echo "── Zag Wave 3C ARM64 parity suite ──"

# 1. Atomic fence opcode verification + qemu execution
make_case atomic_fence_relaxed \
  'fn main() i32 { unsafe { @atomicFence(0); return 11; } }'
if compile_arm64 atomic_fence_relaxed; then
  if ! binary_has_arm64_word "$work/atomic_fence_relaxed/out" "d50339bf" && \
     ! binary_has_arm64_word "$work/atomic_fence_relaxed/out" "d5033bbf"; then
    pass_case "atomic_fence_relaxed omits DMB opcodes"
  else
    fail_case "atomic_fence_relaxed unexpectedly emitted DMB opcode"
  fi
  set +e
  "$QEMU" "$work/atomic_fence_relaxed/out" >"$work/atomic_fence_relaxed/out.log" 2>"$work/atomic_fence_relaxed/err.log"
  rc=$?
  set -e
  if [ "$rc" -eq 11 ]; then
    pass_case "atomic_fence_relaxed executes under qemu"
  else
    fail_case "atomic_fence_relaxed qemu exit=$rc (expected 11)"
  fi
else
  fail_case "atomic_fence_relaxed (compile)"
fi

make_case atomic_fence_acquire \
  'fn main() i32 { unsafe { @atomicFence(1); return 17; } }'
if compile_arm64 atomic_fence_acquire; then
  if binary_has_arm64_word "$work/atomic_fence_acquire/out" "d50339bf"; then
    pass_case "atomic_fence_acquire emits DMB ISHLD (0xD50339BF)"
  else
    fail_case "atomic_fence_acquire missing DMB ISHLD (0xD50339BF)"
  fi
  if [ -n "$OBJDUMP" ]; then
    if "$OBJDUMP" -d "$work/atomic_fence_acquire/out" 2>/dev/null | grep -iq 'dmb[[:space:]]\+ishld'; then
      pass_case "atomic_fence_acquire objdump confirms dmb ishld"
    else
      fail_case "atomic_fence_acquire objdump did not decode dmb ishld"
    fi
  fi
  set +e
  "$QEMU" "$work/atomic_fence_acquire/out" >"$work/atomic_fence_acquire/out.log" 2>"$work/atomic_fence_acquire/err.log"
  rc=$?
  set -e
  if [ "$rc" -eq 17 ]; then
    pass_case "atomic_fence_acquire executes under qemu"
  else
    fail_case "atomic_fence_acquire qemu exit=$rc (expected 17)"
  fi
else
  fail_case "atomic_fence_acquire (compile)"
fi

make_case atomic_fence_all_orders \
  'fn main() i32 { unsafe { @atomicFence(0); @atomicFence(1); @atomicFence(2); @atomicFence(3); @atomicFence(4); @memoryFence(); return 42; } }'
if compile_arm64 atomic_fence_all_orders; then
  if binary_has_arm64_word "$work/atomic_fence_all_orders/out" "d50339bf" && \
     binary_has_arm64_word "$work/atomic_fence_all_orders/out" "d5033bbf"; then
    pass_case "atomic_fence_all_orders emits both DMB ISHLD (0xD50339BF) and DMB ISH (0xD5033BBF)"
  else
    fail_case "atomic_fence_all_orders missing DMB ISHLD or DMB ISH opcode"
  fi
  if [ -n "$OBJDUMP" ]; then
    if "$OBJDUMP" -d "$work/atomic_fence_all_orders/out" 2>/dev/null | grep -iq 'dmb[[:space:]]\+ishld' && \
       "$OBJDUMP" -d "$work/atomic_fence_all_orders/out" 2>/dev/null | grep -iq 'dmb[[:space:]]\+ish$'; then
      pass_case "atomic_fence_all_orders objdump confirms dmb ishld and dmb ish"
    else
      fail_case "atomic_fence_all_orders objdump did not decode both dmb ishld and dmb ish"
    fi
  fi
  set +e
  "$QEMU" "$work/atomic_fence_all_orders/out" >"$work/atomic_fence_all_orders/out.log" 2>"$work/atomic_fence_all_orders/err.log"
  rc=$?
  set -e
  if [ "$rc" -eq 42 ]; then
    pass_case "atomic_fence_all_orders executes under qemu"
  else
    fail_case "atomic_fence_all_orders qemu exit=$rc (expected 42)"
  fi
else
  fail_case "atomic_fence_all_orders (compile)"
fi

# 2. Positive clean allocation workloads under --sanitize=memory
make_case sanitize_clean_small \
  'extern fn _zag_malloc(n:i64)*u8; extern fn _zag_free(p:*u8)void; fn main() i32 { unsafe { let p:*u8=_zag_malloc(16); p[0]=19; p[15]=23; let sum:i32=(p[0] as i32)+(p[15] as i32); _zag_free(p); return sum; } }'
expect_exit sanitize_clean_small 42 --sanitize=memory

make_case sanitize_clean_new_delete \
  'fn main() i32 { unsafe { let p:*i64=new(42); let v:i32=p.* as i32; delete(p); return v; } }'
expect_exit sanitize_clean_new_delete 42 --sanitize=memory

make_case sanitize_clean_zero_byte \
  'extern fn _zag_malloc(n:i64)*u8; extern fn _zag_free(p:*u8)void; fn main() i32 { let p:*u8=_zag_malloc(0); _zag_free(p); return 29; }'
expect_exit sanitize_clean_zero_byte 29 --sanitize=memory

make_case sanitize_clean_large \
  'extern fn _zag_malloc(n:i64)*u8; extern fn _zag_free(p:*u8)void; fn main() i32 { unsafe { let p:*u8=_zag_malloc(600000); p[0]=41; let v:i32=p[0] as i32; _zag_free(p); return v; } }'
expect_exit sanitize_clean_large 41 --sanitize=memory

# 3. Negative structured --sanitize=memory traps on ARM64
make_case sanitize_null_deref \
  'fn main() i32 { unsafe { let p:*const i32=null as *const i32; return p.*; } }'
expect_trap sanitize_null_deref \
  'zag safety: null raw pointer access [kind=null-deref, align=4, width=8]' \
  --sanitize=memory

make_case sanitize_misaligned \
  'extern fn _zag_malloc(n:i64)*u8; extern fn _zag_free(p:*u8)void; fn main() i32 { unsafe { let bytes:*i8=_zag_malloc(32) as *i8; let p:*const i32=(&bytes[1]) as *const i32; let v:i32=p.*; _zag_free(bytes as *u8); return v; } }'
expect_trap sanitize_misaligned \
  'zag safety: misaligned raw pointer access [kind=misaligned, align=4, width=8]' \
  --sanitize=memory

make_case sanitize_oob_underflow \
  'extern fn _zag_malloc(n:i64)*u8; extern fn _zag_free(p:*u8)void; fn main() i32 { unsafe { let p:*i8=_zag_malloc(16) as *i8; let idx:i64=0-1; let v:i32=p[idx] as i32; _zag_free(p as *u8); return v; } }'
expect_trap sanitize_oob_underflow \
  'zag safety: allocator pointer access out of bounds [kind=oob-underflow, align=1, width=1]' \
  --sanitize=memory

make_case sanitize_oob_overflow \
  'extern fn _zag_malloc(n:i64)*u8; extern fn _zag_free(p:*u8)void; fn main() i32 { unsafe { let p:*i8=_zag_malloc(16) as *i8; let v:i32=p[16] as i32; _zag_free(p as *u8); return v; } }'
expect_trap sanitize_oob_overflow \
  'zag safety: allocator pointer access out of bounds [kind=oob-overflow, align=1, width=1]' \
  --sanitize=memory

make_case sanitize_zero_byte_oob \
  'extern fn _zag_malloc(n:i64)*u8; extern fn _zag_free(p:*u8)void; fn main() i32 { unsafe { let p:*i8=_zag_malloc(0) as *i8; let v:i32=p[0] as i32; _zag_free(p as *u8); return v; } }'
expect_trap sanitize_zero_byte_oob \
  'zag safety: allocator pointer access out of bounds [kind=oob-overflow, align=1, width=1]' \
  --sanitize=memory

make_case sanitize_use_after_free \
  'extern fn _zag_malloc(n:i64)*u8; extern fn _zag_free(p:*u8)void; fn main() i32 { unsafe { let p:*i8=_zag_malloc(16) as *i8; let saved:i64=(p as i64)+0; _zag_free(p as *u8); let stale:*i8=saved as *i8; return stale.* as i32; } }'
expect_trap sanitize_use_after_free \
  'zag safety: use after free of allocator pointer [kind=use-after-free, align=1, width=1]' \
  --sanitize=memory

make_case sanitize_double_free \
  'extern fn _zag_malloc(n:i64)*u8; extern fn _zag_free(p:*u8)void; fn main() i32 { unsafe { let p:*u8=_zag_malloc(16); let saved:i64=(p as i64)+0; _zag_free(p); _zag_free(saved as *u8); return 0; } }'
expect_trap sanitize_double_free \
  'zag sanitizer: double free of allocator pointer [kind=double-free, align=0, width=0]' \
  --sanitize=memory

make_case sanitize_invalid_free \
  'extern fn _zag_free(p:*u8)void; fn main() i32 { unsafe { let x:i64=7; let bad:*u8=(&x) as *u8; _zag_free(bad); return 0; } }'
expect_trap sanitize_invalid_free \
  'zag sanitizer: invalid free of non-allocator pointer [kind=invalid-free, align=0, width=0]' \
  --sanitize=memory

echo "════ arm64-parity pass=$pass fail=$fail ════"
[ "$fail" -eq 0 ]
