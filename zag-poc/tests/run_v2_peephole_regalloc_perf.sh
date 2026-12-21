#!/usr/bin/env bash
# Wave 4A: Native x86-64 Register Allocation & Peephole Hot-Loop Performance
# Differential execution equivalence & instruction-count / binary-size regression
# suite (pure Zag + bash — zero C, Python, or Zig).
#
# Usage:
#   ZNC=./znc bash tests/run_v2_peephole_regalloc_perf.sh
#   ZNC=./znc-new ZNC_BASE=./znc-base bash tests/run_v2_peephole_regalloc_perf.sh
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
if [ -d "$SCRIPT_DIR/../selfhost/native" ]; then
    cd "$SCRIPT_DIR/.."
elif [ -d "$PWD/selfhost/native" ]; then
    :
elif [ -d "$PWD/zag-poc/selfhost/native" ]; then
    cd "$PWD/zag-poc"
fi

ZNC="${ZNC:-$PWD/znc}"
ZNC_BASE="${ZNC_BASE:-}"
case "$ZNC" in /*) ;; *) ZNC="$PWD/${ZNC#./}" ;; esac
if [ -n "$ZNC_BASE" ]; then
    case "$ZNC_BASE" in /*) ;; *) ZNC_BASE="$PWD/${ZNC_BASE#./}" ;; esac
fi

if [ ! -x "$ZNC" ]; then
    echo "XX peephole-regalloc-perf: missing executable compiler: $ZNC" >&2
    exit 2
fi
if [ -n "$ZNC_BASE" ] && [ ! -x "$ZNC_BASE" ]; then
    echo "XX peephole-regalloc-perf: missing baseline compiler: $ZNC_BASE" >&2
    exit 2
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/zag-wave4a-perf.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

pass=0
fail=0
total_new_bytes=0
total_base_bytes=0
total_new_insns=0
total_base_insns=0

ZNC_FLAGS=(--no-zagd --no-analyze --no-foreground-cache)

measure_insns() {
    local bin="$1"
    if command -v objdump >/dev/null 2>&1; then
        objdump -d "$bin" 2>/dev/null | grep -Ec '^[[:space:]]+[0-9a-f]+:' || echo 0
    else
        echo 0
    fi
}

# run_workload <name> <expected_exit> <expected_stdout> <zag_source>
run_workload() {
    local name="$1"
    local want_exit="$2"
    local want_out="$3"
    local src="$4"
    local dir="$WORK/$name"
    mkdir -p "$dir"
    printf 'name = "wave4a_%s"\nversion = "0"\nedition = "2026"\n' "$name" > "$dir/zag.mod"
    printf '%s\n' "$src" > "$dir/main.zag"

    if ! (cd "$dir" && "$ZNC" main.zag "${ZNC_FLAGS[@]}" -o "$dir/bin_new" >"$dir/build_new.log" 2>&1); then
        echo "  XX  $name (compile failed)"
        sed -n '1,12p' "$dir/build_new.log"
        fail=$((fail + 1))
        return
    fi
    if [ ! -x "$dir/bin_new" ]; then
        echo "  XX  $name (no executable emitted)"
        fail=$((fail + 1))
        return
    fi

    local got_out=""
    local got_exit=0
    set +e
    got_out="$("$dir/bin_new" 2>"$dir/stderr_new")"
    got_exit=$?
    set -e

    if [ "$got_exit" -ne "$want_exit" ] || [ "$got_out" != "$want_out" ]; then
        echo "  XX  $name (got exit=$got_exit stdout='$got_out', want exit=$want_exit stdout='$want_out')"
        sed -n '1,8p' "$dir/stderr_new"
        fail=$((fail + 1))
        return
    fi

    local sz_new
    sz_new="$(wc -c < "$dir/bin_new" | tr -d ' ')"
    local ins_new
    ins_new="$(measure_insns "$dir/bin_new")"
    total_new_bytes=$((total_new_bytes + sz_new))
    total_new_insns=$((total_new_insns + ins_new))

    if [ -n "$ZNC_BASE" ]; then
        if ! (cd "$dir" && "$ZNC_BASE" main.zag "${ZNC_FLAGS[@]}" -o "$dir/bin_base" >"$dir/build_base.log" 2>&1); then
            echo "  XX  $name (baseline compile failed)"
            sed -n '1,12p' "$dir/build_base.log"
            fail=$((fail + 1))
            return
        fi
        local base_out=""
        local base_exit=0
        set +e
        base_out="$("$dir/bin_base" 2>"$dir/stderr_base")"
        base_exit=$?
        set -e
        if [ "$got_exit" -ne "$base_exit" ] || [ "$got_out" != "$base_out" ]; then
            echo "  XX  $name (differential mismatch vs baseline: new=$got_exit/'$got_out' base=$base_exit/'$base_out')"
            fail=$((fail + 1))
            return
        fi
        local sz_base
        sz_base="$(wc -c < "$dir/bin_base" | tr -d ' ')"
        local ins_base
        ins_base="$(measure_insns "$dir/bin_base")"
        total_base_bytes=$((total_base_bytes + sz_base))
        total_base_insns=$((total_base_insns + ins_base))
        if [ "$sz_new" -gt "$sz_base" ]; then
            echo "  XX  $name (binary size regressed: new=${sz_new}B > base=${sz_base}B)"
            fail=$((fail + 1))
            return
        fi
        echo "  ok  $name (exit=$got_exit bytes=${sz_base}->${sz_new} insns=${ins_base}->${ins_new})"
    else
        echo "  ok  $name (exit=$got_exit bytes=${sz_new} insns=${ins_new})"
    fi
    pass=$((pass + 1))
}

echo "── Wave 4A: Native x86-64 Regalloc & Peephole Hot-Loop Suite ──"

# 1. Array sum with 4 parameters + inner-loop induction & accumulator variables.
#    Stresses loop-weighted regalloc prioritization + R9a in-place RMW + R8c LEA.
run_workload "array_sum" 0 "0:7:32896:-64" '
fn sum_range(xs: []i32, n: i32, bias: i32, scale: i32) i32 {
    let offset: i32 = bias * scale;
    let acc: i32 = 0;
    let i: i32 = 0;
    while (i < n) {
        acc = acc + xs[i];
        i = i + 1;
    }
    return acc + offset;
}
fn main() i32 {
    let empty: []i32 = zalloc_i(1);
    let r0: i32 = sum_range(empty, 0, 0, 1);

    let one: []i32 = zalloc_i(1);
    one[0] = 7;
    let r1: i32 = sum_range(one, 1, 0, 1);

    let n: i32 = 256;
    let arr: []i32 = zalloc_i(n);
    let k: i32 = 0;
    while (k < n) {
        arr[k] = k + 1;
        k = k + 1;
    }
    let r2: i32 = sum_range(arr, n, 0, 1);

    let neg: []i32 = zalloc_i(8);
    let j: i32 = 0;
    while (j < 8) {
        neg[j] = 0 - (j + 1);
        j = j + 1;
    }
    let r3: i32 = sum_range(neg, 8, 0 - 7, 4);

    _zag_print(_zag_i64_to_str(r0 as i64)); _zag_print(":");
    _zag_print(_zag_i64_to_str(r1 as i64)); _zag_print(":");
    _zag_print(_zag_i64_to_str(r2 as i64)); _zag_print(":");
    _zag_print(_zag_i64_to_str(r3 as i64));
    return 0;
}
'

# 2. Byte scan over []u8: counts matches and locates first/last index across
#    empty, single-byte, absent, and dense-match boundary inputs.
run_workload "byte_scan" 0 "0:-1:1:0:4:2:5:0" '
fn count_byte(buf: []u8, target: u8, start: i32, limit: i32) i32 {
    let cnt: i32 = 0;
    let i: i32 = start;
    while (i < limit) {
        if (buf[i] == target) {
            cnt = cnt + 1;
        }
        i = i + 1;
    }
    return cnt;
}
fn find_first(buf: []u8, target: u8, limit: i32) i32 {
    let i: i32 = 0;
    while (i < limit) {
        if (buf[i] == target) { return i; }
        i = i + 1;
    }
    return 0 - 1;
}
fn main() i32 {
    let s0: []u8 = "";
    let s1: []u8 = "z";
    let s2: []u8 = "abracadabra";
    let c0: i32 = count_byte(s0, 97, 0, s0.len);
    let f0: i32 = find_first(s0, 97, s0.len);
    let c1: i32 = count_byte(s1, 122, 0, s1.len);
    let f1: i32 = find_first(s1, 122, s1.len);
    let c2: i32 = count_byte(s2, 97, 1, s2.len);
    let f2: i32 = find_first(s2, 114, s2.len);
    let c3: i32 = count_byte(s2, 97, 0, s2.len);
    let c4: i32 = count_byte(s2, 120, 0, s2.len);

    _zag_print(_zag_i64_to_str(c0 as i64)); _zag_print(":");
    _zag_print(_zag_i64_to_str(f0 as i64)); _zag_print(":");
    _zag_print(_zag_i64_to_str(c1 as i64)); _zag_print(":");
    _zag_print(_zag_i64_to_str(f1 as i64)); _zag_print(":");
    _zag_print(_zag_i64_to_str(c2 as i64)); _zag_print(":");
    _zag_print(_zag_i64_to_str(f2 as i64)); _zag_print(":");
    _zag_print(_zag_i64_to_str(c3 as i64)); _zag_print(":");
    _zag_print(_zag_i64_to_str(c4 as i64));
    return 0;
}
'

# 3. Prefix-sum (in-place + checksum) across boundary lengths n=0, 1, 7, 64.
run_workload "prefix_sum" 0 "0:13:84:45760" '
fn prefix_checksum(buf: []i32, n: i32, seed: i32) i32 {
    let run: i32 = seed;
    let i: i32 = 0;
    while (i < n) {
        run = run + buf[i];
        buf[i] = run;
        i = i + 1;
    }
    let chk: i32 = 0;
    let j: i32 = 0;
    while (j < n) {
        chk = chk + buf[j];
        j = j + 1;
    }
    return chk;
}
fn run_case(n: i32, seed: i32) i32 {
    let alloc_n: i32 = n;
    if (alloc_n < 1) { alloc_n = 1; }
    let a: []i32 = zalloc_i(alloc_n);
    let i: i32 = 0;
    while (i < n) {
        a[i] = i + 1;
        i = i + 1;
    }
    return prefix_checksum(a, n, seed);
}
fn main() i32 {
    let p0: i32 = run_case(0, 5);
    let p1: i32 = run_case(1, 12);
    let p7: i32 = run_case(7, 0);
    let p64: i32 = run_case(64, 0);
    _zag_print(_zag_i64_to_str(p0 as i64)); _zag_print(":");
    _zag_print(_zag_i64_to_str(p1 as i64)); _zag_print(":");
    _zag_print(_zag_i64_to_str(p7 as i64)); _zag_print(":");
    _zag_print(_zag_i64_to_str(p64 as i64));
    return 0;
}
'

# 4. Nested loop with 5 parameters + outer/inner induction variables.
#    Directly exercises loop-depth weighting (depth 2 weight=256 > depth 1=16 > entry=1).
run_workload "nested_loop" 0 "0:312:19406" '
fn nested_accum(rows: i32, cols: i32, a: i32, b: i32, c: i32) i32 {
    let base: i32 = a + b + c;
    let total: i32 = 0;
    let r: i32 = 0;
    while (r < rows) {
        let row_acc: i32 = 0;
        let k: i32 = 0;
        while (k < cols) {
            row_acc = row_acc + (r * 3 + k * 2 + 1);
            k = k + 1;
        }
        total = total + row_acc;
        r = r + 1;
    }
    return total + base;
}
fn main() i32 {
    let v0: i32 = nested_accum(0, 10, 0, 0, 0);
    let v1: i32 = nested_accum(4, 6, 10, 20, 30);
    let v2: i32 = nested_accum(20, 20, 1, 2, 3);
    _zag_print(_zag_i64_to_str(v0 as i64)); _zag_print(":");
    _zag_print(_zag_i64_to_str(v1 as i64)); _zag_print(":");
    _zag_print(_zag_i64_to_str(v2 as i64));
    return 0;
}
'

# 5. Branchy loop with live CPU flags (<, <=, >, >=, ==, !=, negative & zero crossings).
#    Guards against any flag-clobbering peephole rewrite before Jcc/SETCC.
run_workload "branchy_live_flags" 0 "42:1333:0" '
fn branchy_score(lo: i32, hi: i32) i32 {
    let acc: i32 = 0;
    let i: i32 = lo;
    while (i <= hi) {
        let d: i32 = i - 3;
        if (d == 0) {
            acc = acc + 100;
        } else if (d < 0) {
            if (i <= (0 - 2)) {
                acc = acc - i;
            } else {
                acc = acc + 7;
            }
        } else if (d >= 10) {
            if ((i % 2) != 0) {
                acc = acc + i * 2;
            } else {
                acc = acc + i;
            }
        } else {
            acc = acc + d;
        }
        i = i + 1;
    }
    return acc;
}
fn main() i32 {
    let s1: i32 = branchy_score(0 - 5, 2);
    let s2: i32 = branchy_score(0 - 10, 40);
    let s3: i32 = branchy_score(5, 4);
    _zag_print(_zag_i64_to_str(s1 as i64)); _zag_print(":");
    _zag_print(_zag_i64_to_str(s2 as i64)); _zag_print(":");
    _zag_print(_zag_i64_to_str(s3 as i64));
    return 0;
}
'

# 6. Pointer-aliasing safety test: mutates a stack local through a raw pointer
#    between stores and reloads to prove neither regalloc nor BB store-to-load
#    forwarding ever serves a stale register value.
run_workload "alias_safety" 0 "186:42" '
fn bump(p: *i32, delta: i32) void {
    p.* = p.* + delta;
}
fn main() i32 {
    let x: i32 = 10;
    let p: *i32 = &x;
    let acc: i32 = 0;
    let i: i32 = 0;
    while (i < 6) {
        x = x + 1;
        p.* = p.* + 2;
        bump(p, 3);
        acc = acc + x;
        i = i + 1;
    }
    let y: i32 = 40;
    let q: *i32 = &y;
    q.* = q.* + 2;
    _zag_print(_zag_i64_to_str(acc as i64)); _zag_print(":");
    _zag_print(_zag_i64_to_str(y as i64));
    return 0;
}
'

if [ -n "$ZNC_BASE" ]; then
    echo "── Aggregate size/instruction comparison (base -> new) ──"
    echo "   total bytes : ${total_base_bytes} -> ${total_new_bytes}"
    echo "   total insns : ${total_base_insns} -> ${total_new_insns}"
    if [ "$total_new_bytes" -ge "$total_base_bytes" ]; then
        echo "  XX  expected strict aggregate binary size reduction (new=${total_new_bytes} >= base=${total_base_bytes})"
        fail=$((fail + 1))
    else
        echo "  ok  aggregate binary size reduced by $((total_base_bytes - total_new_bytes)) bytes"
        pass=$((pass + 1))
    fi
    if [ "$total_base_insns" -gt 0 ]; then
        if [ "$total_new_insns" -ge "$total_base_insns" ]; then
            echo "  XX  expected strict aggregate instruction count reduction (new=${total_new_insns} >= base=${total_base_insns})"
            fail=$((fail + 1))
        else
            echo "  ok  aggregate instruction count reduced by $((total_base_insns - total_new_insns)) instructions"
            pass=$((pass + 1))
        fi
    fi
fi

echo "════ v2-peephole-regalloc-perf pass=$pass fail=$fail ════"
[ "$fail" -eq 0 ]
