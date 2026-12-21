#!/usr/bin/env bash
# Wave 2D MMIO register contract suite:
# - Positive runtime tests over software-backed memory regions:
#   exact 8/16/32/64-bit little-endian transactions, out-of-range rejection,
#   natural alignment rejection (offset and base pointer), and checked 32-bit
#   bit-set / bit-clear register operations.
# - Negative compile tests:
#   @borrows MmioRegion return/uncontracted-call escape, raw volatile outside
#   unsafe, wrong width / *const store, and @pure effect boundary rejection.
set -eu
cd "$(dirname "$0")/.."
ZNC=${ZNC:-"$PWD/znc"}
case "$ZNC" in /*) ;; *) ZNC="$PWD/${ZNC#./}";; esac
tmp=$(mktemp -d /tmp/zag-mmio-contract.XXXXXX)
trap 'rm -rf "$tmp"' EXIT

make_case() {
  mkdir -p "$tmp/$1"
  printf 'name = "%s"\nversion = "0"\nedition = "2027"\n' "$1" >"$tmp/$1/zag.mod"
  ln -s "$PWD/selfhost/std" "$tmp/$1/std"
}

run_positive() {
  local name=$1 desc=$2
  if (cd "$tmp/$name" && "$ZNC" main.zag -o out --safety=checked --no-zagd) >"$tmp/$name/log" 2>&1 && [ -x "$tmp/$name/out" ]; then
    set +e
    "$tmp/$name/out"
    rc=$?
    set -e
    if [ "$rc" -eq 42 ]; then
      echo "  ok  $desc"
    else
      echo "  XX  $desc (exit=$rc)"
      sed -n '1,20p' "$tmp/$name/log"
      exit 1
    fi
  else
    echo "  XX  $desc (did not compile)"
    sed -n '1,20p' "$tmp/$name/log"
    exit 1
  fi
}

reject_compile() {
  local name=$1 needle=$2 desc=$3
  if (cd "$tmp/$name" && "$ZNC" main.zag -o out --safety=checked --no-zagd) >"$tmp/$name/log" 2>&1 || [ -e "$tmp/$name/out" ]; then
    echo "  XX  $desc (unexpectedly compiled)"
    sed -n '1,20p' "$tmp/$name/log"
    exit 1
  fi
  if [ -n "$needle" ] && ! grep -Eq "$needle" "$tmp/$name/log"; then
    echo "  XX  $desc (missing expected diagnostic: $needle)"
    sed -n '1,20p' "$tmp/$name/log"
    exit 1
  fi
  echo "  ok  $desc"
}

# ── Positive runtime tests ──────────────────────────────────────────────────

make_case exact_widths_le
cat <<'EOF' >"$tmp/exact_widths_le/main.zag"
@import("std/mmio.zag")

fn work() !i32 {
    let word: u64 = 0;
    unsafe {
        let base: *mut u8 = (&word) as *mut u8;
        let region: MmioRegion = try mmio_region(base, 8);

        // 64-bit write and exact little-endian sub-width reads.
        try mmio_write64(region, 0, 0x0102030405060708);
        let v64: u64 = try mmio_read64(region, 0);
        if (v64 != 0x0102030405060708) { return 1; }

        let lo32: u32 = try mmio_read32(region, 0);
        let hi32: u32 = try mmio_read32(region, 4);
        if (lo32 != 0x05060708) { return 2; }
        if (hi32 != 0x01020304) { return 3; }

        let h0: u16 = try mmio_read16(region, 0);
        let h1: u16 = try mmio_read16(region, 2);
        let h2: u16 = try mmio_read16(region, 4);
        let h3: u16 = try mmio_read16(region, 6);
        if (h0 != 0x0708) { return 4; }
        if (h1 != 0x0506) { return 5; }
        if (h2 != 0x0304) { return 6; }
        if (h3 != 0x0102) { return 7; }

        let b0: u8 = try mmio_read8(region, 0);
        let b7: u8 = try mmio_read8(region, 7);
        if (b0 != 0x08) { return 8; }
        if (b7 != 0x01) { return 9; }

        // Sub-width writes update only their exact little-endian byte range.
        try mmio_write16(region, 2, 0xabcd);
        if ((try mmio_read32(region, 0)) != 0xabcd0708) { return 10; }

        try mmio_write32(region, 4, 0x11223344);
        if ((try mmio_read64(region, 0)) != 0x11223344abcd0708) { return 11; }

        try mmio_write8(region, 0, 0xef);
        if ((try mmio_read16(region, 0)) != 0x07ef) { return 12; }
    }
    return 42;
}

fn main() i32 {
    return work() catch 99;
}
EOF
run_positive exact_widths_le "exact 8/16/32/64-bit little-endian MMIO transactions"

make_case bitfield_ops
cat <<'EOF' >"$tmp/bitfield_ops/main.zag"
@import("std/mmio.zag")

fn work() !i32 {
    let word: u64 = 0;
    unsafe {
        let base: *mut u8 = (&word) as *mut u8;
        let region: MmioRegion = try mmio_region(base, 8);

        try mmio_write32(region, 0, 0x00ff0010);
        let after_set: u32 = try mmio_set_bits32(region, 0, 0x00000f05);
        if (after_set != 0x00ff0f15) { return 1; }
        if ((try mmio_read32(region, 0)) != 0x00ff0f15) { return 2; }

        let after_clear: u32 = try mmio_clear_bits32(region, 0, 0x000f0011);
        if (after_clear != 0x00f00f04) { return 3; }
        if ((try mmio_read32(region, 0)) != 0x00f00f04) { return 4; }

        // Adjacent 32-bit register remains untouched.
        if ((try mmio_read32(region, 4)) != 0) { return 5; }
    }
    return 42;
}

fn main() i32 {
    return work() catch 99;
}
EOF
run_positive bitfield_ops "checked 32-bit bit-set and bit-clear MMIO register operations"

make_case bounds_reject
cat <<'EOF' >"$tmp/bounds_reject/main.zag"
@import("std/mmio.zag")

fn _try_expect_err_u16(r: @borrows MmioRegion, off: i64) !i32 { let _v: u16 = try mmio_read16(r, off); return 0; }
fn expect_err_u16(r: @borrows MmioRegion, off: i64) i32 { return _try_expect_err_u16(r, off) catch |e| e; }

fn _try_expect_err_u32(r: @borrows MmioRegion, off: i64) !i32 { let _v: u32 = try mmio_read32(r, off); return 0; }
fn expect_err_u32(r: @borrows MmioRegion, off: i64) i32 { return _try_expect_err_u32(r, off) catch |e| e; }

fn _try_expect_err_u64(r: @borrows MmioRegion, off: i64) !i32 { let _v: u64 = try mmio_read64(r, off); return 0; }
fn expect_err_u64(r: @borrows MmioRegion, off: i64) i32 { return _try_expect_err_u64(r, off) catch |e| e; }

fn _try_expect_err_w16(r: @borrows MmioRegion, off: i64) !i32 { try mmio_write16(r, off, 1); return 0; }
fn expect_err_w16(r: @borrows MmioRegion, off: i64) i32 { return _try_expect_err_w16(r, off) catch |e| e; }

fn _try_expect_err_w32(r: @borrows MmioRegion, off: i64) !i32 { try mmio_write32(r, off, 1); return 0; }
fn expect_err_w32(r: @borrows MmioRegion, off: i64) i32 { return _try_expect_err_w32(r, off) catch |e| e; }

fn _try_expect_err_w64(r: @borrows MmioRegion, off: i64) !i32 { try mmio_write64(r, off, 1); return 0; }
fn expect_err_w64(r: @borrows MmioRegion, off: i64) i32 { return _try_expect_err_w64(r, off) catch |e| e; }

fn _try_expect_err_set32(r: @borrows MmioRegion, off: i64) !i32 { let _v: u32 = try mmio_set_bits32(r, off, 1); return 0; }
fn expect_err_set32(r: @borrows MmioRegion, off: i64) i32 { return _try_expect_err_set32(r, off) catch |e| e; }

fn _try_expect_err_clr32(r: @borrows MmioRegion, off: i64) !i32 { let _v: u32 = try mmio_clear_bits32(r, off, 1); return 0; }
fn expect_err_clr32(r: @borrows MmioRegion, off: i64) i32 { return _try_expect_err_clr32(r, off) catch |e| e; }

fn work() !i32 {
    let word: u64 = 0;
    unsafe {
        let base: *mut u8 = (&word) as *mut u8;
        let region: MmioRegion = try mmio_region(base, 8);

        if (expect_err_u16(region, -2) == 0) { return 1; }
        if (expect_err_u16(region, 7) == 0) { return 2; }
        if (expect_err_w16(region, 8) == 0) { return 3; }

        if (expect_err_u32(region, -4) == 0) { return 4; }
        if (expect_err_u32(region, 6) == 0) { return 5; }
        if (expect_err_w32(region, 8) == 0) { return 6; }

        if (expect_err_u64(region, -8) == 0) { return 7; }
        if (expect_err_u64(region, 4) == 0) { return 8; }
        if (expect_err_w64(region, 1) == 0) { return 9; }

        if (expect_err_set32(region, 6) == 0) { return 10; }
        if (expect_err_clr32(region, 6) == 0) { return 11; }

        let tiny: MmioRegion = try mmio_region(base, 3);
        if (expect_err_u32(tiny, 0) == 0) { return 12; }
        if (expect_err_u64(tiny, 0) == 0) { return 13; }
    }
    return 42;
}

fn main() i32 {
    return work() catch 99;
}
EOF
run_positive bounds_reject "out-of-range rejection across 16/32/64-bit and bit-field MMIO helpers"

make_case align_reject
cat <<'EOF' >"$tmp/align_reject/main.zag"
@import("std/mmio.zag")

struct TwoWords { a: u64, b: u64 }

fn _try_code_r16(r: @borrows MmioRegion, off: i64) !i32 { let _v: u16 = try mmio_read16(r, off); return 0; }
fn code_r16(r: @borrows MmioRegion, off: i64) i32 { return _try_code_r16(r, off) catch |e| e; }

fn _try_code_w16(r: @borrows MmioRegion, off: i64) !i32 { try mmio_write16(r, off, 7); return 0; }
fn code_w16(r: @borrows MmioRegion, off: i64) i32 { return _try_code_w16(r, off) catch |e| e; }

fn _try_code_r32(r: @borrows MmioRegion, off: i64) !i32 { let _v: u32 = try mmio_read32(r, off); return 0; }
fn code_r32(r: @borrows MmioRegion, off: i64) i32 { return _try_code_r32(r, off) catch |e| e; }

fn _try_code_w32(r: @borrows MmioRegion, off: i64) !i32 { try mmio_write32(r, off, 7); return 0; }
fn code_w32(r: @borrows MmioRegion, off: i64) i32 { return _try_code_w32(r, off) catch |e| e; }

fn _try_code_r64(r: @borrows MmioRegion, off: i64) !i32 { let _v: u64 = try mmio_read64(r, off); return 0; }
fn code_r64(r: @borrows MmioRegion, off: i64) i32 { return _try_code_r64(r, off) catch |e| e; }

fn _try_code_w64(r: @borrows MmioRegion, off: i64) !i32 { try mmio_write64(r, off, 7); return 0; }
fn code_w64(r: @borrows MmioRegion, off: i64) i32 { return _try_code_w64(r, off) catch |e| e; }

fn _try_code_set32(r: @borrows MmioRegion, off: i64) !i32 { let _v: u32 = try mmio_set_bits32(r, off, 1); return 0; }
fn code_set32(r: @borrows MmioRegion, off: i64) i32 { return _try_code_set32(r, off) catch |e| e; }

fn _try_code_clr32(r: @borrows MmioRegion, off: i64) !i32 { let _v: u32 = try mmio_clear_bits32(r, off, 1); return 0; }
fn code_clr32(r: @borrows MmioRegion, off: i64) i32 { return _try_code_clr32(r, off) catch |e| e; }

fn work() !i32 {
    let pair: TwoWords = TwoWords{ .a = 0, .b = 0 };
    unsafe {
        let base: *mut u8 = (&pair) as *mut u8;
        let region: MmioRegion = try mmio_region(base, 16);

        // Misaligned offsets on an aligned base.
        let mis16: i32 = code_r16(region, 1);
        let oob16: i32 = code_r16(region, 16);
        if (mis16 <= 0 || oob16 <= 0 || mis16 == oob16) { return 1; }
        if (code_w16(region, 3) != mis16) { return 2; }
        if (code_r32(region, 2) != mis16) { return 3; }
        if (code_w32(region, 2) != mis16) { return 4; }
        if (code_r64(region, 4) != mis16) { return 5; }
        if (code_w64(region, 4) != mis16) { return 6; }
        if (code_set32(region, 2) != mis16) { return 7; }
        if (code_clr32(region, 2) != mis16) { return 8; }

        // Misaligned base pointer (odd address): 8-bit succeeds, 16/32/64-bit reject.
        let odd_base: *mut u8 = base + 1;
        let odd_region: MmioRegion = try mmio_region(odd_base, 15);
        try mmio_write8(odd_region, 0, 0x5a);
        if ((try mmio_read8(odd_region, 0)) != 0x5a) { return 9; }
        if (code_r16(odd_region, 0) != mis16) { return 10; }
        if (code_w16(odd_region, 0) != mis16) { return 11; }
        if (code_r32(odd_region, 0) != mis16) { return 12; }
        if (code_r64(odd_region, 0) != mis16) { return 13; }

        // 2-byte aligned base: 16-bit succeeds, 32-bit rejects.
        let half_base: *mut u8 = base + 2;
        let half_region: MmioRegion = try mmio_region(half_base, 14);
        try mmio_write16(half_region, 0, 0x1234);
        if ((try mmio_read16(half_region, 0)) != 0x1234) { return 14; }
        if (code_r32(half_region, 0) != mis16) { return 15; }

        // 4-byte aligned base: 32-bit succeeds, 64-bit rejects.
        let dword_base: *mut u8 = base + 4;
        let dword_region: MmioRegion = try mmio_region(dword_base, 12);
        try mmio_write32(dword_region, 0, 0x01020304);
        if ((try mmio_read32(dword_region, 0)) != 0x01020304) { return 16; }
        if (code_r64(dword_region, 0) != mis16) { return 17; }
        if (code_w64(dword_region, 0) != mis16) { return 18; }
    }
    return 42;
}

fn main() i32 {
    return work() catch 99;
}
EOF
run_positive align_reject "natural alignment rejection for both misaligned offsets and misaligned bases"

# ── Negative compile tests ──────────────────────────────────────────────────

make_case neg_borrow_escape_call
cat <<'EOF' >"$tmp/neg_borrow_escape_call/main.zag"
@import("std/mmio.zag")

fn sink(region: MmioRegion) i32 {
    return region.len as i32;
}

fn forward(region: @borrows MmioRegion) i32 {
    return sink(region);
}

fn main() i32 {
    return 0;
}
EOF
reject_compile neg_borrow_escape_call "escapes through uncontracted call" \
  "rejects @borrows MmioRegion escape through uncontracted call"

make_case neg_borrow_escape_return
cat <<'EOF' >"$tmp/neg_borrow_escape_return/main.zag"
@import("std/mmio.zag")

fn leak(region: @borrows MmioRegion) MmioRegion {
    return region;
}

fn main() i32 {
    return 0;
}
EOF
reject_compile neg_borrow_escape_return "borrow|return|escape" \
  "rejects returning a parameter-local @borrows MmioRegion"

make_case neg_unsafe_volatile64
cat <<'EOF' >"$tmp/neg_unsafe_volatile64/main.zag"
fn main() i32 {
    let v: u64 = 0;
    let p: *mut u64 = (&v) as *mut u64;
    let _x: u64 = @volatileLoad(p) as u64;
    return 0;
}
EOF
reject_compile neg_unsafe_volatile64 "requires unsafe" \
  "rejects raw 64-bit @volatileLoad outside unsafe"

make_case neg_wrong_width64
cat <<'EOF' >"$tmp/neg_wrong_width64/main.zag"
fn main() i32 {
    let v: u32 = 0;
    unsafe {
        let p: *mut u32 = (&v) as *mut u32;
        let _x: i64 = @volatileLoad(p);
    }
    return 0;
}
EOF
reject_compile neg_wrong_width64 "volatile/MMIO requires" \
  "rejects 64-bit @volatileLoad on non-64-bit pointer"

make_case neg_const_store32
cat <<'EOF' >"$tmp/neg_const_store32/main.zag"
fn main() i32 {
    let v: u32 = 0;
    unsafe {
        let p: *const u32 = (&v) as *const u32;
        @volatileStore32(p, 7);
    }
    return 0;
}
EOF
reject_compile neg_const_store32 "cannot write through \*const" \
  "rejects 32-bit @volatileStore32 through *const pointer"

make_case neg_pure_mmio
cat <<'EOF' >"$tmp/neg_pure_mmio/main.zag"
@import("std/mmio.zag")

@pure fn bad(region: @borrows MmioRegion) !u32 {
    return mmio_read32(region, 0);
}

fn main() i32 {
    return 0;
}
EOF
reject_compile neg_pure_mmio "pure|Unsafe|effect" \
  "rejects @pure function calling unsafe MMIO register helper"

echo "v2 MMIO contract suite passed"
