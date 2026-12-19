#!/usr/bin/env bash
# hooks/run_optional_rattle.sh — Real Rattle & AnTT comparator build/registration hook.
#
# Solves Founder Directive #4: instead of passively skipping Rattle whenever
# RATTLE_BIN_DIR is unset, this hook orchestrates real source builds via
# ../build_rattle_from_source.sh (pinned to anthropics/rattle commit
# 3237c1496bb7566637d2bacf51c67d8c984d4e56 in an external work directory
# strictly outside zag-poc/).
#
# Controlled by RATTLE_BUILD_MODE (default: auto):
#   auto     : Reuse verified cached binaries in RATTLE_BIN_DIR / RATTLE_OUT_DIR
#              if present; otherwise build real AnTT (Tier 1) on 16 GiB runners
#              or full Rattle + verified zlib & ray_tracer (Tier 2) on >=32 GiB
#              RAM / >=100 GB disk AVX2 Linux hosts. Reports exact measured host
#              shortfalls without fabricating numbers or OOM-crashing.
#   antt     : Force Tier 1 real AnTT proof-checker build & proof-engine H2H
#              (fail-closed on preflight or build error).
#   full     : Force Tier 2 full Rattle bootstrap.sh + Bazel zlib & ray_tracer
#              build (fail-closed if host has <32 GiB RAM or <100 GB disk).
#   prebuilt : Register only user-supplied prebuilt binaries from RATTLE_BIN_DIR.
#   skip     : Skip Rattle/AnTT cleanly (records skipped_by_user).
#
# Usage:
#   run_optional_rattle.sh BIN_OUT_DIR COMPILE_CSV [PROOF_CSV] [RATTLE_META_ENV]
set -euo pipefail

if [ "$#" -lt 2 ] || [ "$#" -gt 4 ]; then
    echo "usage: $0 BIN_OUT_DIR COMPILE_CSV [PROOF_CSV] [RATTLE_META_ENV]" >&2
    exit 2
fi

BIN_OUT=$1
COMPILE_CSV=$2
PROOF_CSV=${3:-}
RATTLE_META_ENV=${4:-}

HOOK_DIR=$(cd "$(dirname "$0")" && pwd)
SUITE_DIR=$(cd "$HOOK_DIR/.." && pwd)
BUILDER="$SUITE_DIR/build_rattle_from_source.sh"

RATTLE_BUILD_MODE=${RATTLE_BUILD_MODE:-auto}
RATTLE_WORK_DIR=${RATTLE_WORK_DIR:-/tmp/zag_rattle_src}
RATTLE_OUT_DIR=${RATTLE_OUT_DIR:-/tmp/zag_rattle_out}
RATTLE_COMMIT=${RATTLE_COMMIT:-3237c1496bb7566637d2bacf51c67d8c984d4e56}
RATTLE_FORCE_REBUILD=${RATTLE_FORCE_REBUILD:-0}

case "$RATTLE_BUILD_MODE" in
    auto|antt|full|prebuilt|skip) ;;
    *)
        echo "hook[rattle]: error: invalid RATTLE_BUILD_MODE='$RATTLE_BUILD_MODE' (expected auto|antt|full|prebuilt|skip)" >&2
        exit 2
        ;;
esac

mkdir -p "$BIN_OUT"

WORKLOAD_BINS_FOUND=0
RATTLE_TIER_COMPLETED="none"
RATTLE_STATUS_NOTE=""
HOST_RAM_GIB="unknown"
HOST_DISK_GB="unknown"
TIER1_ELIGIBLE="0"
TIER1_SHORTFALL=""
TIER2_ELIGIBLE="0"
TIER2_SHORTFALL=""
ANTT_BIN=""
RATTLE_BIN=""
ZLIB_VARIANTS=""
RAY_TRACER_VARIANTS=""

write_meta() {
    [ -n "$RATTLE_META_ENV" ] || return 0
    {
        printf 'RATTLE_BUILD_MODE=%q\n' "$RATTLE_BUILD_MODE"
        printf 'RATTLE_COMMIT=%q\n' "$RATTLE_COMMIT"
        printf 'RATTLE_WORK_DIR=%q\n' "$RATTLE_WORK_DIR"
        printf 'RATTLE_OUT_DIR=%q\n' "$RATTLE_OUT_DIR"
        printf 'RATTLE_TIER_COMPLETED=%q\n' "$RATTLE_TIER_COMPLETED"
        printf 'RATTLE_STATUS_NOTE=%q\n' "$RATTLE_STATUS_NOTE"
        printf 'HOST_RAM_GIB=%q\n' "$HOST_RAM_GIB"
        printf 'HOST_DISK_GB=%q\n' "$HOST_DISK_GB"
        printf 'TIER1_ELIGIBLE=%q\n' "$TIER1_ELIGIBLE"
        printf 'TIER1_SHORTFALL=%q\n' "$TIER1_SHORTFALL"
        printf 'TIER2_ELIGIBLE=%q\n' "$TIER2_ELIGIBLE"
        printf 'TIER2_SHORTFALL=%q\n' "$TIER2_SHORTFALL"
        printf 'WORKLOAD_BINS_FOUND=%q\n' "$WORKLOAD_BINS_FOUND"
        printf 'ANTT_BIN=%q\n' "$ANTT_BIN"
        printf 'RATTLE_BIN=%q\n' "$RATTLE_BIN"
        printf 'ZLIB_VARIANTS=%q\n' "$ZLIB_VARIANTS"
        printf 'RAY_TRACER_VARIANTS=%q\n' "$RAY_TRACER_VARIANTS"
    } > "$RATTLE_META_ENV"
}

register_workload_bins_from_dir() {
    local src_dir=$1
    local origin_mode=${2:-prebuilt}
    [ -d "$src_dir" ] || return 0
    local wl cand bytes
    for wl in adler32_lz_bench ray_sphere_bench station_agg_bench stencil_2d_bench; do
        cand="$src_dir/$wl"
        if [ -x "$cand" ]; then
            cp -f "$cand" "$BIN_OUT/$wl"
            chmod +x "$BIN_OUT/$wl"
            bytes=$(stat -c%s "$BIN_OUT/$wl")
            printf 'compile,rattle,%s,%s,NA,NA,%s,%s\n' "$wl" "$origin_mode" "$bytes" "$origin_mode" >> "$COMPILE_CSV"
            WORKLOAD_BINS_FOUND=$((WORKLOAD_BINS_FOUND + 1))
            echo "hook[rattle]: registered ${origin_mode} workload binary $wl ($bytes bytes)" >&2
        fi
    done
}

ingest_builder_artifacts() {
    local out_dir=$1
    if [ -f "$out_dir/host_preflight.env" ]; then
        # shellcheck disable=SC1090
        source "$out_dir/host_preflight.env"
        HOST_RAM_GIB="${MEM_TOTAL_GIB:-$HOST_RAM_GIB}"
        HOST_DISK_GB="${DISK_FREE_GB:-$HOST_DISK_GB}"
    fi
    if [ -f "$out_dir/rattle_build_status.env" ]; then
        # shellcheck disable=SC1090
        source "$out_dir/rattle_build_status.env"
    fi

    # Register real build metrics into COMPILE_CSV so cold compile & peak RSS tables include AnTT/Rattle
    if [ -f "$out_dir/build_metrics.csv" ]; then
        awk -F, 'NR > 1 {
            tier=$1; comp=$2; variant=$3; wall=$5; rss=$6; bytes=$7; st=$8
            if (comp == "antt") {
                printf "compile,antt,antt_proof_checker,%s,%s,%s,%s,%s\n", variant, wall, rss, bytes, st
            } else if (comp == "rattle_compiler") {
                printf "compile,rattle,rattle_compiler,%s,%s,%s,%s,%s\n", variant, wall, rss, bytes, st
            } else if (comp == "zlib" || comp == "ray_tracer") {
                printf "compile,rattle,%s_%s,%s,%s,%s,%s,%s\n", comp, variant, tier, wall, rss, bytes, st
            }
        }' "$out_dir/build_metrics.csv" >> "$COMPILE_CSV"
    fi

    # Forward real AnTT vs. Zag proof-engine comparison rows
    if [ -n "$PROOF_CSV" ] && [ -f "$out_dir/proof_engine_results.csv" ]; then
        awk 'NR > 1 { print }' "$out_dir/proof_engine_results.csv" >> "$PROOF_CSV"
    fi

    # Stage upstream built native binaries under BIN_OUT/upstream/ for native upstream benchmark runs
    if [ -d "$out_dir/bin" ]; then
        mkdir -p "$BIN_OUT/upstream"
        cp -a "$out_dir/bin/." "$BIN_OUT/upstream/" 2>/dev/null || true
    fi

    # Also register any CLI-compatible workload binaries if present under out_dir/bin/workloads
    register_workload_bins_from_dir "$out_dir/bin/workloads" "built_from_source"
}

if [ "$RATTLE_BUILD_MODE" = "skip" ]; then
    RATTLE_TIER_COMPLETED="skipped"
    RATTLE_STATUS_NOTE="skipped_by_RATTLE_BUILD_MODE=skip"
    echo "hook[rattle]: RATTLE_BUILD_MODE=skip; skipping Rattle/AnTT build (will NOT fabricate numbers)." >&2
    write_meta
    exit 0
fi

if [ "$RATTLE_BUILD_MODE" = "prebuilt" ]; then
    if [ -z "${RATTLE_BIN_DIR:-}" ]; then
        echo "hook[rattle]: error: RATTLE_BUILD_MODE=prebuilt requires RATTLE_BIN_DIR to be set." >&2
        exit 1
    fi
    if [ ! -d "$RATTLE_BIN_DIR" ]; then
        echo "hook[rattle]: error: RATTLE_BIN_DIR does not exist: $RATTLE_BIN_DIR" >&2
        exit 1
    fi
    register_workload_bins_from_dir "$RATTLE_BIN_DIR" "prebuilt"
    if [ -f "$RATTLE_BIN_DIR/rattle_build_status.env" ]; then
        ingest_builder_artifacts "$RATTLE_BIN_DIR"
    fi
    RATTLE_TIER_COMPLETED="prebuilt"
    RATTLE_STATUS_NOTE="registered_${WORKLOAD_BINS_FOUND}_prebuilt_binaries_from_${RATTLE_BIN_DIR}"
    if [ "$WORKLOAD_BINS_FOUND" -eq 0 ]; then
        echo "hook[rattle]: warning: no executable workload binaries found in $RATTLE_BIN_DIR" >&2
    fi
    write_meta
    exit 0
fi

# Register any user-supplied prebuilt workload binaries alongside source builds
if [ -n "${RATTLE_BIN_DIR:-}" ] && [ -d "$RATTLE_BIN_DIR" ]; then
    register_workload_bins_from_dir "$RATTLE_BIN_DIR" "prebuilt"
fi

# Check whether verified cached artifacts already exist in RATTLE_OUT_DIR (auto mode)
CACHE_VALID=0
if [ "$RATTLE_BUILD_MODE" = "auto" ] && [ "$RATTLE_FORCE_REBUILD" -eq 0 ] && \
   [ -f "$RATTLE_OUT_DIR/manifest.sha256" ] && [ -s "$RATTLE_OUT_DIR/manifest.sha256" ] && \
   [ -f "$RATTLE_OUT_DIR/rattle_build_status.env" ] && [ -f "$RATTLE_OUT_DIR/proof_engine_results.csv" ]; then
    if (cd "$RATTLE_OUT_DIR" && sha256sum --check --status manifest.sha256); then
        CACHE_VALID=1
    fi
fi

if [ "$CACHE_VALID" -eq 1 ]; then
    echo "hook[rattle]: verified cached Rattle/AnTT build in $RATTLE_OUT_DIR (manifest.sha256 OK); reusing." >&2
    ingest_builder_artifacts "$RATTLE_OUT_DIR"
    write_meta
    exit 0
fi

# Invoke real source build automation
if [ ! -f "$BUILDER" ]; then
    echo "hook[rattle]: error: build_rattle_from_source.sh not found at $BUILDER" >&2
    exit 1
fi

BUILDER_ARGS=(--work-dir "$RATTLE_WORK_DIR" --out-dir "$RATTLE_OUT_DIR")
[ -n "${ZNC:-}" ] && BUILDER_ARGS+=(--znc "$ZNC")
[ -n "${PROOF_REPEATS:-}" ] && BUILDER_ARGS+=(--repeats "$PROOF_REPEATS")
[ "$RATTLE_FORCE_REBUILD" -eq 1 ] && BUILDER_ARGS+=(--force-rebuild)

case "$RATTLE_BUILD_MODE" in
    auto) BUILDER_ARGS+=(--auto) ;;
    antt) BUILDER_ARGS+=(--antt-only) ;;
    full) BUILDER_ARGS+=(--full) ;;
esac

echo "hook[rattle]: invoking real source builder (mode=${RATTLE_BUILD_MODE}, work=${RATTLE_WORK_DIR}, out=${RATTLE_OUT_DIR})..." >&2
rc=0
bash "$BUILDER" "${BUILDER_ARGS[@]}" >&2 || rc=$?

ingest_builder_artifacts "$RATTLE_OUT_DIR"

if [ "$rc" -ne 0 ]; then
    if [ "$RATTLE_BUILD_MODE" = "auto" ]; then
        echo "hook[rattle]: warning: auto source build could not complete on this host (rc=$rc); exact preflight/shortfall recorded (will NOT fabricate numbers)." >&2
        if [ "$RATTLE_TIER_COMPLETED" = "none" ] || [ -z "$RATTLE_TIER_COMPLETED" ]; then
            RATTLE_TIER_COMPLETED="unavailable"
        fi
        if [ -z "$RATTLE_STATUS_NOTE" ]; then
            RATTLE_STATUS_NOTE="auto_source_build_failed_rc_${rc}"
        fi
        write_meta
        exit 0
    else
        echo "hook[rattle]: FATAL: explicit RATTLE_BUILD_MODE=${RATTLE_BUILD_MODE} failed (rc=$rc)." >&2
        write_meta
        exit "$rc"
    fi
fi

write_meta
