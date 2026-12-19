#!/usr/bin/env bash
# Edition-2027 checked DebugAllocator verification suite:
#   - Negative compile tests: @noalloc and @realtime callers must reject
#     DebugAllocator allocation/reclamation via Zag's effect prover (E0002),
#     and edition-2026 modules must reject importing edition-2027 DebugAllocator
#     at the edition boundary (E0200).
#   - Positive runtime tests: alloc/zeroed/read/write/resize/free lifecycle,
#     peak live bytes (high-water mark) & cumulative byte accounting, explicit
#     leak detection catching intentional leaks, and fail-closed double-free
#     (direct + ABA generation reuse), foreign-handle, use-after-free, and
#     out-of-bounds rejection.
set -eu
cd "$(dirname "$0")/.."
ZNC=${ZNC:-"$PWD/znc"}
case "$ZNC" in
  /*) ;;
  *) ZNC="$PWD/${ZNC#./}" ;;
esac
tmp=$(mktemp -d /tmp/zag-v2-debug-allocator.XXXXXX)
trap 'rm -rf "$tmp"' EXIT

pass=0
fail=0

make_case() {
  local name=$1
  local edition=${2:-2027}
  mkdir -p "$tmp/$name"
  printf 'name = "%s"\nversion = "0"\nedition = "%s"\n' "$name" "$edition" >"$tmp/$name/zag.mod"
  ln -s "$PWD/selfhost/std" "$tmp/$name/std"
}

expect_compile_reject() {
  local name=$1
  local desc=$2
  local diag_re=$3
  if (cd "$tmp/$name" && "$ZNC" main.zag -o out --safety=checked --no-zagd) >"$tmp/$name/log" 2>&1 || [ -e "$tmp/$name/out" ]; then
    echo "  XX  $desc (compiled or left artifact)"
    sed -n '1,20p' "$tmp/$name/log"
    fail=$((fail + 1))
  elif grep -Eq "$diag_re" "$tmp/$name/log"; then
    echo "  ok  $desc"
    pass=$((pass + 1))
  else
    echo "  XX  $desc (missing expected diagnostic: $diag_re)"
    sed -n '1,20p' "$tmp/$name/log"
    fail=$((fail + 1))
  fi
}

expect_runtime_ok() {
  local name=$1
  local desc=$2
  local expected_rc=$3
  if (cd "$tmp/$name" && "$ZNC" main.zag -o out --safety=checked --no-zagd) >"$tmp/$name/log" 2>&1 && [ -x "$tmp/$name/out" ]; then
    set +e
    "$tmp/$name/out" >"$tmp/$name/stdout" 2>"$tmp/$name/stderr"
    local rc=$?
    set -e
    if [ "$rc" -eq "$expected_rc" ]; then
      echo "  ok  $desc"
      pass=$((pass + 1))
    else
      echo "  XX  $desc (exit=$rc, expected=$expected_rc)"
      sed -n '1,20p' "$tmp/$name/log"
      sed -n '1,10p' "$tmp/$name/stderr"
      fail=$((fail + 1))
    fi
  else
    echo "  XX  $desc (did not compile)"
    sed -n '1,24p' "$tmp/$name/log"
    fail=$((fail + 1))
  fi
}

# ── Negative compile tests ───────────────────────────────────────────────────

make_case neg_noalloc_allocate 2027
cat >"$tmp/neg_noalloc_allocate/main.zag" <<'EOF'
@import("std/debug_allocator.zag")

fn bad(dbg: *DebugAllocator) !DebugAllocation @noalloc {
    return try debug_allocator_allocate(dbg, 32, 8);
}

fn main() i32 { return 0; }
EOF
expect_compile_reject neg_noalloc_allocate "@noalloc rejects debug_allocator_allocate (E0002)" 'E0002|forbidden effect|violation'

make_case neg_realtime_allocate 2027
cat >"$tmp/neg_realtime_allocate/main.zag" <<'EOF'
@import("std/debug_allocator.zag")

fn bad(dbg: *DebugAllocator) !DebugAllocation @realtime {
    return try dbg.allocate(32, 8);
}

fn main() i32 { return 0; }
EOF
expect_compile_reject neg_realtime_allocate "@realtime rejects DebugAllocator.allocate (E0002)" 'E0002|forbidden effect|violation'

make_case neg_noalloc_deallocate 2027
cat >"$tmp/neg_noalloc_deallocate/main.zag" <<'EOF'
@import("std/debug_allocator.zag")

fn bad(dbg: *DebugAllocator, h: DebugAllocation) !void @noalloc {
    try debug_allocator_deallocate(dbg, h);
    return;
}

fn main() i32 { return 0; }
EOF
expect_compile_reject neg_noalloc_deallocate "@noalloc rejects debug_allocator_deallocate (E0002)" 'E0002|forbidden effect|violation'

make_case neg_edition_2026 2026
cat >"$tmp/neg_edition_2026/main.zag" <<'EOF'
@import("std/debug_allocator.zag")

fn main() i32 { return 0; }
EOF
expect_compile_reject neg_edition_2026 "edition-2026 rejects edition-2027 DebugAllocator (E0200)" 'E0200'

# ── Positive runtime execution tests ─────────────────────────────────────────

make_case pos_lifecycle 2027
cat >"$tmp/pos_lifecycle/main.zag" <<'EOF'
@import("std/debug_allocator.zag")

fn try_read(dbg: *DebugAllocator, h: DebugAllocation, idx: i64) !i32 {
    let b: u8 = try debug_allocator_read_u8(dbg, h, idx);
    return b as i32;
}

fn work() !i32 {
    let dbg: DebugAllocator = try debug_allocator_init(1, 32);

    // Zeroed allocation clears bytes.
    let h1: DebugAllocation = try dbg.allocate_zeroed(16, 8);
    let z0: u8 = try debug_allocator_read_u8(&dbg, h1, 0);
    let z15: u8 = try debug_allocator_read_u8(&dbg, h1, 15);
    if (z0 != 0 || z15 != 0) { return 1; }

    try debug_allocator_write_u8(&dbg, h1, 0, 19);
    try debug_allocator_write_u8(&dbg, h1, 15, 23);

    // Resize preserves overlap bytes and retires old generation.
    let h2: DebugAllocation = try dbg.resize(h1, 48, 8);
    if (h2.generation <= h1.generation || h2.len != 48) { return 2; }
    let r0: u8 = try debug_allocator_read_u8(&dbg, h2, 0);
    let r15: u8 = try debug_allocator_read_u8(&dbg, h2, 15);
    if (r0 != 19 || r15 != 23) { return 3; }

    // Stale pre-resize handle fails closed on read.
    let stale_rc: i32 = try_read(&dbg, h1, 0) catch 99;
    if (stale_rc != 99) { return 4; }

    // Out-of-bounds read fails closed.
    let oob_rc: i32 = try_read(&dbg, h2, 48) catch 98;
    if (oob_rc != 98) { return 5; }

    try dbg.deallocate(h2);
    if (debug_allocator_check_leaks(&dbg) != 0) { return 6; }
    try dbg.deinit();
    return (r0 as i32) + (r15 as i32);
}

fn main() i32 {
    return work() catch 9;
}
EOF
expect_runtime_ok pos_lifecycle "alloc/zeroed/write/resize/free lifecycle and clean deinit" 42

make_case pos_peak_accounting 2027
cat >"$tmp/pos_peak_accounting/main.zag" <<'EOF'
@import("std/debug_allocator.zag")

fn work() !i32 {
    let dbg: DebugAllocator = try debug_allocator_init(2, 16);

    let a: DebugAllocation = try dbg.allocate(64, 8);
    let t1: DebugAllocatorTelemetry = dbg.telemetry();
    if (t1.live_count != 1 || t1.live_bytes != 64 || t1.peak_live_bytes != 64 ||
        t1.total_allocated_bytes != 64 || t1.total_freed_bytes != 0) {
        return 1;
    }

    let b: DebugAllocation = try dbg.allocate(128, 8);
    let t2: DebugAllocatorTelemetry = dbg.telemetry();
    if (t2.live_count != 2 || t2.live_bytes != 192 || t2.peak_live_bytes != 192 ||
        t2.total_allocated_bytes != 192 || t2.total_freed_bytes != 0) {
        return 2;
    }

    try dbg.deallocate(b);
    let t3: DebugAllocatorTelemetry = dbg.telemetry();
    if (t3.live_count != 1 || t3.live_bytes != 64 || t3.peak_live_bytes != 192 ||
        t3.total_allocated_bytes != 192 || t3.total_freed_bytes != 128) {
        return 3;
    }

    let c: DebugAllocation = try dbg.allocate(32, 4);
    let t4: DebugAllocatorTelemetry = dbg.telemetry();
    if (t4.live_count != 2 || t4.live_bytes != 96 || t4.peak_live_bytes != 192 ||
        t4.total_allocated_bytes != 224 || t4.total_freed_bytes != 128) {
        return 4;
    }

    try dbg.deallocate(a);
    try dbg.deallocate(c);
    let t5: DebugAllocatorTelemetry = dbg.telemetry();
    if (t5.live_count != 0 || t5.live_bytes != 0 || t5.peak_live_bytes != 192 ||
        t5.total_allocated_bytes != 224 || t5.total_freed_bytes != 224 ||
        t5.total_allocations != 3 || t5.total_frees != 3) {
        return 5;
    }

    if (debug_allocator_check_leaks(&dbg) != 0) { return 6; }
    try dbg.deinit();
    return 42;
}

fn main() i32 {
    return work() catch 9;
}
EOF
expect_runtime_ok pos_peak_accounting "peak live bytes high-water mark and cumulative byte accounting" 42

make_case pos_leak_detection 2027
cat >"$tmp/pos_leak_detection/main.zag" <<'EOF'
@import("std/debug_allocator.zag")

fn attempt_deinit(dbg: *DebugAllocator) !i32 @alloc {
    try debug_allocator_deinit(dbg);
    return 1;
}

fn work() !i32 {
    let dbg: DebugAllocator = try debug_allocator_init(3, 16);
    let h1: DebugAllocation = try dbg.allocate(24, 8);
    let h2: DebugAllocation = try dbg.allocate(40, 8);
    let h3: DebugAllocation = try dbg.allocate(56, 8);

    // Free only h2; h1 and h3 are intentionally leaked.
    try dbg.deallocate(h2);

    let leaks: i64 = debug_allocator_check_leaks(&dbg);
    if (leaks != 2) { return 1; }
    if (dbg.check_leaks() != 2) { return 2; }

    let t: DebugAllocatorTelemetry = dbg.telemetry();
    if (t.live_count != 2 || t.live_bytes != 80 || t.peak_live_bytes != 120) {
        return 3;
    }

    // deinit must reclaim metadata/backing and fail closed with LeaksDetected.
    let deinit_rc: i32 = attempt_deinit(&dbg) catch 42;
    if (deinit_rc != 42) { return 4; }
    return 42;
}

fn main() i32 {
    return work() catch 9;
}
EOF
expect_runtime_ok pos_leak_detection "leak detection reports exact leak count and deinit fails closed" 42

make_case pos_double_free_and_foreign 2027
cat >"$tmp/pos_double_free_and_foreign/main.zag" <<'EOF'
@import("std/debug_allocator.zag")

fn attempt_free(dbg: *DebugAllocator, h: DebugAllocation) !i32 @alloc {
    try debug_allocator_deallocate(dbg, h);
    return 1;
}

fn attempt_read(dbg: *DebugAllocator, h: DebugAllocation) !i32 {
    let b: u8 = try debug_allocator_read_u8(dbg, h, 0);
    return b as i32;
}

fn work() !i32 {
    let dbg1: DebugAllocator = try debug_allocator_init(101, 4);
    let dbg2: DebugAllocator = try debug_allocator_init(102, 4);

    let h1: DebugAllocation = try dbg1.allocate(32, 8);
    try debug_allocator_write_u8(&dbg1, h1, 0, 77);

    // Foreign-handle free through dbg2 must fail closed.
    let foreign_rc: i32 = attempt_free(&dbg2, h1) catch 0;
    if (foreign_rc != 0) { return 1; }

    // Normal free through owning dbg1 succeeds.
    try dbg1.deallocate(h1);

    // Use-after-free read must fail closed.
    let uaf_rc: i32 = attempt_read(&dbg1, h1) catch 0;
    if (uaf_rc != 0) { return 2; }

    // Direct double-free on freed slot must fail closed.
    let df1_rc: i32 = attempt_free(&dbg1, h1) catch 0;
    if (df1_rc != 0) { return 3; }

    // Re-allocate into the same slot (ABA reuse with bumped generation).
    let h2: DebugAllocation = try dbg1.allocate(32, 8);
    if (h2.slot != h1.slot || h2.generation <= h1.generation) { return 4; }

    // Stale ABA handle h1 must still fail closed on deallocate without freeing h2.
    let df2_rc: i32 = attempt_free(&dbg1, h1) catch 0;
    if (df2_rc != 0) { return 5; }

    // h2 must still be live and readable.
    try debug_allocator_write_u8(&dbg1, h2, 0, 42);
    let v: u8 = try debug_allocator_read_u8(&dbg1, h2, 0);
    if (v != 42) { return 6; }

    try dbg1.deallocate(h2);

    let t1: DebugAllocatorTelemetry = dbg1.telemetry();
    let t2: DebugAllocatorTelemetry = dbg2.telemetry();
    if (t1.double_free_rejections != 2 || t1.live_count != 0) { return 7; }
    if (t2.foreign_handle_rejections != 1 || t2.live_count != 0) { return 8; }

    try dbg1.deinit();
    try dbg2.deinit();
    return 42;
}

fn main() i32 {
    return work() catch 9;
}
EOF
expect_runtime_ok pos_double_free_and_foreign "double-free (direct + ABA), use-after-free, and foreign-handle rejection" 42

echo "debug-allocator suite: pass=$pass fail=$fail"
[ "$fail" -eq 0 ]
