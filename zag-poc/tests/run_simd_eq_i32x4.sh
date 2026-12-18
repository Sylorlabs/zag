#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
ZNC=$(realpath "${ZNC:-./znc}")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
printf 'name = "simdeq"\nversion = "0"\nedition = "2027"\n' > "$tmp/zag.mod"
cp tests/simd_eq_i32x4.zag "$tmp/main.zag"
target=${ZAG_SIMD_TARGET:-x86_64}
args=()
runner=()
case "$target" in
  x86_64) args=(--cpu=generic);;
  arm64) args=(--target arm64); runner=(qemu-aarch64-static);;
  arm64-native) args=(--target arm64);;
  *) echo "Unknown SIMD test target" >&2; exit 2;;
esac
compile() {
  (cd "$tmp" && "$ZNC" main.zag --no-zagd --no-foreground-cache --sanitize=memory "${args[@]}" -o app)
}
compile
"${runner[@]}" "$tmp/app"
# Require the actual baseline vector instruction, in addition to execution.
python3 - "$tmp/app" "$target" <<'PY'
import pathlib, sys
data = pathlib.Path(sys.argv[1]).read_bytes()
op = bytes.fromhex("660f76c1") if sys.argv[2] == "x86_64" else bytes.fromhex("008ca16e")
if op not in data:
    raise SystemExit("Expected packed equality opcode not found")
PY
for kind in unsafe type pure; do
  case "$kind" in
    unsafe) source='fn main() i32 { let x:i32=1; @simdEqI32x4((&x) as *mut i32, (&x) as *const i32, (&x) as *const i32); return 0; }';;
    type) source='fn main() i32 { let x:i64=1; unsafe { @simdEqI32x4((&x) as *mut i64, (&x) as *const i64, (&x) as *const i64); } return 0; }';;
    pure) source='fn bad() i32 @pure { unsafe { let x:i32=1; @simdEqI32x4((&x) as *mut i32, (&x) as *const i32, (&x) as *const i32); } return 0; } fn main() i32 { return 0; }';;
  esac
  printf '%s\n' "$source" > "$tmp/main.zag"
  rm -f "$tmp/app"
  if compile >"$tmp/log" 2>&1 || test -e "$tmp/app"; then
    echo "Unexpected compilation: $kind" >&2; exit 1
  fi
  case "$kind" in
    unsafe) grep -Eq 'packed SIMD requires unsafe|unsafe' "$tmp/log";;
    type) grep -Eq 'packed i32x4 SIMD.*i32|i32.*packed i32x4 SIMD' "$tmp/log";;
    pure) grep -q E0002 "$tmp/log";;
  esac
done
# Every argument must be checked for a full 16-byte access, including dst.
for short in 0 1 2; do
  cat > "$tmp/main.zag" <<SRC
fn main() i32 {
    unsafe {
        let d:*u8 = _zag_malloc($([ "$short" = 0 ] && echo 15 || echo 16)) as *u8;
        let a:*u8 = _zag_malloc($([ "$short" = 1 ] && echo 15 || echo 16)) as *u8;
        let b:*u8 = _zag_malloc($([ "$short" = 2 ] && echo 15 || echo 16)) as *u8;
        @simdEqI32x4(d as *mut i32, a as *const i32, b as *const i32);
        _zag_free(d); _zag_free(a); _zag_free(b);
        return 0;
    }
}
SRC
  rm -f "$tmp/app"
  compile
  if "${runner[@]}" "$tmp/app" >"$tmp/log" 2>&1; then
    echo "Missing bounds check for argument $short" >&2; exit 1
  fi
  grep -q 'allocator pointer access out of bounds' "$tmp/log"
done
echo "PASS $target packed equality execution, opcode, aliasing, bounds and diagnostics"
