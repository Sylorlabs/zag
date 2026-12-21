#!/usr/bin/env bash
# run_v2_vector_widening.sh — Wave 3A x86-64 execution-equivalence & fail-closed
# refusal gate for wrapping integer subtraction reductions (`vector.sub` /
# `i32-word-sub` / SSE2 `psubq` / AVX2 & AVX-512 `vpsubq`).
#
# Following AGENTS.md ("Shape checks do not prove arithmetic" & "Read refusal=
# before trusting any measurement"):
#   1. Verifies `znc view --level native --vectorize=on` reports
#      `lowering=zir-direct`, has NO `refusal=`, emits `vector.sub` + `vpsubq` +
#      `vmovdqu-load-idx` with zero register-carry spills in the hot loop, and
#      selects the requested x86-64 microarchitecture rung (v1/v2/v3/v4).
#   2. Compiles the ZIR-direct equivalence fixture with `--vectorize=on` and
#      `--vectorize=off` across all four x86-64 rungs and executes both,
#      comparing vectorized subtraction reductions bit-for-bit against scalar
#      references over boundary trip counts (0, 1, 2, 3, 4, 7, 8, 15, 16, 17,
#      63, 64, 65, plus 0..99 seeded sweeps), negative bounds (0, -1, INT_MIN,
#      runtime negative i32), overflow boundaries (INT_MAX / INT_MIN seeds),
#      unaligned pointer phases (+4, +8, +28), and composed add+sub loops.
#   3. Verifies fail-closed refusal on unsupported patterns: non-associative
#      reversed subtraction (`a[i] - s`), float subtraction (`f32`/`f64`),
#      sub-word elements (`*u8`/`*i16`), call in loop body, extra store,
#      increment-before-access, conditional nonzero start, non-unit step (+2),
#      and short static trip count (< 8).
set -euo pipefail

# Locate zag-poc root whether invoked from zag-poc/tests or standalone.
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
if [ -f "$SCRIPT_DIR/../selfhost/vectorize.zag" ]; then
    cd "$SCRIPT_DIR/.."
elif [ -f "./selfhost/vectorize.zag" ]; then
    :
elif [ -f "./zag-poc/selfhost/vectorize.zag" ]; then
    cd "./zag-poc"
else
    echo "run_v2_vector_widening.sh: must be run from zag-poc/ or repo root" >&2
    exit 1
fi

if [ -f "./tests/portable.sh" ]; then
    # shellcheck disable=SC1091
    . ./tests/portable.sh
fi

ZNC=${ZNC:-./znc}
case "$ZNC" in /*) ;; *) ZNC="$PWD/${ZNC#./}";; esac
if [ ! -x "$ZNC" ]; then
    echo "run_v2_vector_widening.sh: compiler not executable: $ZNC" >&2
    exit 1
fi

tmp=$(mktemp -d /tmp/zag-vwiden.XXXXXX)
trap 'rm -rf "$tmp"' EXIT

# ── Fixture 1: ZIR-direct execution-equivalence & negative-pattern suite ─────
cat > "$tmp/equiv_sub.zag" <<'ZAG_EOF'
fn noop(v: i32) i32 {
    return v;
}

// Positive: unit-stride wrapping integer subtraction reduction (s = s - a[i]).
fn vec_sub(a: *i32, n: i32) i32 {
    let s: i32 = 0;
    let i: i32 = 0;
    while (i < n) {
        s = s - a[i];
        i = i + 1;
    }
    return s;
}

// Positive: seeded subtraction reduction (exercises nonzero / overflow initial).
fn vec_sub_seeded(a: *i32, n: i32, initial: i32) i32 {
    let s: i32 = initial;
    let i: i32 = 0;
    while (i < n) {
        s = s - a[i];
        i = i + 1;
    }
    return s;
}

// Positive: composed add + sub reductions sharing one accumulator slot.
fn vec_add_then_sub(a: *i32, b: *i32, n: i32, initial: i32) i32 {
    let s: i32 = initial;
    let i: i32 = 0;
    let j: i32 = 0;
    while (i < n) {
        s = s + a[i];
        i = i + 1;
    }
    while (j < n) {
        s = s - b[j];
        j = j + 1;
    }
    return s;
}

// Genuine scalar reference (call in body forces reject code 10).
fn sub_with_call(a: *i32, n: i32) i32 {
    let s: i32 = 0;
    let i: i32 = 0;
    while (i < n) {
        s = s - noop(a[i]);
        i = i + 1;
    }
    return s;
}

fn ref_sub_seeded(a: *i32, n: i32, initial: i32) i32 {
    let s: i32 = initial;
    let i: i32 = 0;
    while (i < n) {
        s = s - noop(a[i]);
        i = i + 1;
    }
    return s;
}

fn ref_add_then_sub(a: *i32, b: *i32, n: i32, initial: i32) i32 {
    let s: i32 = initial;
    let i: i32 = 0;
    while (i < n) {
        s = s + noop(a[i]) - noop(b[i]);
        i = i + 1;
    }
    return s;
}

// Negative (must reject code 5): alternating-sign subtraction `a[i] - s`
// is NOT associative and must NOT be vectorized.
fn sub_reversed(a: *i32, n: i32) i32 {
    let s: i32 = 0;
    let i: i32 = 0;
    while (i < n) {
        s = a[i] - s;
        i = i + 1;
    }
    return s;
}

fn ref_sub_reversed(a: *i32, n: i32) i32 {
    let s: i32 = 0;
    let i: i32 = 0;
    while (i < n) {
        s = noop(a[i]) - s;
        i = i + 1;
    }
    return s;
}

// Negative (must reject code 10): observable extra store in body.
fn sub_with_extra_store(a: *i32, n: i32) i32 {
    let s: i32 = 0;
    let i: i32 = 0;
    let count: i32 = 0;
    while (i < n) {
        s = s - a[i];
        i = i + 1;
        count = count + 1;
    }
    return s + count;
}

// Negative (must reject code 12): IV incremented before array read.
fn sub_inc_before_read(a: *i32, n: i32) i32 {
    let s: i32 = 0;
    let i: i32 = 0;
    while (i < n) {
        i = i + 1;
        s = s - a[i];
    }
    return s;
}

// Negative (must reject code 3): conditional nonzero start.
fn sub_shifted_start(a: *i32, n: i32) i32 {
    let s: i32 = 0;
    let i: i32 = 0;
    if (n > 0) { i = 1; }
    while (i < n) {
        s = s - a[i];
        i = i + 1;
    }
    return s;
}

// Negative (must reject code 12): non-unit step (+2).
fn sub_step2(a: *i32, n: i32) i32 {
    let s: i32 = 0;
    let i: i32 = 0;
    while (i < n) {
        s = s - a[i];
        i = i + 2;
    }
    return s;
}

// Negative (must reject code 11): static trip count below policy floor (8).
fn sub_short_const(a: *i32) i32 {
    let s: i32 = 0;
    let i: i32 = 0;
    while (i < 4) {
        s = s - a[i];
        i = i + 1;
    }
    return s;
}

fn check_one(base: i32, n: i32) i32 {
    let p: *i32 = base as *i32;
    let next_base: i32 = base + 8;
    let next: *i32 = next_base as *i32;
    let v: i32 = vec_sub(p, n);
    let r: i32 = sub_with_call(p, n);
    if (v != r) { return 1; }
    if (n > 0) { if (r == 0) { return 2; } }
    let int_max: i32 = 2147483647;
    let int_min: i32 = 0 - 2147483647 - 1;
    if (vec_sub_seeded(p, n, int_max) != ref_sub_seeded(p, n, int_max)) { return 3; }
    if (vec_sub_seeded(p, n, int_min) != ref_sub_seeded(p, n, int_min)) { return 4; }
    if (vec_sub_seeded(p, n, -1) != ref_sub_seeded(p, n, -1)) { return 5; }
    if (vec_add_then_sub(p, next, n, int_max) != ref_add_then_sub(p, next, n, int_max)) { return 6; }
    if (vec_add_then_sub(p, next, n, int_min) != ref_add_then_sub(p, next, n, int_min)) { return 7; }
    return 0;
}

fn main() i32 {
    // Program text segment mapped readable at 0x400000: deterministic non-zero
    // words, identical between vectorized and scalar reference in the same image.
    let base: i32 = 4194304;
    let p: *i32 = base as *i32;
    let next_base: i32 = base + 8;
    let next: *i32 = next_base as *i32;
    let null_address: *i32 = 0 as *i32;
    let int_max: i32 = 2147483647;
    let int_min: i32 = 0 - 2147483647 - 1;

    // Zero and negative trip counts must never dereference base.
    if (vec_sub(null_address, 0) != 0) { return 100; }
    if (vec_sub(null_address, -1) != 0) { return 101; }
    if (vec_sub(null_address, int_min) != 0) { return 102; }
    if (vec_sub_seeded(null_address, 0, int_max) != int_max) { return 103; }
    if (vec_sub_seeded(null_address, -1, int_min) != int_min) { return 104; }
    if (vec_sub_seeded(null_address, int_min, int_min) != int_min) { return 105; }
    if (vec_add_then_sub(null_address, null_address, 0, int_max) != int_max) { return 106; }
    if (vec_add_then_sub(null_address, null_address, int_min, int_min) != int_min) { return 107; }

    // Rejected shapes must retain exact scalar semantics.
    if (sub_reversed(p, 32) != ref_sub_reversed(p, 32)) { return 108; }
    if (sub_reversed(p, 17) != ref_sub_reversed(p, 17)) { return 109; }
    if (sub_with_extra_store(p, 32) != sub_with_call(p, 32) + 32) { return 110; }
    if (sub_inc_before_read(p, 32) != sub_with_call(next, 32)) { return 111; }
    if (sub_shifted_start(p, 32) != sub_with_call(next, 31)) { return 112; }
    if (sub_short_const(p) != sub_with_call(p, 4)) { return 113; }

    // Exact boundary trip counts: 0, 1, 2, 3, 4, 7, 8, 15, 16, 17, 63, 64, 65
    // plus intermediate lane boundaries.
    if (check_one(base, 0) != 0) { return 10; }
    if (check_one(base, 1) != 0) { return 11; }
    if (check_one(base, 2) != 0) { return 12; }
    if (check_one(base, 3) != 0) { return 13; }
    if (check_one(base, 4) != 0) { return 14; }
    if (check_one(base, 5) != 0) { return 15; }
    if (check_one(base, 6) != 0) { return 16; }
    if (check_one(base, 7) != 0) { return 17; }
    if (check_one(base, 8) != 0) { return 18; }
    if (check_one(base, 9) != 0) { return 19; }
    if (check_one(base, 15) != 0) { return 20; }
    if (check_one(base, 16) != 0) { return 21; }
    if (check_one(base, 17) != 0) { return 22; }
    if (check_one(base, 31) != 0) { return 23; }
    if (check_one(base, 32) != 0) { return 24; }
    if (check_one(base, 33) != 0) { return 25; }
    if (check_one(base, 63) != 0) { return 26; }
    if (check_one(base, 64) != 0) { return 27; }
    if (check_one(base, 65) != 0) { return 28; }
    if (check_one(base, 66) != 0) { return 29; }

    // Dense 0..99 sweep with overflow boundary seeds.
    let n: i32 = 0;
    while (n < 100) {
        if (check_one(base, n) != 0) { return 120; }
        n = n + 1;
    }

    // Unaligned pointer phases (+4, +8, +28) across boundary trip counts.
    if (check_one(next_base, 15) != 0) { return 121; }
    if (check_one(next_base, 16) != 0) { return 122; }
    if (check_one(next_base, 65) != 0) { return 123; }
    if (check_one(base + 4, 16) != 0) { return 124; }
    if (check_one(base + 4, 17) != 0) { return 125; }
    if (check_one(base + 4, 65) != 0) { return 126; }
    if (check_one(base + 28, 17) != 0) { return 127; }

    // Runtime negative i32 bound from ELF entry stub.
    let entry: i32 = p[3];
    let code: *i32 = entry as *i32;
    let raw: i32 = code[0];
    let normalized: i32 = raw + noop(0);
    if (normalized >= 0) { return 128; }
    if (vec_sub(null_address, raw) != 0) { return 129; }
    if (vec_sub_seeded(null_address, raw, int_min) != int_min) { return 130; }

    return 0;
}
ZAG_EOF

# ── Fixture 2: Float & sub-word element fail-closed refusal suite ────────────
cat > "$tmp/refusal_types.zag" <<'ZAG_EOF'
fn sub_f32(a: *f32, n: i32) f32 {
    let s: f32 = 0.0;
    let i: i32 = 0;
    while (i < n) {
        s = s - a[i];
        i = i + 1;
    }
    return s;
}

fn sub_f64(a: *f64, n: i32) f64 {
    let s: f64 = 0.0;
    let i: i32 = 0;
    while (i < n) {
        s = s - a[i];
        i = i + 1;
    }
    return s;
}

fn sub_u8(a: *u8, n: i32) u8 {
    let s: u8 = 0;
    let i: i32 = 0;
    while (i < n) {
        s = s - a[i];
        i = i + 1;
    }
    return s;
}

fn sub_i16(a: *i16, n: i32) i16 {
    let s: i16 = 0;
    let i: i32 = 0;
    while (i < n) {
        s = s - a[i];
        i = i + 1;
    }
    return s;
}

fn main() i32 {
    return 0;
}
ZAG_EOF

# ── Step 1: Fail-closed refusal check on floats & sub-word element types ─────
if ! "$ZNC" view "$tmp/refusal_types.zag" --level native --no-zagd \
        --vectorize=on --no-foreground-cache > "$tmp/refusal.txt" 2>"$tmp/refusal.err"; then
    echo "could not view refusal_types.zag" >&2
    cat "$tmp/refusal.err" >&2
    exit 1
fi
grep -q 'sub_f32: rejected 5:' "$tmp/refusal.txt" \
    || { echo "f32 subtraction was not refused with code 5" >&2; exit 1; }
grep -q 'sub_f64: rejected 5:' "$tmp/refusal.txt" \
    || { echo "f64 subtraction was not refused with code 5" >&2; exit 1; }
grep -q 'sub_u8: rejected 6:' "$tmp/refusal.txt" \
    || { echo "u8 subtraction was not refused with code 6" >&2; exit 1; }
grep -q 'sub_i16: rejected 6:' "$tmp/refusal.txt" \
    || { echo "i16 subtraction was not refused with code 6" >&2; exit 1; }
grep -q 'vectorized=0' "$tmp/refusal.txt" \
    || { echo "refusal_types.zag vectorized an unsupported loop" >&2; exit 1; }
echo "fail-closed type refusals (f32, f64, u8, i16): PASS"

# ── Step 2: Off-by-default boundary check ────────────────────────────────────
if ! "$ZNC" view "$tmp/equiv_sub.zag" --level native --no-zagd \
        --no-foreground-cache > "$tmp/off.txt" 2>"$tmp/off.err"; then
    echo "baseline view failed" >&2
    cat "$tmp/off.err" >&2
    exit 1
fi
grep -q 'vectorized=0' "$tmp/off.txt" \
    || { echo "vectorization ran without --vectorize=on" >&2; exit 1; }
if grep -q 'vector\.sub' "$tmp/off.txt"; then
    echo "vector.sub appeared without --vectorize=on" >&2
    exit 1
fi

# ── Step 3: Executor discovery (Linux x86-64 native or Docker amd64) ─────────
case "$(uname -s):$(uname -m)" in
    Linux:x86_64|Linux:amd64) executor=native ;;
    *) executor=docker ;;
esac
if [ "$executor" = docker ] &&
    { ! command -v docker >/dev/null 2>&1 || ! docker info >/dev/null 2>&1; }; then
    echo "vector widening execution equivalence: SKIP (needs Linux x86-64 or usable Docker)"
    exit 0
fi

run_x86_64() {
    local code=0
    if [ "$executor" = native ]; then
        if declare -F zag_run_bounded >/dev/null 2>&1; then
            zag_run_bounded 300 "$1" || code=$?
        else
            timeout 300 "$1" || code=$?
        fi
        printf 'exit=%s\n' "$code"
    else
        docker run --rm --platform linux/amd64 -i alpine:3.20 \
            sh -c 'cat > /tmp/a && chmod +x /tmp/a && timeout 300 /tmp/a; echo "exit=$?"' < "$1"
    fi
}

# ── Step 4: Per-rung IR, machine lowering, refusal= absence & runtime proof ──
RUNGS="x86-64-v1:sse2:2 x86-64-v2:sse2:2 x86-64-v3:avx2:4 x86-64-v4:avx512:8"
executed=0
build_only=0

for rung in $RUNGS; do
    level=${rung%%:*}
    rest=${rung#*:}
    want_target=${rest%%:*}
    want_lanes=${rest#*:}

    if ! "$ZNC" view "$tmp/equiv_sub.zag" --level native --no-zagd \
            --vectorize=on --cpu="$level" --no-foreground-cache \
            > "$tmp/view_${level}.txt" 2>"$tmp/view_${level}.err"; then
        echo "could not view $level vectorization" >&2
        cat "$tmp/view_${level}.err" >&2
        exit 1
    fi

    # Must actually vectorize on the ZIR-direct route with NO refusal=.
    grep -q "vec_sub: vectorized lanes=$want_lanes op=vector.sub elem=i32" "$tmp/view_${level}.txt" \
        || { echo "vec_sub was NOT vectorized as vector.sub at $level" >&2; exit 1; }
    grep -q "vec_sub_seeded: vectorized lanes=$want_lanes op=vector.sub elem=i32" "$tmp/view_${level}.txt" \
        || { echo "vec_sub_seeded was NOT vectorized as vector.sub at $level" >&2; exit 1; }
    grep -q "vec_add_then_sub: vectorized lanes=$want_lanes op=vector.add elem=i32" "$tmp/view_${level}.txt" \
        || { echo "vec_add_then_sub add loop was NOT vectorized at $level" >&2; exit 1; }
    grep -q "vec_add_then_sub: vectorized lanes=$want_lanes op=vector.sub elem=i32" "$tmp/view_${level}.txt" \
        || { echo "vec_add_then_sub sub loop was NOT vectorized at $level" >&2; exit 1; }
    grep -q 'lowering=zir-direct' "$tmp/view_${level}.txt" \
        || { echo "$level fell back to the AST bridge" >&2; exit 1; }
    if grep -q 'refusal=' "$tmp/view_${level}.txt"; then
        echo "$level reported a ZIR-direct refusal (silent fallback):" >&2
        grep 'refusal=' "$tmp/view_${level}.txt" >&2
        exit 1
    fi
    grep -q "target=$want_target lanes=$want_lanes" "$tmp/view_${level}.txt" \
        || { echo "$level did not select target=$want_target lanes=$want_lanes" >&2; exit 1; }
    grep -q 'vector\.sub ' "$tmp/view_${level}.txt" \
        || { echo "no vector.sub emitted in IR at $level" >&2; exit 1; }
    grep -q 'vmovdqu-load-idx' "$tmp/view_${level}.txt" \
        || { echo "no vmovdqu-load-idx emitted at $level" >&2; exit 1; }
    grep -q 'vpsubq' "$tmp/view_${level}.txt" \
        || { echo "no vpsubq emitted at $level" >&2; exit 1; }

    # Verify zero carry-slot spills inside the synthesized subtraction hot loop.
    hot_sub=$(awk '
        /^\/\/ x86\[/ && /vmovdqu-load-idx/ { in_body = 1 }
        in_body { print }
        in_body && / jl kind=/ { exit }
    ' "$tmp/view_${level}.txt")
    if ! printf '%s\n' "$hot_sub" | grep -q 'vpsubq'; then
        echo "register-carried hot loop for vpsubq not found at $level" >&2
        exit 1
    fi
    if printf '%s\n' "$hot_sub" | grep -Eq ' (load(8|16|32|64)|store(8|16|32|64)|vmovdqu-load|vmovdqu-store) kind='; then
        echo "vector subtraction loop spilled a carry inside its hot body at $level" >&2
        exit 1
    fi

    # Negative refusal assertions in the ZIR-direct fixture.
    grep -q 'sub_reversed: rejected 5:' "$tmp/view_${level}.txt" \
        || { echo "$level admitted non-associative a[i] - s subtraction" >&2; exit 1; }
    grep -q 'sub_with_call: rejected 10:' "$tmp/view_${level}.txt" \
        || { echo "$level admitted call in loop body" >&2; exit 1; }
    grep -q 'sub_with_extra_store: rejected 10:' "$tmp/view_${level}.txt" \
        || { echo "$level admitted extra observable store" >&2; exit 1; }
    grep -q 'sub_inc_before_read: rejected 12:' "$tmp/view_${level}.txt" \
        || { echo "$level admitted increment-before-read loop" >&2; exit 1; }
    grep -q 'sub_shifted_start: rejected 3:' "$tmp/view_${level}.txt" \
        || { echo "$level admitted conditional nonzero start" >&2; exit 1; }
    grep -q 'sub_step2: rejected 12:' "$tmp/view_${level}.txt" \
        || { echo "$level admitted stride-2 loop" >&2; exit 1; }
    grep -q 'sub_short_const: rejected 11:' "$tmp/view_${level}.txt" \
        || { echo "$level admitted short static trip count (< 8)" >&2; exit 1; }

    # Build and execute both --vectorize=on and --vectorize=off binaries.
    for mode in on off; do
        if ! "$ZNC" "$tmp/equiv_sub.zag" --target x86_64 -o "$tmp/sub_${level}_${mode}" \
                --vectorize="$mode" --cpu="$level" --no-zagd --no-analyze --no-foreground-cache \
                >/dev/null 2>"$tmp/build_${level}_${mode}.err"; then
            echo "could not build vectorize=$mode binary for $level" >&2
            cat "$tmp/build_${level}_${mode}.err" >&2
            exit 1
        fi
        out=$(run_x86_64 "$tmp/sub_${level}_${mode}")
        code=${out##*exit=}
        case "$code" in
            0)
                executed=$((executed + 1))
                printf 'vectorize=%-4s %-12s PASS (%s lanes=%s)\n' \
                    "$mode" "$level" "$want_target" "$want_lanes"
                ;;
            132)
                if [ "$want_target" = sse2 ] || [ "$mode" = off ]; then
                    echo "vectorize=$mode for $level raised SIGILL on baseline ISA" >&2
                    exit 1
                fi
                build_only=$((build_only + 1))
                printf 'vectorize=%-4s %-12s BUILD-ONLY (host lacks %s)\n' \
                    "$mode" "$level" "$want_target"
                ;;
            *)
                echo "vectorize=$mode for $level failed equivalence check: $out" >&2
                exit 1
                ;;
        esac
    done
done

echo "vector widening (vector.sub): all four rungs verified; $executed builds executed bit-for-bit equal to scalar"
if [ "$build_only" -gt 0 ]; then
    echo "vector widening (vector.sub): $build_only build(s) verified by construction only (host lacks AVX2/AVX-512)"
fi
