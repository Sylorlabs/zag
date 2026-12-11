#!/usr/bin/env bash
# run_vector_equiv_x86_64.sh — RUNTIME proof of the vector pipeline.
#
# Everything else in the vector suite checks SHAPE: that the right ops were
# emitted, that they decode, that the epilogue survived. None of it proves the
# emitted code computes anything. This does.
#
# It builds tests/vectorize_equiv.zag twice for x86-64 -- once with
# --vectorize=on, once with it off -- and runs BOTH. Each build compares its own
# vectorized sum against its own scalar reference over the same memory, so the
# two binaries need not agree with each other, only each with itself.
#
# Every bug this file was written for passed every shape check in the suite:
#   * a scale-4 vector load over a `*i32`, whose elements are 8 bytes apart, read
#     the wrong data and still decoded perfectly;
#   * a horizontal fold that added the scratch to itself doubled one partial
#     instead of totalling it, and a self-comparison passed for n<2;
#   * a broadcast accumulator was summed once per lane, so the second vector
#     iteration came out L*acc + sum(e) while the first was right;
#   * a scaled-index load with REX.X hardcoded read r10 instead of rdx.
#
# It runs over every x86-64 microarchitecture level. Each level declares a rung
# rather than detecting one, so the 256- and 512-bit paths BUILD anywhere; a
# rung whose instructions the executing CPU does not implement raises #UD and is
# reported as BUILD-only rather than failed. That distinction matters: a host
# without AVX-512 must not be able to turn a correct AVX-512 build red.
#
# Linux x86-64 runs the binaries directly. Other hosts can use Docker's
# amd64 support. Without either executor the check is skipped.
set -euo pipefail
cd "$(dirname "$0")/.."
. ./tests/portable.sh

ZNC=${ZNC:-./znc}
case "$ZNC" in /*) ;; *) ZNC="$PWD/${ZNC#./}";; esac
tmp=$(mktemp -d /tmp/zag-veq.XXXXXX)
trap 'rm -rf "$tmp"' EXIT

case "$(uname -s):$(uname -m)" in
    Linux:x86_64|Linux:amd64) executor=native ;;
    *) executor=docker ;;
esac
if [ "$executor" = docker ] &&
    { ! command -v docker >/dev/null 2>&1 || ! docker info >/dev/null 2>&1; }; then
    echo "vector equivalence: SKIP (needs Linux x86-64 or usable Docker)"
    exit 0
fi

if [ "$executor" = native ]; then
    "$ZNC" selfhost/native/avx512_reduction_encoder_test.zag -o "$tmp/evex_encoder" \
        --no-zagd --no-analyze --no-foreground-cache >/dev/null
    "$tmp/evex_encoder"
    "$ZNC" selfhost/native/fused_vector_add_encoder_test.zag -o "$tmp/fused_encoder" \
        --no-zagd --no-analyze --no-foreground-cache >/dev/null
    "$tmp/fused_encoder"
fi

# level:expected-target:expected-lanes
RUNGS="x86-64-v1:sse2:2 x86-64-v2:sse2:2 x86-64-v3:avx2:4 x86-64-v4:avx512:8"

run_x86_64() {
    local code=0
    if [ "$executor" = native ]; then
        zag_run_bounded 300 "$1" || code=$?
        printf 'exit=%s\n' "$code"
    else
        docker run --rm --platform linux/amd64 -i alpine:3.20 \
            sh -c 'cat > /tmp/a && chmod +x /tmp/a && timeout 300 /tmp/a; echo "exit=$?"' < "$1"
    fi
}

executed=0
build_only=0

for rung in $RUNGS; do
    level=${rung%%:*}
    rest=${rung#*:}
    want_target=${rest%%:*}
    want_lanes=${rest#*:}

    # The vectorized build MUST vectorize, and it MUST be the rung we asked for.
    # A silent fall back to the scalar path would make every exit code 0 and
    # prove nothing; landing on the wrong rung would prove the wrong thing.
    if ! "$ZNC" view tests/vectorize_equiv.zag --level native --no-zagd \
            --vectorize=on --cpu="$level" --no-foreground-cache > "$tmp/view.txt" 2>"$tmp/view.err"; then
        echo "could not view the $level vectorization" >&2; cat "$tmp/view.err" >&2; exit 1
    fi
    grep -q 'vec_sum: vectorized' "$tmp/view.txt" \
        || { echo "the equivalence fixture was NOT vectorized at $level; the run would prove nothing" >&2; exit 1; }
    grep -q 'lowering=zir-direct' "$tmp/view.txt" \
        || { echo "$level fell back to the scalar compiler path" >&2; exit 1; }
    grep -q 'arith.subi %n,' "$tmp/view.txt" &&
        grep -q 'arith.ori ' "$tmp/view.txt" &&
        grep -q 'arith.andi ' "$tmp/view.txt" \
        || { echo "$level did not precompute the signed vector bound with a scalar final element" >&2; exit 1; }
    grep -q 'product: rejected 5:' "$tmp/view.txt" \
        || { echo "$level admitted a non-add reduction" >&2; exit 1; }
    grep -q 'sum_with_extra_store: rejected 10:' "$tmp/view.txt" \
        || { echo "$level admitted an observable extra store" >&2; exit 1; }
    grep -q 'sum_next: rejected 12:' "$tmp/view.txt" \
        || { echo "$level admitted an increment-before-access loop" >&2; exit 1; }
    grep -q 'sum_shifted_start: rejected 3:' "$tmp/view.txt" \
        || { echo "$level admitted a loop with a conditional nonzero start" >&2; exit 1; }
    vector_access=vpaddq-load-idx
    if [ "$want_target" = sse2 ]; then vector_access=vmovdqu-load-idx; fi
    grep -q "$vector_access" "$tmp/view.txt" \
        || { echo "the equivalence fixture did not emit $vector_access at $level" >&2; exit 1; }
    if [ "$want_target" != sse2 ]; then
        group_last_offset=$((3 * want_lanes * 8))
        grep -Eq "vpaddq-load-idx .*disp=$group_last_offset " "$tmp/view.txt" \
            || { echo "the fourth vector group did not reach the encoder at $level" >&2; exit 1; }
        grep -q 'vextract_upper kind=' "$tmp/view.txt" \
            || { echo "$level did not select the register-only reduction leaf" >&2; exit 1; }
    elif grep -q 'vextract_upper kind=' "$tmp/view.txt"; then
        echo "$level selected a leaf that requires AVX instructions" >&2
        exit 1
    fi
    grep -q "target=$want_target lanes=$want_lanes" "$tmp/view.txt" \
        || { echo "$level did not select $want_target/$want_lanes:" >&2
             grep -i 'vectorize-requested' "$tmp/view.txt" >&2 || true; exit 1; }

    for mode in on off; do
        if ! "$ZNC" tests/vectorize_equiv.zag --target x86_64 -o "$tmp/eq_${level}_$mode" \
            --vectorize=$mode --cpu="$level" --no-zagd --no-analyze --no-foreground-cache >/dev/null 2>"$tmp/build.err"; then
            echo "could not build the $mode binary for $level" >&2; cat "$tmp/build.err" >&2; exit 1
        fi
        out=$(run_x86_64 "$tmp/eq_${level}_$mode")
        code=${out##*exit=}
        case "$code" in
            0) ;;
            132)
                if [ "$want_target" = sse2 ] || [ "$mode" = off ]; then
                    echo "the $mode build for $level raised SIGILL in the baseline instruction set" >&2
                    exit 1
                fi
                build_only=$((build_only + 1))
                printf 'vectorize=%-4s %-12s BUILD-ONLY (this CPU raised #UD; vector=%s)\n' \
                    "$mode" "$level" "$want_target"
                ;;
            *)
                echo "the $mode build for $level did not agree with its own scalar reference: $out" >&2
                exit 1
                ;;
        esac
        [ "$code" = 132 ] || executed=$((executed + 1))
        [ "$code" = 132 ] || printf 'vectorize=%-4s %-12s PASS (%s lanes=%s)\n' \
            "$mode" "$level" "$want_target" "$want_lanes"
    done
done

echo "vector equivalence: all four rungs built; $executed builds ran and agreed with their scalar reference"
if [ "$build_only" -gt 0 ]; then
    echo "vector equivalence: $build_only build(s) verified by construction only (host lacks the ISA)"
fi
