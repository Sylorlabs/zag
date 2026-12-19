#!/usr/bin/env bash
set -euo pipefail

# Regression + RSS measurement test for Foundation 1 self-host memory reduction.
# Pure Zag + bash: compiles a multi-module fixture exercising structs, tagged
# unions, enums, generics, methods, closures, sema, ZIR, and native x86-64
# lowering/encoding, verifies deterministic byte-identical output and clean
# execution (plus --sanitize=memory leak check on the fixture), and records
# compiler RSS via /usr/bin/time -f.

cd "$(dirname "$0")/.."
compiler=$(realpath "${ZNC:-./znc}")
baseline_compiler="${ZNC_BASE:-}"
flags=(--no-zagd --no-analyze --no-foreground-cache)

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

cat >"$tmp/types.zag" <<'ZAG'
@import("std/list.zag")

pub enum OpKind { Add, Sub, Mul }

pub struct Pair[T] {
    left: T,
    right: T,
}

pub union Expr {
    lit: i64,
    pair: Pair[i64],
}

pub fn make_pair[T](a: T, b: T) Pair[T] {
    return Pair[T]{ .left = a, .right = b };
}

pub fn (p: Pair[i64]) sum() i64 {
    return p.left + p.right;
}

pub fn eval_op(k: OpKind, a: i64, b: i64) i64 {
    return switch (k) {
        .Add => a + b,
        .Sub => a - b,
        .Mul => a * b,
    };
}
ZAG

cat >"$tmp/ops.zag" <<'ZAG'
@import("types.zag") as ty
@import("std/list.zag")

pub fn @noalloc @total combine(a: i64, b: i64) i64 {
    let p: ty.Pair[i64] = ty.make_pair[i64](a, b);
    let s: i64 = p.sum();
    let d: i64 = ty.eval_op(ty.OpKind.Sub, a, b);
    return ty.eval_op(ty.OpKind.Add, s, d);
}

pub fn accumulate(n: i32) i64 {
    let xs: ArrayList[i64] = make[i64](16);
    let i: i32 = 0;
    while (i < n) {
        let e: ty.Expr = ty.Expr{ .pair = ty.make_pair[i64]((i as i64) + 1, (i as i64) * 2) };
        let v: i64 = switch (e) {
            .lit => |x| x,
            .pair => |p| p.left + p.right,
        };
        push[i64](&xs, combine(v, i as i64));
        i = i + 1;
    }
    let total: i64 = 0;
    let j: i32 = 0;
    while (j < len[i64](xs)) {
        total = total + get[i64](xs, j);
        j = j + 1;
    }
    free[i64](&xs);
    return total;
}
ZAG

cat >"$tmp/main.zag" <<'ZAG'
@import("ops.zag") as ops
@import("types.zag") as ty

fn main() i32 {
    let total: i64 = ops.accumulate(32);
    // Expected: sum_{i=0}^{31} combine(3*i + 1, i) = sum_{i=0}^{31} (6*i + 2)
    // = 6 * (31 * 32 / 2) + 64 = 2976 + 64 = 3040
    if (total != 3040) { return 1; }
    let p: ty.Pair[i64] = ty.make_pair[i64](19, 23);
    if (p.sum() != 42) { return 2; }
    return 0;
}
ZAG

# Copy std/list.zag and std/rt.zag so the temp multi-module project resolves std imports.
mkdir -p "$tmp/std"
cp std/list.zag std/rt.zag "$tmp/std/"

# 1. Compile multi-module test twice and require byte-identical deterministic output.
/usr/bin/time -f "multi-module compile-1 seconds=%e max_rss_kib=%M" \
    "$compiler" "$tmp/main.zag" "${flags[@]}" -o "$tmp/app1"
/usr/bin/time -f "multi-module compile-2 seconds=%e max_rss_kib=%M" \
    "$compiler" "$tmp/main.zag" "${flags[@]}" -o "$tmp/app2"
cmp "$tmp/app1" "$tmp/app2"
chmod +x "$tmp/app1"
"$tmp/app1"
echo "PASS multi-module compile determinism and execution"

# 2. Verify zero heap leaks in the compiled multi-module binary under --sanitize=memory.
"$compiler" "$tmp/main.zag" "${flags[@]}" --sanitize=memory -o "$tmp/app_san"
chmod +x "$tmp/app_san"
"$tmp/app_san"
echo "PASS multi-module --sanitize=memory zero-leak execution"

# 3. If a baseline compiler is provided (ZNC_BASE), verify byte-identical output
#    on both the multi-module fixture and full self-host compilation, and report RSS.
if [ -n "$baseline_compiler" ]; then
    base_bin=$(realpath "$baseline_compiler")
    "$base_bin" "$tmp/main.zag" "${flags[@]}" -o "$tmp/app_base"
    cmp "$tmp/app_base" "$tmp/app1"
    echo "PASS multi-module output byte-identical to baseline compiler"

    /usr/bin/time -f "selfhost base seconds=%e max_rss_kib=%M" \
        "$base_bin" selfhost/native/znc.zag "${flags[@]}" -o "$tmp/znc_from_base"
    /usr/bin/time -f "selfhost current seconds=%e max_rss_kib=%M" \
        "$compiler" selfhost/native/znc.zag "${flags[@]}" -o "$tmp/znc_from_current"
    sha256sum "$tmp/znc_from_base" "$tmp/znc_from_current"
    cmp "$tmp/znc_from_base" "$tmp/znc_from_current"
    echo "PASS self-host image byte-identical to baseline compiler"
else
    /usr/bin/time -f "selfhost current seconds=%e max_rss_kib=%M" \
        "$compiler" selfhost/native/znc.zag "${flags[@]}" -o "$tmp/znc_selfhost"
    chmod +x "$tmp/znc_selfhost"
    "$tmp/znc_selfhost" "$tmp/main.zag" "${flags[@]}" -o "$tmp/app_stage2"
    cmp "$tmp/app1" "$tmp/app_stage2"
    echo "PASS self-host stage2 output byte-identical"
fi
