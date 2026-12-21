#!/usr/bin/env bash
# Typed v2 GPU launch & buffer capability contract and @kernel/@device effect
# isolation gate.
#
# Honesty boundary: this suite validates semantic @kernel/@device host-effect
# isolation and native CPU execution of the typed launch/buffer/guard-canary/
# CPU-fallback contract. It does NOT submit work to a physical GPU or claim
# physical GPU / Linux native DRM certification.
set -euo pipefail

cd "$(dirname "$0")/.."
ZNC="${ZNC:-./znc}"
case "$ZNC" in /*) ;; *) ZNC="$PWD/${ZNC#./}";; esac

if [ ! -x "$ZNC" ]; then
    echo "  XX  $ZNC missing — build znc first or set ZNC"
    echo "──── v2 gpu launch contract: pass=0 fail=1 ────"
    exit 1
fi

tmp=$(mktemp -d /tmp/zag-v2-gpu-launch-contract.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
pass=0
fail=0

project() {
    mkdir -p "$tmp/$1"
    printf 'name = "%s"\nversion = "0"\nedition = "2027"\n' "$1" > "$tmp/$1/zag.mod"
}

expect_effect_reject() {
    local name=$1
    local label=$2
    local source=$3
    project "$name"
    printf '%s\n' "$source" > "$tmp/$name/main.zag"
    if (cd "$tmp/$name" && "$ZNC" check main.zag --no-zagd --no-analyze) >"$tmp/$name/log" 2>&1; then
        echo "  XX  accepted forbidden effect: $label"
        fail=$((fail + 1))
    elif grep -q 'E0002' "$tmp/$name/log"; then
        echo "  ok  rejects forbidden effect (E0002): $label"
        pass=$((pass + 1))
    else
        echo "  XX  rejection lacked E0002: $label"
        sed -n '1,12p' "$tmp/$name/log"
        fail=$((fail + 1))
    fi
}

expect_check_ok() {
    local name=$1
    local label=$2
    local source=$3
    project "$name"
    printf '%s\n' "$source" > "$tmp/$name/main.zag"
    if (cd "$tmp/$name" && "$ZNC" check main.zag --no-zagd --no-analyze) >"$tmp/$name/log" 2>&1; then
        echo "  ok  accepts valid device/kernel code: $label"
        pass=$((pass + 1))
    else
        echo "  XX  unexpectedly rejected valid device/kernel code: $label"
        sed -n '1,12p' "$tmp/$name/log"
        fail=$((fail + 1))
    fi
}

echo "── @kernel / @device effect isolation (Alloc, Lock, IO, transitive) ──"

# Direct @kernel violations
expect_effect_reject kernel_alloc '@kernel + Alloc (zalloc)' \
    'fn bad() void @kernel { let buf: []i32 = zalloc(4); zfree(buf); } fn main() void {}'
expect_effect_reject kernel_lock '@kernel + Lock (lock)' \
    'fn bad() void @kernel { lock(); } fn main() void {}'
expect_effect_reject kernel_io '@kernel + IO (print_i32)' \
    'fn bad() void @kernel { print_i32(1); } fn main() void {}'

# Direct @device violations
expect_effect_reject device_alloc '@device + Alloc (zalloc)' \
    'fn helper() i32 @device { let buf: []i32 = zalloc(4); zfree(buf); return 1; } fn main() void {}'
expect_effect_reject device_lock '@device + Lock (lock)' \
    'fn helper() i32 @device { lock(); return 1; } fn main() void {}'
expect_effect_reject device_io '@device + IO (print_i32)' \
    'fn helper() i32 @device { print_i32(7); return 1; } fn main() void {}'
expect_effect_reject device_gpu_host '@device + GPUHost (@gpuAlloc)' \
    'fn helper() void @device { unsafe { let p: *device i32 = @gpuAlloc(16); } } fn main() void {}'

# Transitive leakage through unannotated helper into @device and @kernel
expect_effect_reject device_transitive_alloc '@device transitive Alloc via helper' \
    'fn leak() void { let buf: []i32 = zalloc(8); zfree(buf); } fn dev() void @device { leak(); } fn main() void {}'
expect_effect_reject device_transitive_lock '@device transitive Lock via helper' \
    'fn leak() void { lock(); } fn dev() void @device { leak(); } fn main() void {}'
expect_effect_reject kernel_transitive_device_io '@kernel -> @device -> IO leak' \
    'fn leak_io() void { print_i32(9); } fn dev() void @device { leak_io(); } fn kern() void @kernel { dev(); } fn main() void {}'

# Positive effect-clean @device helper called from @kernel
expect_check_ok valid_device_and_kernel 'effect-clean @device helper called from @kernel' \
    'fn lane_id() i32 @device { return @gpuThreadIdx(0); } fn fill(out: []i32, v: i32) void @kernel { let i: i32 = lane_id(); if (i < 4) { out[i] = v; } } fn main() void {}'

echo "── native execution: typed GPU launch geometry, buffer, guard-canary & CPU fallback ──"

project contract_exec
mkdir -p "$tmp/contract_exec/selfhost/std"
cp selfhost/std/gpu_launch_contract.zag "$tmp/contract_exec/selfhost/std/gpu_launch_contract.zag"

cat > "$tmp/contract_exec/main.zag" <<'ZAG'
@import("selfhost/std/gpu_launch_contract.zag")

fn test_launch_ok(limits: GpuDeviceLimits) !i32 {
    let geom: GpuLaunchGeometry = GpuLaunchGeometry{
        .grid_x = 16,
        .grid_y = 2,
        .grid_z = 1,
        .workgroup_x = 64,
        .workgroup_y = 2,
        .workgroup_z = 1,
    };
    let checked: GpuCheckedLaunch = try gpu_validate_launch(limits, geom);
    if (checked.workgroup_invocations != 128) { return 1; }
    if (checked.total_workgroups != 32) { return 2; }
    if (checked.total_invocations != 4096) { return 3; }
    return 0;
}

fn test_launch_err(limits: GpuDeviceLimits, geom: GpuLaunchGeometry) !i32 {
    let _checked: GpuCheckedLaunch = try gpu_validate_launch(limits, geom);
    return 0;
}

fn test_buffer_ok(limits: GpuDeviceLimits) !i32 {
    let desc: GpuBufferDescriptor = GpuBufferDescriptor{
        .base_offset = 256,
        .element_count = 1024,
        .element_size = 4,
        .alignment = 16,
        .guard_canary = -1,
        .has_guard_word = true,
    };
    let checked: GpuCheckedBuffer = try gpu_validate_buffer(limits, desc);
    if (checked.payload_bytes != 4096) { return 1; }
    if (checked.total_bytes != 4100) { return 2; }
    return 0;
}

fn test_buffer_err(limits: GpuDeviceLimits, desc: GpuBufferDescriptor) !i32 {
    let _checked: GpuCheckedBuffer = try gpu_validate_buffer(limits, desc);
    return 0;
}

fn test_arm_canary(out: @borrows_mut *i32, count: i64, canary: i32) !i32 {
    try gpu_arm_guard_canary(out, count, canary);
    return 0;
}

fn test_finish_checked(out: @borrows_mut *i32, count: i64, expected: i32, canary: i32, driver_rc: i32) !i32 {
    let outcome: GpuFillOutcome = try gpu_finish_fill_checked(out, count, expected, canary, driver_rc);
    return outcome.driver_rc;
}

fn main() i32 {
    let limits: GpuDeviceLimits = GpuDeviceLimits{
        .max_workgroup_x = 65535,
        .max_workgroup_y = 65535,
        .max_workgroup_z = 65535,
        .max_invocations = 1024,
        .max_storage_range = 16777216,
    };

    // 1. Valid 3D launch geometry
    if ((test_launch_ok(limits) catch -1) != 0) { return 10; }

    // 2. Reject zero, negative, and overflowing launch dimensions with InvalidLaunchGeometry
    let zero_grid: GpuLaunchGeometry = GpuLaunchGeometry{ .grid_x = 0, .grid_y = 1, .grid_z = 1, .workgroup_x = 1, .workgroup_y = 1, .workgroup_z = 1 };
    let neg_wg: GpuLaunchGeometry = GpuLaunchGeometry{ .grid_x = 1, .grid_y = 1, .grid_z = 1, .workgroup_x = 1, .workgroup_y = -4, .workgroup_z = 1 };
    let overflow_grid: GpuLaunchGeometry = GpuLaunchGeometry{ .grid_x = 4000000000, .grid_y = 4000000000, .grid_z = 1, .workgroup_x = 1, .workgroup_y = 1, .workgroup_z = 1 };
    let overflow_wg: GpuLaunchGeometry = GpuLaunchGeometry{ .grid_x = 1, .grid_y = 1, .grid_z = 1, .workgroup_x = 3000000000, .workgroup_y = 4000000000, .workgroup_z = 1 };

    let err_zero: i32 = test_launch_err(limits, zero_grid) catch |e| e;
    let err_neg: i32 = test_launch_err(limits, neg_wg) catch |e| e;
    let err_ovf_g: i32 = test_launch_err(limits, overflow_grid) catch |e| e;
    let err_ovf_w: i32 = test_launch_err(limits, overflow_wg) catch |e| e;
    if (err_zero <= 0 || err_neg != err_zero || err_ovf_g != err_zero || err_ovf_w != err_zero) { return 11; }

    // 3. Reject dimensions exceeding recorded device limits with distinct DeviceLimitExceeded
    let over_x: GpuLaunchGeometry = GpuLaunchGeometry{ .grid_x = 65536, .grid_y = 1, .grid_z = 1, .workgroup_x = 1, .workgroup_y = 1, .workgroup_z = 1 };
    let over_inv: GpuLaunchGeometry = GpuLaunchGeometry{ .grid_x = 1, .grid_y = 1, .grid_z = 1, .workgroup_x = 32, .workgroup_y = 32, .workgroup_z = 2 };
    let err_over_x: i32 = test_launch_err(limits, over_x) catch |e| e;
    let err_over_inv: i32 = test_launch_err(limits, over_inv) catch |e| e;
    if (err_over_x <= 0 || err_over_x != err_over_inv || err_over_x == err_zero) { return 12; }

    // 4. Reject non-positive device limits fail-closed
    let bad_limits: GpuDeviceLimits = GpuDeviceLimits{ .max_workgroup_x = 0, .max_workgroup_y = 1, .max_workgroup_z = 1, .max_invocations = 1, .max_storage_range = 1024 };
    let valid_geom: GpuLaunchGeometry = GpuLaunchGeometry{ .grid_x = 1, .grid_y = 1, .grid_z = 1, .workgroup_x = 1, .workgroup_y = 1, .workgroup_z = 1 };
    let err_bad_lim: i32 = test_launch_err(bad_limits, valid_geom) catch |e| e;
    if (err_bad_lim != err_over_x) { return 13; }

    // 5. Valid device buffer descriptor + invalid alignment/bounds/range rejection
    if ((test_buffer_ok(limits) catch -1) != 0) { return 20; }

    let bad_align: GpuBufferDescriptor = GpuBufferDescriptor{ .base_offset = 12, .element_count = 8, .element_size = 4, .alignment = 16, .guard_canary = -1, .has_guard_word = true };
    let non_pow2: GpuBufferDescriptor = GpuBufferDescriptor{ .base_offset = 0, .element_count = 8, .element_size = 4, .alignment = 12, .guard_canary = -1, .has_guard_word = true };
    let over_storage: GpuBufferDescriptor = GpuBufferDescriptor{ .base_offset = 0, .element_count = 4194304, .element_size = 4, .alignment = 16, .guard_canary = -1, .has_guard_word = true };
    let err_align: i32 = test_buffer_err(limits, bad_align) catch |e| e;
    let err_pow2: i32 = test_buffer_err(limits, non_pow2) catch |e| e;
    let err_range: i32 = test_buffer_err(limits, over_storage) catch |e| e;
    if (err_align <= 0 || err_pow2 != err_align) { return 21; }
    if (err_range != err_over_x) { return 22; }

    // 6. Guard-canary verification and deterministic CPU fallback recovery
    let out: *i32 = _zag_malloc(64) as *i32;
    if (out == null as *i32) { return 30; }
    let canary: i32 = -13579;

    // 6a. DeviceVerified path (driver_rc == 0, all payload slots match, canary intact)
    out[0] = 42; out[1] = 42; out[2] = 42; out[3] = 42;
    if ((test_arm_canary(out, 4, canary) catch -1) != 0) { _zag_free(out as *u8); return 31; }
    let o_ok: GpuFillOutcome = gpu_finish_fill(out, 4, 42, canary, 0);
    if (o_ok.verdict != GpuDispatchVerdict.DeviceVerified || o_ok.verified_elements != 4) { _zag_free(out as *u8); return 32; }

    // 6b. CpuFallbackRecovered on driver error (driver_rc != 0, canary intact)
    out[0] = 0; out[1] = 0; out[2] = 0; out[3] = 0;
    let o_drv: GpuFillOutcome = gpu_finish_fill(out, 4, -7, canary, -1);
    if (o_drv.verdict != GpuDispatchVerdict.CpuFallbackRecovered || o_drv.verified_elements != 4) { _zag_free(out as *u8); return 33; }
    if (out[0] != -7 || out[1] != -7 || out[2] != -7 || out[3] != -7 || out[4] != canary) { _zag_free(out as *u8); return 34; }

    // 6c. CpuFallbackRecovered on corrupted payload word with intact canary
    out[2] = 999;
    let o_val: GpuFillOutcome = gpu_finish_fill(out, 4, -7, canary, 0);
    if (o_val.verdict != GpuDispatchVerdict.CpuFallbackRecovered || out[2] != -7 || out[4] != canary) { _zag_free(out as *u8); return 35; }

    // 6d. GuardCanaryCorrupted hard failure (never silently recovered by CPU fallback)
    out[4] = 0;
    let o_guard: GpuFillOutcome = gpu_finish_fill(out, 4, -7, canary, 0);
    if (o_guard.verdict != GpuDispatchVerdict.GuardCanaryCorrupted) { _zag_free(out as *u8); return 36; }
    let err_guard: i32 = test_finish_checked(out, 4, -7, canary, 0) catch |e| e;
    _zag_free(out as *u8);
    if (err_guard <= 0 || err_guard == err_align) { return 37; }
    _zag_println("PASS typed v2 GPU launch contract (CPU-side contract witness; no physical GPU claimed)");
    return 0;
}
ZAG

if (cd "$tmp/contract_exec" && "$ZNC" main.zag --no-zagd --no-analyze -o contract_exec) >"$tmp/contract_exec/build.log" 2>&1 &&
   [ -x "$tmp/contract_exec/contract_exec" ] &&
   "$tmp/contract_exec/contract_exec" >"$tmp/contract_exec/run.log" 2>&1 &&
   grep -q 'PASS typed v2 GPU launch contract' "$tmp/contract_exec/run.log"; then
    echo "  ok  typed GPU launch geometry, buffer descriptor, guard-canary & CPU fallback pass"
    pass=$((pass + 1))
else
    echo "  XX  typed GPU launch contract native execution failed"
    sed -n '1,20p' "$tmp/contract_exec/build.log" 2>/dev/null || true
    sed -n '1,20p' "$tmp/contract_exec/run.log" 2>/dev/null || true
    fail=$((fail + 1))
fi

echo "──── v2 gpu launch contract: pass=$pass fail=$fail ────"
[ "$fail" -eq 0 ]
