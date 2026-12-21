#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
ZNC=$(realpath "${ZNC:-./znc}")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
printf 'name = "simdcmpminmax"\nversion = "0"\nedition = "2027"\n' > "$tmp/zag.mod"
cp tests/simd_cmp_minmax.zag "$tmp/main.zag"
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

# Require the actual baseline vector instructions in addition to execution:
#   x86-64 SSE2:
#     66 0f 66 c1 : pcmpgtd xmm0, xmm1 (@simdCmpGtI32x4)
#     66 0f 66 d0 : pcmpgtd xmm2, xmm0 (@simdMinI32x4)
#     66 0f 66 d1 : pcmpgtd xmm2, xmm1 (@simdMaxI32x4)
#     66 0f df d1 : pandn   xmm2, xmm1 (@simdMinI32x4 / @simdMaxI32x4)
#     66 0f 6f d0 : movdqa  xmm2, xmm0 (@simdMaxI32x4)
#     66 0f 6f d1 : movdqa  xmm2, xmm1 (@simdMinI32x4)
#   ARM64 NEON:
#     00 34 a1 4e : cmgt v0.4s, v0.4s, v1.4s (@simdCmpGtI32x4)
#     00 6c a1 4e : smin v0.4s, v0.4s, v1.4s (@simdMinI32x4)
#     00 64 a1 4e : smax v0.4s, v0.4s, v1.4s (@simdMaxI32x4)
python3 - "$tmp/app" "$target" <<'PY'
import pathlib, sys
data = pathlib.Path(sys.argv[1]).read_bytes()
if sys.argv[2] == "x86_64":
    required = [
        ("pcmpgtd xmm0,xmm1", "660f66c1"),
        ("pcmpgtd xmm2,xmm0", "660f66d0"),
        ("pcmpgtd xmm2,xmm1", "660f66d1"),
        ("pandn xmm2,xmm1",   "660fdfd1"),
        ("movdqa xmm2,xmm0",  "660f6fd0"),
        ("movdqa xmm2,xmm1",  "660f6fd1"),
    ]
else:
    required = [
        ("cmgt v0.4s,v0.4s,v1.4s", "0034a14e"),
        ("smin v0.4s,v0.4s,v1.4s", "006ca14e"),
        ("smax v0.4s,v0.4s,v1.4s", "0064a14e"),
    ]
for name, hx in required:
    if bytes.fromhex(hx) not in data:
        raise SystemExit(f"Expected SIMD opcode {name} ({hx}) not found")
PY

# Negative compile diagnostics for all three intrinsics: unsafe, pointer types,
# @pure, and @realtime effect enforcement.
for builtin in @simdCmpGtI32x4 @simdMinI32x4 @simdMaxI32x4; do
  for kind in unsafe type pure realtime; do
    case "$kind" in
      unsafe)   source="fn main() i32 { let x:i32=1; ${builtin}((&x) as *mut i32, (&x) as *const i32, (&x) as *const i32); return 0; }";;
      type)     source="fn main() i32 { let x:i64=1; unsafe { ${builtin}((&x) as *mut i64, (&x) as *const i64, (&x) as *const i64); } return 0; }";;
      pure)     source="fn bad() i32 @pure { unsafe { let x:i32=1; ${builtin}((&x) as *mut i32, (&x) as *const i32, (&x) as *const i32); } return 0; } fn main() i32 { return 0; }";;
      realtime) source="fn bad() i32 @realtime { unsafe { let x:i32=1; ${builtin}((&x) as *mut i32, (&x) as *const i32, (&x) as *const i32); } return 0; } fn main() i32 { return 0; }";;
    esac
    printf '%s\n' "$source" > "$tmp/main.zag"
    rm -f "$tmp/app"
    if compile >"$tmp/log" 2>&1 || test -e "$tmp/app"; then
      echo "Unexpected compilation: ${builtin} ${kind}" >&2; exit 1
    fi
    case "$kind" in
      unsafe)   grep -Eq 'packed SIMD requires unsafe|unsafe' "$tmp/log";;
      type)     grep -Eq 'packed i32x4 SIMD.*i32|i32.*packed i32x4 SIMD' "$tmp/log";;
      pure)     grep -q E0002 "$tmp/log";;
      realtime) grep -q E0002 "$tmp/log";;
    esac
  done
done

# Every argument must be checked for a full 16-byte access under
# --sanitize=memory, including dst, for all three intrinsics.
for builtin in @simdCmpGtI32x4 @simdMinI32x4 @simdMaxI32x4; do
  for short in 0 1 2; do
    cat > "$tmp/main.zag" <<SRC
fn main() i32 {
    unsafe {
        let d:*u8 = _zag_malloc($([ "$short" = 0 ] && echo 15 || echo 16)) as *u8;
        let a:*u8 = _zag_malloc($([ "$short" = 1 ] && echo 15 || echo 16)) as *u8;
        let b:*u8 = _zag_malloc($([ "$short" = 2 ] && echo 15 || echo 16)) as *u8;
        ${builtin}(d as *mut i32, a as *const i32, b as *const i32);
        _zag_free(d); _zag_free(a); _zag_free(b);
        return 0;
    }
}
SRC
    rm -f "$tmp/app"
    compile
    if "${runner[@]}" "$tmp/app" >"$tmp/log" 2>&1; then
      echo "Missing bounds check for ${builtin} argument $short" >&2; exit 1
    fi
    grep -q 'allocator pointer access out of bounds' "$tmp/log"
  done
done

echo "PASS $target packed cmpgt/min/max execution, opcodes, aliasing, boundaries, bounds and diagnostics"
