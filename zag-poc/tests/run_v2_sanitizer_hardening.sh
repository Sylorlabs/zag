#!/usr/bin/env bash
# Wave 2B: Native --sanitize=memory failure diagnostics and trap hardening suite.
# Covers every runtime trap category (OOB read/write overflow & underflow,
# zero-byte allocation deref, UAF read/write, quarantine ABA & poisoning,
# double-free, invalid/interior free, realloc-after-free, null deref read/write,
# misalignment read/write, small-allocation trailing red-zone canary corruption,
# large-allocation PROT_NONE trailing guard page, exit-time leak detection) plus
# clean positive workloads (exact boundaries, odd-sized realloc shrink/grow,
# large guarded allocation lifecycle, interleaved heap allocations).
set -eu
cd "$(dirname "$0")/.."

ZNC=${ZNC:-"$PWD/znc"}
case "$ZNC" in
  /*) ;;
  *) ZNC="$PWD/${ZNC#./}" ;;
esac

tmp=$(mktemp -d /tmp/zag-v2-sanitizer-hardening.XXXXXX)
trap 'rm -rf "$tmp"' EXIT

export ZAG_V2_TEST_ZNC="$ZNC"
ZNC="$tmp/znc-no-zagd"
printf '%s\n' '#!/usr/bin/env bash' 'exec "$ZAG_V2_TEST_ZNC" "$@" --no-zagd --no-foreground-cache' >"$ZNC"
chmod +x "$ZNC"

pass=0
fail=0

run_trap() {
  local name=$1
  local flags=$2
  local expected_diag=$3
  local src=$4
  local dir="$tmp/$name"
  mkdir -p "$dir"
  printf 'name = "sanharden"\nversion = "0"\nedition = "2027"\n' >"$dir/zag.mod"
  printf '%s\n' "$src" >"$dir/main.zag"
  # shellcheck disable=SC2086
  if (cd "$dir" && "$ZNC" main.zag -o out $flags) >"$dir/build.log" 2>&1 && [ -x "$dir/out" ]; then
    set +e
    "$dir/out" >"$dir/out.log" 2>"$dir/err.log"
    local rc=$?
    set -e
    if [ "$rc" -ne 0 ] && grep -Fq "$expected_diag" "$dir/err.log"; then
      echo "  ok  $name"
      pass=$((pass + 1))
    else
      echo "  XX  $name (exit=$rc, expected '$expected_diag')"
      echo "      stderr: $(tr '\n' ' ' <"$dir/err.log")"
      fail=$((fail + 1))
    fi
  else
    echo "  XX  $name (compile failed)"
    sed -n '1,12p' "$dir/build.log"
    fail=$((fail + 1))
  fi
}

run_signal_trap() {
  local name=$1
  local flags=$2
  local src=$3
  local dir="$tmp/$name"
  mkdir -p "$dir"
  printf 'name = "sanharden"\nversion = "0"\nedition = "2027"\n' >"$dir/zag.mod"
  printf '%s\n' "$src" >"$dir/main.zag"
  # shellcheck disable=SC2086
  if (cd "$dir" && "$ZNC" main.zag -o out $flags) >"$dir/build.log" 2>&1 && [ -x "$dir/out" ]; then
    set +e
    "$dir/out" >"$dir/out.log" 2>"$dir/err.log"
    local rc=$?
    set -e
    # Hardware guard-page fault terminates with SIGSEGV (139) or SIGBUS (135).
    if [ "$rc" -eq 139 ] || [ "$rc" -eq 135 ]; then
      echo "  ok  $name (signal exit=$rc)"
      pass=$((pass + 1))
    else
      echo "  XX  $name (expected SIGSEGV/SIGBUS 139/135, got exit=$rc)"
      fail=$((fail + 1))
    fi
  else
    echo "  XX  $name (compile failed)"
    sed -n '1,12p' "$dir/build.log"
    fail=$((fail + 1))
  fi
}

run_clean() {
  local name=$1
  local flags=$2
  local expected_rc=$3
  local src=$4
  local dir="$tmp/$name"
  mkdir -p "$dir"
  printf 'name = "sanharden"\nversion = "0"\nedition = "2027"\n' >"$dir/zag.mod"
  printf '%s\n' "$src" >"$dir/main.zag"
  # shellcheck disable=SC2086
  if (cd "$dir" && "$ZNC" main.zag -o out $flags) >"$dir/build.log" 2>&1 && [ -x "$dir/out" ]; then
    set +e
    "$dir/out" >"$dir/out.log" 2>"$dir/err.log"
    local rc=$?
    set -e
    if [ "$rc" -eq "$expected_rc" ]; then
      echo "  ok  $name"
      pass=$((pass + 1))
    else
      echo "  XX  $name (expected exit=$expected_rc, got exit=$rc)"
      echo "      stderr: $(tr '\n' ' ' <"$dir/err.log")"
      fail=$((fail + 1))
    fi
  else
    echo "  XX  $name (compile failed)"
    sed -n '1,12p' "$dir/build.log"
    fail=$((fail + 1))
  fi
}

echo "── Zag v2 native --sanitize=memory hardening suite ──"

# 1. Null dereference (read and write)
run_trap "null-deref-read" "--sanitize=memory" \
  "zag safety: null raw pointer access [kind=null-deref, align=4, width=4, fn=main, line=1]" \
  'fn main() i32 { unsafe { let p:*const i32=null as *const i32; return p.*; } }'

run_trap "null-deref-write" "--sanitize=memory" \
  "zag safety: null raw pointer access [kind=null-deref, align=4, width=4, fn=main, line=1]" \
  'fn main() i32 { unsafe { let p:*i32=null as *i32; p.*=5; return 0; } }'

# 2. Misaligned raw pointer access (4-byte read and 8-byte write)
run_trap "misaligned-read-i32" "--sanitize=memory" \
  "zag safety: misaligned raw pointer access [kind=misaligned, align=4, width=4, fn=main, line=1]" \
  'fn main() i32 { unsafe { let bytes:*i8=_zag_malloc(32) as *i8; let p:*const i32=(&bytes[1]) as *const i32; let v:i32=p.*; _zag_free(bytes); return v; } }'

run_trap "misaligned-write-i64" "--sanitize=memory" \
  "zag safety: misaligned raw pointer access [kind=misaligned, align=8, width=8, fn=main, line=1]" \
  'fn main() i32 { unsafe { let bytes:*i8=_zag_malloc(32) as *i8; let p:*i64=(&bytes[2]) as *i64; p.*=99; _zag_free(bytes); return 0; } }'

# 3. Out-of-bounds overflow (read, write, helper fn site, and 0-byte allocation)
run_trap "oob-read-overflow" "--sanitize=memory" \
  "zag safety: allocator pointer access out of bounds [kind=oob-overflow, width=1, fn=main, line=1]" \
  'fn main() i32 { unsafe { let p:*i8=_zag_malloc(5) as *i8; let v:i8=p[5]; _zag_free(p); return v as i32; } }'

run_trap "oob-write-overflow" "--sanitize=memory" \
  "zag safety: allocator pointer access out of bounds [kind=oob-overflow, width=1, fn=main, line=1]" \
  'fn main() i32 { unsafe { let p:*i8=_zag_malloc(5) as *i8; p[5]=7; _zag_free(p); return 0; } }'

run_trap "oob-helper-site-report" "--sanitize=memory" \
  "zag safety: allocator pointer access out of bounds [kind=oob-overflow, width=1, fn=trigger_oob, line=2]" \
  $'fn helper_ok() i32 { return 0; }\nfn trigger_oob() i32 { unsafe { let p:*i8=_zag_malloc(3) as *i8; let v:i8=p[3]; _zag_free(p); return v as i32; } }\nfn main() i32 { return trigger_oob(); }'

run_trap "oob-zero-byte-alloc" "--sanitize=memory" \
  "zag safety: allocator pointer access out of bounds [kind=oob-overflow, width=1, fn=main, line=1]" \
  'fn main() i32 { unsafe { let p:*i8=_zag_malloc(0) as *i8; p.*=1; _zag_free(p); return 0; } }'

# 4. Out-of-bounds underflow (read and write)
run_trap "oob-read-underflow" "--sanitize=memory" \
  "zag safety: allocator pointer access out of bounds [kind=oob-underflow, width=1, fn=main, line=1]" \
  'fn main() i32 { unsafe { let p:*i8=_zag_malloc(16) as *i8; let idx:i64=0-1; let v:i8=p[idx]; _zag_free(p); return v as i32; } }'

run_trap "oob-write-underflow" "--sanitize=memory" \
  "zag safety: allocator pointer access out of bounds [kind=oob-underflow, width=1, fn=main, line=1]" \
  'fn main() i32 { unsafe { let p:*i8=_zag_malloc(16) as *i8; let idx:i64=0-1; p[idx]=9; _zag_free(p); return 0; } }'

# 5. Use-after-free (read, write, and quarantine ABA)
run_trap "uaf-read" "--sanitize=memory" \
  "zag safety: use after free of allocator pointer [kind=use-after-free, width=1, fn=main, line=1]" \
  'fn main() i32 { unsafe { let p:*i8=_zag_malloc(16) as *i8; p.*=7; let saved:i64=(p as i64)+0; _zag_free(p); let q:*i8=saved as *i8; return q.* as i32; } }'

run_trap "uaf-write" "--sanitize=memory" \
  "zag safety: use after free of allocator pointer [kind=use-after-free, width=1, fn=main, line=1]" \
  'fn main() i32 { unsafe { let p:*i8=_zag_malloc(16) as *i8; let saved:i64=(p as i64)+0; _zag_free(p); let q:*i8=saved as *i8; q.*=13; return 0; } }'

run_trap "quarantine-small-aba" "--sanitize=memory" \
  "zag safety: use after free of allocator pointer [kind=use-after-free, width=1, fn=main, line=1]" \
  'fn main() i32 { unsafe { let p:*i8=_zag_malloc(16) as *i8; let stale_addr:i64=(p as i64)+0; _zag_free(p); let next:*i8=_zag_malloc(16) as *i8; next.*=42; let stale:*i8=stale_addr as *i8; let v:i32=stale.* as i32; _zag_free(next); return v; } }'

# 6. Double-free, invalid/interior free, and realloc-after-free
run_trap "double-free-small" "--sanitize=memory" \
  "zag safety: invalid or freed allocator pointer [kind=double-free]" \
  'fn main() i32 { unsafe { let p:*i8=_zag_malloc(16) as *i8; let saved:i64=(p as i64)+0; _zag_free(p); _zag_free(saved as *i8); return 0; } }'

run_trap "invalid-interior-free" "--sanitize=memory" \
  "zag safety: invalid or freed allocator pointer [kind=invalid-free]" \
  'fn main() i32 { unsafe { let p:*i8=_zag_malloc(16) as *i8; let interior:i64=(p as i64)+8; _zag_free(interior as *i8); _zag_free(p); return 0; } }'

run_trap "realloc-after-free" "--sanitize=memory" \
  "zag safety: realloc of invalid or freed allocator pointer [kind=realloc-after-free]" \
  'fn main() i32 { unsafe { let p:*i8=_zag_malloc(16) as *i8; let saved:i64=(p as i64)+0; _zag_free(p); let q:*i8=_zag_realloc(saved as *i8, 32) as *i8; _zag_free(q); return 0; } }'

# 7. Small-allocation trailing 16-byte red-zone canary corruption (foreign write)
run_trap "redzone-canary-corruption" "--sanitize=memory --dynamic --needed libc.so.6" \
  "zag sanitizer: small allocation trailing red zone corrupted [kind=redzone-corrupted]" \
  'extern fn memset(dst:*u8,value:i32,count:i64)*u8 @cabi; extern fn _zag_malloc(n:i64)*u8; extern fn _zag_free(p:*u8)void; fn main() i32 { unsafe { let p:*u8=_zag_malloc(16); let redzone:*u8=((p as i64)+16) as *u8; let ignored:*u8=memset(redzone,0,1); _zag_free(p); return 0; } }'

# 8. Large-allocation trailing PROT_NONE guard page (hardware fault on foreign write)
# 600000 + 8 header = 600008 -> page-rounded 602112 -> guard page starts at base+602112 = p+602104.
run_signal_trap "large-alloc-guard-page-fault" "--sanitize=memory --dynamic --needed libc.so.6" \
  'extern fn memset(dst:*u8,value:i32,count:i64)*u8 @cabi; extern fn _zag_malloc(n:i64)*u8; extern fn _zag_free(p:*u8)void; fn main() i32 { unsafe { let p:*u8=_zag_malloc(600000); let guard:*u8=((p as i64)+602104) as *u8; let ignored:*u8=memset(guard,1,1); _zag_free(p); return 0; } }'

# 9. Exit-time memory leak trap
run_trap "exit-memory-leak" "--sanitize=memory" \
  "zag sanitizer: live ordinary allocation at process exit [kind=memory-leak]" \
  'extern fn _zag_malloc(n:i64)*u8; fn leak_raw(n:i64) i64 { unsafe { return (_zag_malloc(n) as i64)+0; } } fn main() i32 { unsafe { let p:*u8=leak_raw(24) as *u8; p.*=1; return 0; } }'

# 10. Clean positive workloads under --sanitize=memory
run_clean "clean-exact-boundary-small" "--sanitize=memory" 42 \
  'fn main() i32 { unsafe { let p:*u8=_zag_malloc(13) as *u8; let i:i64=0; while(i<13){ p[i]=((i+1) as u8); i=i+1; } let sum:i32=(p[0] as i32)+(p[12] as i32)+28; _zag_free(p); return sum; } }'

run_clean "clean-odd-realloc-shrink-grow" "--sanitize=memory" 42 \
  'fn main() i32 { unsafe { let p:*u8=_zag_malloc(21) as *u8; let i:i64=0; while(i<21){ p[i]=((i+10) as u8); i=i+1; } let q:*u8=_zag_realloc(p,11) as *u8; let r:*u8=_zag_realloc(q,37) as *u8; r[36]=22; let ans:i32=(r[0] as i32)+(r[10] as i32)+(r[36] as i32)-10; _zag_free(r); return ans; } }'

run_clean "clean-large-guarded-alloc" "--sanitize=memory" 41 \
  'extern fn _zag_malloc(n:i64)*u8; extern fn _zag_free(p:*u8)void; fn main() i32 { unsafe { let p:*u8=_zag_malloc(600000); p[0]=19; p[599999]=22; let sum:i32=(p[0] as i32)+(p[599999] as i32); _zag_free(p); return sum; } }'

run_clean "clean-interleaved-structs" "--sanitize=memory" 42 \
  'struct Pair { a:i64, b:i64 } fn main() i32 { unsafe { let p1:*Pair=_zag_malloc(16) as *Pair; let p2:*Pair=_zag_malloc(16) as *Pair; p1.*.a=10; p1.*.b=12; p2.*.a=9; p2.*.b=11; let total:i64=p1.*.a+p1.*.b+p2.*.a+p2.*.b; _zag_free(p1); _zag_free(p2); return total as i32; } }'

run_clean "clean-quarantine-poison-witness" "--sanitize=memory --dynamic --needed libc.so.6" 42 \
  'extern fn memchr(src:*const u8,value:i32,count:i64)*u8 @cabi @borrows; fn main() i32 { unsafe { let p:*i8=_zag_malloc(16) as *i8; p[8]=7; let stale_addr:i64=(p as i64)+0; _zag_free(p); let stale:*const u8=stale_addr as *const u8; let found:*u8=memchr(stale,165,16); if(found==null as *u8){ return 1; } return 42; } }'

echo "════ v2-sanitizer-hardening pass=$pass fail=$fail ════"
[ "$fail" -eq 0 ]
