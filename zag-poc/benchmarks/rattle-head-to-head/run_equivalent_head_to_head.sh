#!/usr/bin/env bash
# run_equivalent_head_to_head.sh — Wave 10C-v2 Equivalent-Workload Head-to-Head Benchmark Runner
#
# Compares Zag (--no-freedom vs. Freedom-ON), C++ (g++ -O0 vs. -O3), and real
# source-built Anthropic Rattle / AnTT binaries on 100% equivalent workloads:
#   1. adler32_roundtrip (RFC 1950 Adler-32 + RFC 1951 Stored-Block Round-Trip)
#   2. ray_tracer        (Bit-exact Q16.16 128x128 3D Ray-Sphere + AABB Scene Tracer)
#   3. equiv_verify      (6 Identical Algebraic / Bit-Vector / Bounds Proof Obligations)
#
# Live Auto-Build & Strict Anti-Inflation Rules (strictly enforced):
#   - When ZAG_AUTO_BUILD_RATTLE=1 (or --auto-build-rattle) and RATTLE_BIN_DIR is
#     not already supplied, checks whether git + cargo are installed on Linux x86_64
#     and GitHub is reachable (bounded `timeout 10 git ls-remote --heads`). If
#     reachable, invokes `build_rattle_from_source.sh` with a bounded timeout
#     (default 600s) caching into `${RATTLE_BUILD_CACHE:-/tmp/rattle-pinned-build}`
#     at pinned commit `3237c1496bb7566637d2bacf51c67d8c984d4e56`.
#   - Every executed implementation MUST match the exact golden stdout witness
#     and agree byte-for-byte with every other executed implementation. Any
#     checksum or digest mismatch aborts the run non-zero.
#   - Verification time, optimization overhead, compilation latency/RSS, and
#     executable runtime are measured and reported independently.
#   - BRUTAL HONESTY RULE: If ANY Rattle workload binary could not be built or
#     executed (offline sandbox, unsupported host arch, timeout, or missing
#     Tier-2 runtime binary/feature), records `rattle_status=UNMEASURED` with the
#     exact reason and explicitly prints:
#       COMPETITIVE_VERDICT=INCOMPLETE (actual equivalent Rattle execution required before declaring victory)
#     A head-to-head speedup verdict is emitted ONLY when BOTH Zag AND actual
#     Rattle executed the exact same equivalent workload and matched the exact
#     independent correctness checksum.

set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(cd "$SCRIPT_DIR/../.." && pwd)
WORKLOAD_ROOT="$SCRIPT_DIR/equivalent_workloads"

RATTLE_REPO_URL="${RATTLE_REPO_URL:-https://github.com/anthropics/rattle.git}"
RATTLE_PINNED_COMMIT="3237c1496bb7566637d2bacf51c67d8c984d4e56"

OUT_MD=""
OUT_TSV=""
OUT_DIR=""
REQUIRE_COMPARISON=0
ZNC_BIN="${ZNC:-}"
RATTLE_BIN_DIR="${RATTLE_BIN_DIR:-}"
RATTLE_SOURCE_DIR="${RATTLE_SOURCE_DIR:-}"
RATTLE_BIN_DIR_SUPPLIED=0
[ -n "$RATTLE_BIN_DIR" ] && RATTLE_BIN_DIR_SUPPLIED=1

ZAG_AUTO_BUILD_RATTLE="${ZAG_AUTO_BUILD_RATTLE:-0}"
RATTLE_BUILD_CACHE="${RATTLE_BUILD_CACHE:-/tmp/rattle-pinned-build}"
RATTLE_BUILD_TIMEOUT="${RATTLE_BUILD_TIMEOUT:-600}"

RUNS="${RUNS:-5}"
ADLER_ITERS="${ADLER_ITERS:-64}"
RAY_FRAMES="${RAY_FRAMES:-16}"
VERIFY_ITERS="${VERIFY_ITERS:-5}"

usage() {
    cat <<'EOF' >&2
Usage: run_equivalent_head_to_head.sh [options]
  --out <path>               Markdown report output path (default: /tmp/zag_equiv_h2h_report.md)
  --tsv <path>               TSV summary output path (default: <out without .md>.tsv)
  --out-dir <dir>            Output directory for report, TSV, and Rattle build/run logs
  --require-comparison       Exit nonzero unless all Zag and Rattle runtime rows are MEASURED
  --znc <path>               Path to Zag native compiler znc (auto-detected if omitted)
  --rattle-bin-dir <path>    Directory containing pre-built Rattle/AnTT binaries
  --rattle-source-dir <path> Path to checked-out anthropics/rattle source tree (for antt/lib)
  --auto-build-rattle        Auto-build pinned anthropics/rattle if online + cargo/git present
                             (equivalent to ZAG_AUTO_BUILD_RATTLE=1)
  --no-auto-build-rattle     Disable Rattle auto-build (equivalent to ZAG_AUTO_BUILD_RATTLE=0)
  --rattle-cache <dir>       Cache dir for auto-built Rattle (default: /tmp/rattle-pinned-build)
  --rattle-timeout <sec>     Timeout in seconds for Rattle source build (default: 600)
  --runs <N>                 Measured repetitions per phase (default: 5)
  --adler-iters <N>          Iterations for adler32_roundtrip (default: 64)
  --ray-frames <N>           Frames for ray_tracer (default: 16)
  --verify-iters <N>         Iterations for equiv_verify --bench (default: 5)
  -h, --help                 Show this help
EOF
    exit 2
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --out) [ "$#" -ge 2 ] || usage; OUT_MD="$2"; shift 2 ;;
        --tsv) [ "$#" -ge 2 ] || usage; OUT_TSV="$2"; shift 2 ;;
        --out-dir) [ "$#" -ge 2 ] || usage; OUT_DIR="$2"; shift 2 ;;
        --require-comparison) REQUIRE_COMPARISON=1; shift ;;
        --znc) [ "$#" -ge 2 ] || usage; ZNC_BIN="$2"; shift 2 ;;
        --rattle-bin-dir) [ "$#" -ge 2 ] || usage; RATTLE_BIN_DIR="$2"; RATTLE_BIN_DIR_SUPPLIED=1; shift 2 ;;
        --rattle-source-dir) [ "$#" -ge 2 ] || usage; RATTLE_SOURCE_DIR="$2"; shift 2 ;;
        --auto-build-rattle) ZAG_AUTO_BUILD_RATTLE=1; shift ;;
        --no-auto-build-rattle) ZAG_AUTO_BUILD_RATTLE=0; shift ;;
        --rattle-cache) [ "$#" -ge 2 ] || usage; RATTLE_BUILD_CACHE="$2"; shift 2 ;;
        --rattle-timeout) [ "$#" -ge 2 ] || usage; RATTLE_BUILD_TIMEOUT="$2"; shift 2 ;;
        --runs) [ "$#" -ge 2 ] || usage; RUNS="$2"; shift 2 ;;
        --adler-iters) [ "$#" -ge 2 ] || usage; ADLER_ITERS="$2"; shift 2 ;;
        --ray-frames) [ "$#" -ge 2 ] || usage; RAY_FRAMES="$2"; shift 2 ;;
        --verify-iters) [ "$#" -ge 2 ] || usage; VERIFY_ITERS="$2"; shift 2 ;;
        -h|--help) usage ;;
        *) echo "error: unknown option: $1" >&2; usage ;;
    esac
done

for num_var in RUNS ADLER_ITERS RAY_FRAMES VERIFY_ITERS RATTLE_BUILD_TIMEOUT; do
    val="${!num_var}"
    case "$val" in
        ''|*[!0-9]*) echo "error: $num_var must be a positive integer (got '$val')" >&2; exit 2 ;;
    esac
    if [ "$val" -lt 1 ]; then
        echo "error: $num_var must be >= 1" >&2
        exit 2
    fi
done

if [ -n "$OUT_DIR" ]; then
    mkdir -p "$OUT_DIR"
    [ -n "$OUT_MD" ] || OUT_MD="$OUT_DIR/zag_equiv_h2h_report.md"
    [ -n "$OUT_TSV" ] || OUT_TSV="$OUT_DIR/zag_equiv_h2h_report.tsv"
else
    [ -n "$OUT_MD" ] || OUT_MD="/tmp/zag_equiv_h2h_report.md"
    if [ -z "$OUT_TSV" ]; then
        case "$OUT_MD" in
            *.md) OUT_TSV="${OUT_MD%.md}.tsv" ;;
            *)    OUT_TSV="${OUT_MD}.tsv" ;;
        esac
    fi
fi

mkdir -p "$(dirname "$OUT_MD")" "$(dirname "$OUT_TSV")"

TMPDIR_WORK=$(mktemp -d "${TMPDIR:-/tmp}/zag_equiv_h2h.XXXXXX")
trap 'rm -rf "$TMPDIR_WORK"' EXIT HUP INT TERM

LOG_DIR="${OUT_DIR:-$TMPDIR_WORK}"
mkdir -p "$LOG_DIR"

# ── Timing & Measurement Helpers ──────────────────────────────────────────────
now_ns() {
    local ts
    ts=$(date +%s%N 2>/dev/null || true)
    case "$ts" in
        ''|*[!0-9]*) printf '%s000000000\n' "$(date +%s)" ;;
        *) printf '%s\n' "$ts" ;;
    esac
}

file_size_bytes() {
    if stat -c%s "$1" >/dev/null 2>&1; then
        stat -c%s "$1"
    else
        stat -f%z "$1"
    fi
}

file_sha256() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | awk '{print $1}'
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$1" | awk '{print $1}'
    else
        echo "unavailable"
    fi
}

resolve_path() {
    if command -v realpath >/dev/null 2>&1; then
        realpath -m "$1" 2>/dev/null || echo "$1"
    else
        echo "$1"
    fi
}

HAS_GNU_TIME=0
if [ -x /usr/bin/time ]; then
    if /usr/bin/time -v true >/dev/null 2>&1; then
        HAS_GNU_TIME=1
    fi
fi

# measure_cmd <out_file> <err_file> <cmd...>
# Sets globals: LAST_MS, LAST_RSS_KB, LAST_RC
LAST_MS="0.000"
LAST_RSS_KB="N/A"
LAST_RC=0

measure_cmd() {
    local out_f="$1"
    local err_f="$2"
    shift 2
    local t0 t1 rss_file
    rss_file="$TMPDIR_WORK/time_v.txt"
    rm -f "$rss_file"
    t0=$(now_ns)
    if [ "$HAS_GNU_TIME" -eq 1 ]; then
        if /usr/bin/time -v -o "$rss_file" "$@" >"$out_f" 2>"$err_f"; then
            LAST_RC=0
        else
            LAST_RC=$?
        fi
        LAST_RSS_KB=$(awk -F: '/Maximum resident set size/ {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2; exit}' "$rss_file" 2>/dev/null || true)
        [ -n "$LAST_RSS_KB" ] || LAST_RSS_KB="N/A"
    else
        if "$@" >"$out_f" 2>"$err_f"; then
            LAST_RC=0
        else
            LAST_RC=$?
        fi
        LAST_RSS_KB="N/A"
    fi
    t1=$(now_ns)
    LAST_MS=$(awk -v s="$t0" -v e="$t1" 'BEGIN { printf "%.3f", (e - s) / 1000000.0 }')
}

median_from_file() {
    awk '
        { n++; a[n] = $1 + 0 }
        END {
            if (n == 0) { print "N/A"; exit }
            for (i = 1; i <= n; i++)
                for (j = i + 1; j <= n; j++)
                    if (a[j] < a[i]) { t = a[i]; a[i] = a[j]; a[j] = t }
            if (n % 2 == 1) printf "%.3f", a[(n + 1) / 2]
            else printf "%.3f", (a[n / 2] + a[n / 2 + 1]) / 2.0
        }
    ' "$1"
}

max_int_from_file() {
    awk '
        /^[0-9]+$/ { if (!seen || $1 + 0 > m) { m = $1 + 0; seen = 1 } }
        END { if (seen) print m; else print "N/A" }
    ' "$1"
}

# ── Tool Discovery ────────────────────────────────────────────────────────────
if [ -z "$ZNC_BIN" ]; then
    for cand in "$REPO_ROOT/znc" "$REPO_ROOT/build/znc" "$(command -v znc 2>/dev/null || true)"; do
        if [ -n "$cand" ] && [ -x "$cand" ]; then
            ZNC_BIN="$cand"
            break
        fi
    done
fi
HAS_ZNC=0
if [ -n "$ZNC_BIN" ] && [ -x "$ZNC_BIN" ]; then
    HAS_ZNC=1
fi

HAS_GPP=0
GPP_BIN=""
if command -v g++ >/dev/null 2>&1; then
    GPP_BIN=$(command -v g++)
    HAS_GPP=1
fi

HOST_OS=$(uname -s)
HOST_ARCH=$(uname -m)

# ── Live Rattle Source Auto-Build (Bounded, Cached, Fail-Closed) ──────────────
RATTLE_BUILD_STATE="not_attempted"
RATTLE_BUILD_REASON="rattle_binary_not_built"
RATTLE_BUILD_WALL_MS="N/A"
RATTLE_BUILD_RSS_KB="N/A"
RATTLE_TIER2_SKIP_REASON=""

auto_build_rattle_if_enabled() {
    if [ "$RATTLE_BIN_DIR_SUPPLIED" -eq 1 ]; then
        RATTLE_BUILD_STATE="prebuilt_bin_dir"
        RATTLE_BUILD_REASON="using_supplied_RATTLE_BIN_DIR=${RATTLE_BIN_DIR}"
        return 0
    fi

    if [ "$ZAG_AUTO_BUILD_RATTLE" != "1" ]; then
        RATTLE_BUILD_STATE="skipped_disabled"
        RATTLE_BUILD_REASON="auto_build_disabled (set ZAG_AUTO_BUILD_RATTLE=1 or pass --auto-build-rattle / --rattle-bin-dir)"
        return 0
    fi

    # Pure-Zag tree hygiene: never allow RATTLE_BUILD_CACHE inside zag-poc/.
    local repo_real cache_real
    repo_real=$(resolve_path "$REPO_ROOT")
    cache_real=$(resolve_path "$RATTLE_BUILD_CACHE")
    case "$cache_real" in
        "$repo_real"|"$repo_real"/*)
            RATTLE_BUILD_STATE="skipped_unsafe_cache_path"
            RATTLE_BUILD_REASON="RATTLE_BUILD_CACHE ($cache_real) must be outside zag-poc/ ($repo_real)"
            return 0
            ;;
    esac

    local cache_src="$RATTLE_BUILD_CACHE/src"
    local cache_out="$RATTLE_BUILD_CACHE/out"
    local builder_sh="$SCRIPT_DIR/build_rattle_from_source.sh"

    # Reuse warm cache if exact pinned commit and AnTT binary are already present.
    if [ -x "$cache_out/bin/antt" ] && [ -d "$cache_src/antt/lib" ] && [ -d "$cache_src/.git" ]; then
        local cached_head=""
        cached_head=$(git -C "$cache_src" rev-parse HEAD 2>/dev/null || true)
        if [ "$cached_head" = "$RATTLE_PINNED_COMMIT" ]; then
            RATTLE_BIN_DIR="$cache_out/bin"
            RATTLE_SOURCE_DIR="$cache_src"
            if [ -x "$cache_out/bin/rattle" ] || [ -x "$cache_out/bin/rattlec" ]; then
                RATTLE_BUILD_STATE="cached_tier2_full"
                RATTLE_BUILD_REASON="reused_cached_tier2_rattle_at_${RATTLE_PINNED_COMMIT:0:12}"
            else
                RATTLE_BUILD_STATE="cached_tier1_antt"
                RATTLE_BUILD_REASON="reused_cached_tier1_antt_at_${RATTLE_PINNED_COMMIT:0:12}; tier2_rattle_runtime_not_built"
            fi
            return 0
        fi
    fi

    # 1. Host OS/Arch check
    if [ "$HOST_OS" != "Linux" ] || [ "$HOST_ARCH" != "x86_64" ]; then
        RATTLE_BUILD_STATE="skipped_unsupported_arch"
        RATTLE_BUILD_REASON="unsupported_host_arch_${HOST_OS}_${HOST_ARCH} (anthropics/rattle requires Linux x86_64)"
        return 0
    fi

    # 2. Required toolchain check (cargo + git)
    local has_cargo=0 has_git=0
    command -v cargo >/dev/null 2>&1 && has_cargo=1
    command -v git   >/dev/null 2>&1 && has_git=1
    if [ "$has_cargo" -ne 1 ] || [ "$has_git" -ne 1 ]; then
        RATTLE_BUILD_STATE="skipped_missing_tools"
        RATTLE_BUILD_REASON="missing_toolchain (cargo=${has_cargo}, git=${has_git})"
        return 0
    fi

    # 3. Builder script check
    if [ ! -f "$builder_sh" ]; then
        RATTLE_BUILD_STATE="skipped_missing_script"
        RATTLE_BUILD_REASON="missing_builder_script ($builder_sh)"
        return 0
    fi

    # 4. Fast non-hanging GitHub reachability probe
    local probe_rc=0
    if command -v timeout >/dev/null 2>&1; then
        GIT_TERMINAL_PROMPT=0 timeout 10 git ls-remote --heads "$RATTLE_REPO_URL" >/dev/null 2>&1 || probe_rc=$?
    else
        GIT_TERMINAL_PROMPT=0 git -c http.lowSpeedLimit=1000 -c http.lowSpeedTime=10 ls-remote --heads "$RATTLE_REPO_URL" >/dev/null 2>&1 || probe_rc=$?
    fi
    if [ "$probe_rc" -ne 0 ]; then
        RATTLE_BUILD_STATE="skipped_offline"
        RATTLE_BUILD_REASON="github_unreachable_or_offline_sandbox (git ls-remote exited ${probe_rc})"
        return 0
    fi

    # 5. Live bounded build of anthropics/rattle @ pinned commit
    mkdir -p "$cache_src" "$cache_out"
    local build_out="$LOG_DIR/rattle_source_build.out.log"
    local build_err="$LOG_DIR/rattle_source_build.err.log"

    # Use low-memory link automatically on <24 GiB runners (e.g. 16 GiB GitHub Actions)
    # so Tier-1 AnTT builds fast inside the bounded timeout without fat-LTO OOM.
    local low_mem_link="${ANTT_LOW_MEM_LINK:-}"
    if [ -z "$low_mem_link" ] && [ -r /proc/meminfo ]; then
        local mem_kib
        mem_kib=$(awk '/^MemTotal:/ { print $2; exit }' /proc/meminfo 2>/dev/null || echo 0)
        if [ "${mem_kib:-0}" -lt 25165824 ]; then
            low_mem_link=1
        else
            low_mem_link=0
        fi
    fi
    low_mem_link="${low_mem_link:-0}"

    local build_cmd=(
        env
        "RATTLE_REPO_URL=$RATTLE_REPO_URL"
        "RATTLE_COMMIT=$RATTLE_PINNED_COMMIT"
        "ANTT_LOW_MEM_LINK=$low_mem_link"
        "GIT_TERMINAL_PROMPT=0"
    )
    if command -v timeout >/dev/null 2>&1; then
        build_cmd+=(timeout "$RATTLE_BUILD_TIMEOUT")
    fi
    build_cmd+=(
        bash "$builder_sh"
        --auto
        --no-proof-bench
        --work-dir "$cache_src"
        --out-dir "$cache_out"
    )
    if [ "$HAS_ZNC" -eq 1 ]; then
        build_cmd+=(--znc "$ZNC_BIN")
    fi

    echo "[rattle-auto-build] GitHub reachable + cargo/git present; building anthropics/rattle@${RATTLE_PINNED_COMMIT:0:12} into $RATTLE_BUILD_CACHE (timeout=${RATTLE_BUILD_TIMEOUT}s, low_mem_link=${low_mem_link})..."
    measure_cmd "$build_out" "$build_err" "${build_cmd[@]}"
    RATTLE_BUILD_WALL_MS="$LAST_MS"
    RATTLE_BUILD_RSS_KB="$LAST_RSS_KB"

    # Extract Tier-2 shortfall note from build status env if written
    if [ -f "$cache_out/rattle_build_status.env" ]; then
        RATTLE_TIER2_SKIP_REASON=$(awk -F= '/^TIER2_SHORTFALL=/ { sub(/^TIER2_SHORTFALL=/, ""); gsub(/^'\''|'\''$/, ""); print; exit }' "$cache_out/rattle_build_status.env" 2>/dev/null || true)
    fi

    if [ -d "$cache_out/bin" ]; then
        RATTLE_BIN_DIR="$cache_out/bin"
    fi
    if [ -d "$cache_src/antt" ]; then
        RATTLE_SOURCE_DIR="$cache_src"
    fi

    if [ "$LAST_RC" -eq 0 ]; then
        if [ -x "$cache_out/bin/rattle" ] || [ -x "$cache_out/bin/rattlec" ]; then
            RATTLE_BUILD_STATE="built_tier2_full"
            RATTLE_BUILD_REASON="built_tier1_antt_and_tier2_rattle_in_${RATTLE_BUILD_WALL_MS}ms"
        elif [ -x "$cache_out/bin/antt" ]; then
            RATTLE_BUILD_STATE="built_tier1_antt"
            RATTLE_BUILD_REASON="built_tier1_antt_in_${RATTLE_BUILD_WALL_MS}ms; tier2_rattle_runtime_not_built (${RATTLE_TIER2_SKIP_REASON:-host_below_tier2_32GiB_100GB_or_bazel_missing})"
        else
            RATTLE_BUILD_STATE="failed_build_no_binary"
            RATTLE_BUILD_REASON="build_rattle_from_source_exited_0_but_no_binary_produced"
        fi
    elif [ "$LAST_RC" -eq 124 ]; then
        if [ -x "$cache_out/bin/antt" ]; then
            RATTLE_BUILD_STATE="partial_timeout_tier1_antt_only"
            RATTLE_BUILD_REASON="rattle_build_timed_out_after_${RATTLE_BUILD_TIMEOUT}s_during_tier2 (tier1_antt_built)"
        else
            RATTLE_BUILD_STATE="failed_timeout"
            RATTLE_BUILD_REASON="rattle_source_build_timed_out_after_${RATTLE_BUILD_TIMEOUT}s"
        fi
    else
        if [ -x "$cache_out/bin/antt" ]; then
            RATTLE_BUILD_STATE="partial_failure_tier1_antt_only"
            RATTLE_BUILD_REASON="build_rattle_from_source_exited_${LAST_RC} (tier1_antt_built; tier2_failed)"
        else
            RATTLE_BUILD_STATE="failed_build"
            RATTLE_BUILD_REASON="build_rattle_from_source_exited_${LAST_RC} (see $build_out / $build_err)"
        fi
    fi
}

auto_build_rattle_if_enabled

# Discover Rattle/AnTT binaries only if actually built from source.
if [ -z "$RATTLE_SOURCE_DIR" ]; then
    for cand in "$RATTLE_BUILD_CACHE/src" "$SCRIPT_DIR/rattle-src" "$REPO_ROOT/.rattle-src" "/tmp/rattle-src" "/tmp/zag_rattle_src"; do
        if [ -d "$cand/antt" ]; then
            RATTLE_SOURCE_DIR="$cand"
            break
        fi
    done
fi

ANTT_BIN=""
RATTLE_BIN=""
for d in "$RATTLE_BIN_DIR" \
         "$RATTLE_BUILD_CACHE/out/bin" \
         "${RATTLE_SOURCE_DIR:+$RATTLE_SOURCE_DIR/antt/target/release}" \
         "${RATTLE_SOURCE_DIR:+$RATTLE_SOURCE_DIR/rattle/build}"; do
    if [ -n "$d" ] && [ -d "$d" ]; then
        if [ -z "$ANTT_BIN" ] && [ -x "$d/antt" ]; then
            ANTT_BIN="$d/antt"
        fi
        if [ -z "$RATTLE_BIN" ] && [ -x "$d/rattle" ]; then
            RATTLE_BIN="$d/rattle"
        elif [ -z "$RATTLE_BIN" ] && [ -x "$d/rattlec" ]; then
            RATTLE_BIN="$d/rattlec"
        fi
    fi
done

# ── Golden Witness Registry ───────────────────────────────────────────────────
declare -A GOLDEN_VERIFY_LINE
declare -A GOLDEN_BENCH_LINE

GOLDEN_VERIFY_LINE[adler32_roundtrip]="WORKLOAD=adler32_roundtrip MODE=verify OBLIGATIONS=4/4 VERIFIED=1"
GOLDEN_VERIFY_LINE[ray_tracer]="WORKLOAD=ray_tracer MODE=verify OBLIGATIONS=4/4 VERIFIED=1"
GOLDEN_VERIFY_LINE[equiv_verify]="WORKLOAD=equiv_verify OBLIGATIONS=6/6 VERIFIED=1 DIGEST=31920043327567"

if [ "$ADLER_ITERS" -eq 1 ]; then
    GOLDEN_BENCH_LINE[adler32_roundtrip]="WORKLOAD=adler32_roundtrip CHECKSUM=2040763344 BYTES=65536 VERIFIED=1"
elif [ "$ADLER_ITERS" -eq 8 ]; then
    GOLDEN_BENCH_LINE[adler32_roundtrip]="WORKLOAD=adler32_roundtrip CHECKSUM=1710966212 BYTES=524288 VERIFIED=1"
elif [ "$ADLER_ITERS" -eq 16 ]; then
    GOLDEN_BENCH_LINE[adler32_roundtrip]="WORKLOAD=adler32_roundtrip CHECKSUM=1136594567 BYTES=1048576 VERIFIED=1"
elif [ "$ADLER_ITERS" -eq 64 ]; then
    GOLDEN_BENCH_LINE[adler32_roundtrip]="WORKLOAD=adler32_roundtrip CHECKSUM=4167149232 BYTES=4194304 VERIFIED=1"
elif [ "$ADLER_ITERS" -eq 128 ]; then
    GOLDEN_BENCH_LINE[adler32_roundtrip]="WORKLOAD=adler32_roundtrip CHECKSUM=50600257 BYTES=8388608 VERIFIED=1"
elif [ "$ADLER_ITERS" -eq 256 ]; then
    GOLDEN_BENCH_LINE[adler32_roundtrip]="WORKLOAD=adler32_roundtrip CHECKSUM=1962244330 BYTES=16777216 VERIFIED=1"
else
    GOLDEN_BENCH_LINE[adler32_roundtrip]=""
fi

if [ "$RAY_FRAMES" -eq 1 ]; then
    GOLDEN_BENCH_LINE[ray_tracer]="WORKLOAD=ray_tracer HITS=3395 CHECKSUM=150732844647733 RAYS=16384 VERIFIED=1"
elif [ "$RAY_FRAMES" -eq 4 ]; then
    GOLDEN_BENCH_LINE[ray_tracer]="WORKLOAD=ray_tracer HITS=13614 CHECKSUM=257870711793146 RAYS=65536 VERIFIED=1"
elif [ "$RAY_FRAMES" -eq 16 ]; then
    GOLDEN_BENCH_LINE[ray_tracer]="WORKLOAD=ray_tracer HITS=54989 CHECKSUM=269135627447925 RAYS=262144 VERIFIED=1"
elif [ "$RAY_FRAMES" -eq 32 ]; then
    GOLDEN_BENCH_LINE[ray_tracer]="WORKLOAD=ray_tracer HITS=109993 CHECKSUM=44920340713474 RAYS=524288 VERIFIED=1"
else
    GOLDEN_BENCH_LINE[ray_tracer]=""
fi

GOLDEN_BENCH_LINE[equiv_verify]="WORKLOAD=equiv_verify OBLIGATIONS=6/6 VERIFIED=1 DIGEST=31920043327567"

assert_witness() {
    local workload="$1"
    local phase="$2"
    local impl="$3"
    local actual="$4"

    if [ -z "$actual" ]; then
        echo "FATAL: empty stdout for $workload ($impl, $phase)" >&2
        exit 1
    fi
    case "$actual" in
        *"VERIFIED=1"*) ;;
        *)
            echo "FATAL: VERIFIED=1 missing for $workload ($impl, $phase): $actual" >&2
            exit 1
            ;;
    esac

    if [ "$phase" = "verify" ]; then
        local expected="${GOLDEN_VERIFY_LINE[$workload]}"
        if [ -n "$expected" ] && [ "$actual" != "$expected" ]; then
            echo "FATAL: verify witness mismatch for $workload ($impl)" >&2
            echo "  expected: $expected" >&2
            echo "  actual:   $actual" >&2
            exit 1
        fi
    else
        local expected="${GOLDEN_BENCH_LINE[$workload]}"
        if [ -z "$expected" ]; then
            GOLDEN_BENCH_LINE[$workload]="$actual"
        elif [ "$actual" != "$expected" ]; then
            echo "FATAL: GOLDEN CHECKSUM MISMATCH for $workload ($impl)" >&2
            echo "  expected: $expected" >&2
            echo "  actual:   $actual" >&2
            exit 1
        fi
    fi
}

# ── Per-Workload Head-to-Head State Tracking ──────────────────────────────────
declare -A ZAG_FREE_MEASURED
declare -A ZAG_FREE_BENCH_MS
declare -A ZAG_FREE_VERIFY_MS
declare -A ZAG_FREE_WITNESS

declare -A CPP_O3_MEASURED
declare -A CPP_O3_BENCH_MS
declare -A CPP_O3_WITNESS

declare -A RATTLE_VERIFY_MEASURED
declare -A RATTLE_VERIFY_MS
declare -A RATTLE_VERIFY_RSS

declare -A RATTLE_BENCH_MEASURED
declare -A RATTLE_BENCH_MS
declare -A RATTLE_BENCH_RSS
declare -A RATTLE_BENCH_WITNESS

declare -A RATTLE_STATUS
declare -A RATTLE_REASON
declare -A WORKLOAD_VERDICT

TSV_TMP="$TMPDIR_WORK/results.tsv"
printf "workload\timpl\tstatus\tcompile_cold_ms\tcompile_warm_ms\tcompile_rss_kb\tbin_bytes\tverify_ms\tverify_rss_kb\tbench_ms\tbench_rss_kb\tthroughput\twitness\n" > "$TSV_TMP"

record_row() {
    printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n" \
        "$1" "$2" "$3" "$4" "$5" "$6" "$7" "$8" "$9" "${10}" "${11}" "${12}" "${13}" >> "$TSV_TMP"
}

compute_throughput() {
    local workload="$1"
    local ms="$2"
    if [ "$ms" = "N/A" ] || awk -v m="$ms" 'BEGIN { exit !(m <= 0) }'; then
        echo "N/A"
        return
    fi
    case "$workload" in
        adler32_roundtrip)
            awk -v it="$ADLER_ITERS" -v m="$ms" 'BEGIN { printf "%.2f MiB/s", (it * 65536.0 / 1048576.0) / (m / 1000.0) }'
            ;;
        ray_tracer)
            awk -v fr="$RAY_FRAMES" -v m="$ms" 'BEGIN { printf "%.3f Mrays/s", (fr * 16384.0 / 1000000.0) / (m / 1000.0) }'
            ;;
        equiv_verify)
            awk -v it="$VERIFY_ITERS" -v m="$ms" 'BEGIN { printf "%.2f suites/s", it / (m / 1000.0) }'
            ;;
        *)
            echo "N/A"
            ;;
    esac
}

# run_binary_measurements <workload> <impl> <bin_path> <compile_cold_ms> <compile_warm_ms> <compile_rss_kb>
# Populates LAST_RUN_VERIFY_MS, LAST_RUN_VERIFY_RSS, LAST_RUN_BENCH_MS, LAST_RUN_BENCH_RSS, LAST_RUN_WITNESS
LAST_RUN_VERIFY_MS="N/A"
LAST_RUN_VERIFY_RSS="N/A"
LAST_RUN_BENCH_MS="N/A"
LAST_RUN_BENCH_RSS="N/A"
LAST_RUN_WITNESS=""

run_binary_measurements() {
    local workload="$1"
    local impl="$2"
    local bin_path="$3"
    local c_cold="$4"
    local c_warm="$5"
    local c_rss="$6"

    local bin_bytes
    bin_bytes=$(file_size_bytes "$bin_path")

    local bench_arg
    case "$workload" in
        adler32_roundtrip) bench_arg="$ADLER_ITERS" ;;
        ray_tracer)        bench_arg="$RAY_FRAMES" ;;
        equiv_verify)      bench_arg="$VERIFY_ITERS" ;;
    esac

    # 1. Isolated verification timing (--verify)
    local v_times="$TMPDIR_WORK/${workload}_${impl}_v.times"
    local v_rss="$TMPDIR_WORK/${workload}_${impl}_v.rss"
    : > "$v_times"
    : > "$v_rss"
    local v_out="$TMPDIR_WORK/${workload}_${impl}_v.out"
    local v_err="$TMPDIR_WORK/${workload}_${impl}_v.err"
    local r=1
    local v_witness=""
    while [ "$r" -le "$RUNS" ]; do
        measure_cmd "$v_out" "$v_err" "$bin_path" --verify
        if [ "$LAST_RC" -ne 0 ]; then
            echo "FATAL: $workload ($impl) --verify exited $LAST_RC" >&2
            cat "$v_err" >&2 || true
            exit 1
        fi
        v_witness=$(tr -d '\r' < "$v_out" | tail -n 1)
        assert_witness "$workload" "verify" "$impl" "$v_witness"
        echo "$LAST_MS" >> "$v_times"
        echo "$LAST_RSS_KB" >> "$v_rss"
        r=$((r + 1))
    done
    local med_v_ms max_v_rss
    med_v_ms=$(median_from_file "$v_times")
    max_v_rss=$(max_int_from_file "$v_rss")

    # 2. Native execution timing (--bench <N>) with 1 untimed warmup
    local b_out="$TMPDIR_WORK/${workload}_${impl}_b.out"
    local b_err="$TMPDIR_WORK/${workload}_${impl}_b.err"
    measure_cmd "$b_out" "$b_err" "$bin_path" --bench "$bench_arg"
    if [ "$LAST_RC" -ne 0 ]; then
        echo "FATAL: $workload ($impl) --bench warmup exited $LAST_RC" >&2
        cat "$b_err" >&2 || true
        exit 1
    fi
    local b_witness
    b_witness=$(tr -d '\r' < "$b_out" | tail -n 1)
    assert_witness "$workload" "bench" "$impl" "$b_witness"

    local b_times="$TMPDIR_WORK/${workload}_${impl}_b.times"
    local b_rss="$TMPDIR_WORK/${workload}_${impl}_b.rss"
    : > "$b_times"
    : > "$b_rss"
    r=1
    while [ "$r" -le "$RUNS" ]; do
        measure_cmd "$b_out" "$b_err" "$bin_path" --bench "$bench_arg"
        if [ "$LAST_RC" -ne 0 ]; then
            echo "FATAL: $workload ($impl) --bench run $r exited $LAST_RC" >&2
            exit 1
        fi
        b_witness=$(tr -d '\r' < "$b_out" | tail -n 1)
        assert_witness "$workload" "bench" "$impl" "$b_witness"
        echo "$LAST_MS" >> "$b_times"
        echo "$LAST_RSS_KB" >> "$b_rss"
        r=$((r + 1))
    done
    local med_b_ms max_b_rss tput
    med_b_ms=$(median_from_file "$b_times")
    max_b_rss=$(max_int_from_file "$b_rss")
    tput=$(compute_throughput "$workload" "$med_b_ms")

    LAST_RUN_VERIFY_MS="$med_v_ms"
    LAST_RUN_VERIFY_RSS="$max_v_rss"
    LAST_RUN_BENCH_MS="$med_b_ms"
    LAST_RUN_BENCH_RSS="$max_b_rss"
    LAST_RUN_WITNESS="$b_witness"

    record_row "$workload" "$impl" "MEASURED" "$c_cold" "$c_warm" "$c_rss" "$bin_bytes" \
               "$med_v_ms" "$max_v_rss" "$med_b_ms" "$max_b_rss" "$tput" "$b_witness"
}

# Run real Tier 1 AnTT proof checker across $RUNS fresh-cache repetitions on a .antt file.
run_antt_verification() {
    local workload="$1"
    local antt_src="$2"
    local antt_proj="$TMPDIR_WORK/antt_${workload}"
    rm -rf "$antt_proj"
    mkdir -p "$antt_proj/src"
    cp "$antt_src" "$antt_proj/src/Lib.antt"
    cat > "$antt_proj/antt-project.json" <<JSONEOF
{
  "name": "zag_equiv_${workload}",
  "edition": "1",
  "src": "src",
  "native-extensions": ["nat"],
  "mounts": {
    "std": "$RATTLE_SOURCE_DIR/antt/lib",
    "native": "$RATTLE_SOURCE_DIR/antt/lib/native"
  }
}
JSONEOF

    local a_times="$TMPDIR_WORK/antt_${workload}.times"
    local a_rss="$TMPDIR_WORK/antt_${workload}.rss"
    local a_out="$LOG_DIR/antt_${workload}.out.log"
    local a_err="$LOG_DIR/antt_${workload}.err.log"
    : > "$a_times"
    : > "$a_rss"

    local r=1
    local antt_rc=0
    while [ "$r" -le "$RUNS" ]; do
        local fresh_cache
        fresh_cache=$(mktemp -d "${TMPDIR:-/tmp}/zag_antt_cache.XXXXXX")
        measure_cmd "$a_out" "$a_err" env "ANTT_CACHE_DIR=$fresh_cache" "$ANTT_BIN" check "$antt_proj/src"
        rm -rf "$fresh_cache"
        if [ "$LAST_RC" -ne 0 ]; then
            antt_rc="$LAST_RC"
            break
        fi
        echo "$LAST_MS" >> "$a_times"
        echo "$LAST_RSS_KB" >> "$a_rss"
        r=$((r + 1))
    done

    local antt_bin_bytes="N/A"
    [ -f "$ANTT_BIN" ] && antt_bin_bytes=$(file_size_bytes "$ANTT_BIN")

    if [ "$antt_rc" -eq 0 ]; then
        local med_ms max_rss
        med_ms=$(median_from_file "$a_times")
        max_rss=$(max_int_from_file "$a_rss")
        RATTLE_VERIFY_MEASURED[$workload]=1
        RATTLE_VERIFY_MS[$workload]="$med_ms"
        RATTLE_VERIFY_RSS[$workload]="$max_rss"
        record_row "$workload" "rattle_antt_verify" \
                   "MEASURED_VERIFY_ONLY (real Tier-1 antt check on ${workload}.antt)" \
                   "$RATTLE_BUILD_WALL_MS" "N/A" "$RATTLE_BUILD_RSS_KB" "$antt_bin_bytes" \
                   "$med_ms" "$max_rss" "N/A" "N/A" "N/A" "antt_check=accepted"
        return 0
    else
        RATTLE_VERIFY_MEASURED[$workload]=0
        record_row "$workload" "rattle_antt_verify" \
                   "UNMEASURED (antt check exited ${antt_rc} on ${workload}.antt; see ${a_err})" \
                   "$RATTLE_BUILD_WALL_MS" "N/A" "$RATTLE_BUILD_RSS_KB" "$antt_bin_bytes" \
                   "$LAST_MS" "$LAST_RSS_KB" "N/A" "N/A" "N/A" "antt_rc=${antt_rc}"
        return 1
    fi
}

DIFF_SUMMARY="$TMPDIR_WORK/freedom_diff.txt"
: > "$DIFF_SUMMARY"

# ── Execute All 3 Equivalent Workloads ────────────────────────────────────────
WORKLOADS=(adler32_roundtrip ray_tracer equiv_verify)

for wl in "${WORKLOADS[@]}"; do
    wl_dir="$WORKLOAD_ROOT/$wl"
    zag_src="$wl_dir/${wl}.zag"
    cpp_src="$wl_dir/${wl}.cpp"
    antt_src="$wl_dir/${wl}.antt"
    rtt_src="$wl_dir/${wl}.rtt"

    ZAG_FREE_MEASURED[$wl]=0
    ZAG_FREE_BENCH_MS[$wl]="N/A"
    ZAG_FREE_VERIFY_MS[$wl]="N/A"
    ZAG_FREE_WITNESS[$wl]=""

    CPP_O3_MEASURED[$wl]=0
    CPP_O3_BENCH_MS[$wl]="N/A"
    CPP_O3_WITNESS[$wl]=""

    RATTLE_VERIFY_MEASURED[$wl]=0
    RATTLE_VERIFY_MS[$wl]="N/A"
    RATTLE_VERIFY_RSS[$wl]="N/A"

    RATTLE_BENCH_MEASURED[$wl]=0
    RATTLE_BENCH_MS[$wl]="N/A"
    RATTLE_BENCH_RSS[$wl]="N/A"
    RATTLE_BENCH_WITNESS[$wl]=""

    RATTLE_STATUS[$wl]="UNMEASURED"
    RATTLE_REASON[$wl]="$RATTLE_BUILD_REASON"

    # 1. Zag (--no-freedom) & Zag (Freedom-ON)
    if [ "$HAS_ZNC" -eq 1 ]; then
        nf_ok=0
        fr_ok=0
        bin_nofree="$TMPDIR_WORK/${wl}_zag_nofreedom"
        bin_free="$TMPDIR_WORK/${wl}_zag_freedom"
        c_out="$TMPDIR_WORK/${wl}_znc.out"
        c_err="$TMPDIR_WORK/${wl}_znc.err"

        # Cold compile (--no-freedom, bypassing foreground cache)
        measure_cmd "$c_out" "$c_err" "$ZNC_BIN" "$zag_src" -o "$bin_nofree" --no-freedom --no-zagd --no-analyze --no-foreground-cache
        if [ "$LAST_RC" -ne 0 ] || [ ! -x "$bin_nofree" ]; then
            echo "WARN: znc --no-freedom failed for $wl (rc=$LAST_RC); recording FAILED_COMPILE" >&2
            cat "$c_err" >&2 || true
            record_row "$wl" "zag_no_freedom" "FAILED_COMPILE" "$LAST_MS" "N/A" "$LAST_RSS_KB" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "compile_rc=$LAST_RC"
        else
            nf_cold_ms="$LAST_MS"
            nf_rss="$LAST_RSS_KB"
            measure_cmd "$c_out" "$c_err" "$ZNC_BIN" "$zag_src" -o "$bin_nofree" --no-freedom --no-zagd --no-analyze
            if [ "$LAST_RC" -ne 0 ] || [ ! -x "$bin_nofree" ]; then
                echo "WARN: zag_no_freedom warm compile failed for $wl (rc=$LAST_RC); rejecting retained output" >&2
                cat "$c_err" >&2 || true
                cp "$c_err" "${OUT_TSV}.${wl}.zag_no_freedom.warm.stderr"
                record_row "$wl" "zag_no_freedom" "FAILED_WARM_COMPILE" "$nf_cold_ms" "N/A" "$nf_rss" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "warm_rc=$LAST_RC"
            else
                nf_warm_ms="$LAST_MS"
                run_binary_measurements "$wl" "zag_no_freedom" "$bin_nofree" "$nf_cold_ms" "$nf_warm_ms" "$nf_rss"
                nf_ok=1
            fi
        fi

        # Cold compile (Freedom-ON, default)
        measure_cmd "$c_out" "$c_err" "$ZNC_BIN" "$zag_src" -o "$bin_free" --no-zagd --no-analyze --no-foreground-cache
        if [ "$LAST_RC" -ne 0 ] || [ ! -x "$bin_free" ]; then
            echo "WARN: znc Freedom-ON failed for $wl (rc=$LAST_RC); recording FAILED_COMPILE" >&2
            cat "$c_err" >&2 || true
            record_row "$wl" "zag_freedom_on" "FAILED_COMPILE" "$LAST_MS" "N/A" "$LAST_RSS_KB" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "compile_rc=$LAST_RC"
        else
            fr_cold_ms="$LAST_MS"
            fr_rss="$LAST_RSS_KB"
            measure_cmd "$c_out" "$c_err" "$ZNC_BIN" "$zag_src" -o "$bin_free" --no-zagd --no-analyze
            if [ "$LAST_RC" -ne 0 ] || [ ! -x "$bin_free" ]; then
                echo "WARN: zag_freedom_on warm compile failed for $wl (rc=$LAST_RC); rejecting retained output" >&2
                cat "$c_err" >&2 || true
                cp "$c_err" "${OUT_TSV}.${wl}.zag_freedom_on.warm.stderr"
                record_row "$wl" "zag_freedom_on" "FAILED_WARM_COMPILE" "$fr_cold_ms" "N/A" "$fr_rss" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "warm_rc=$LAST_RC"
            else
                fr_warm_ms="$LAST_MS"
                run_binary_measurements "$wl" "zag_freedom_on" "$bin_free" "$fr_cold_ms" "$fr_warm_ms" "$fr_rss"
                fr_ok=1
                ZAG_FREE_MEASURED[$wl]=1
                ZAG_FREE_VERIFY_MS[$wl]="$LAST_RUN_VERIFY_MS"
                ZAG_FREE_BENCH_MS[$wl]="$LAST_RUN_BENCH_MS"
                ZAG_FREE_WITNESS[$wl]="$LAST_RUN_WITNESS"
            fi
        fi

        if [ "$nf_ok" -eq 1 ] && [ "$fr_ok" -eq 1 ] && [ -x "$bin_nofree" ] && [ -x "$bin_free" ]; then
            sz_nf=$(file_size_bytes "$bin_nofree")
            sz_fr=$(file_size_bytes "$bin_free")
            sha_nf=$(file_sha256 "$bin_nofree")
            sha_fr=$(file_sha256 "$bin_free")
            if [ "$sha_nf" = "$sha_fr" ]; then
                elf_diff_bytes=0
            else
                elf_diff_bytes=$( (cmp -l "$bin_nofree" "$bin_free" 2>/dev/null || true) | wc -l | awk '{print $1}' )
            fi
            delta_ms=$(awk -v a="${fr_cold_ms:-0}" -v b="${nf_cold_ms:-0}" 'BEGIN { printf "%+.3f", a - b }')
            delta_sz=$((sz_fr - sz_nf))
            printf "%s\t%s\t%s\t%s\t%s\t%s\n" "$wl" "$delta_ms" "$delta_sz" "$elf_diff_bytes" "$sha_nf" "$sha_fr" >> "$DIFF_SUMMARY"
        fi
    else
        record_row "$wl" "zag_no_freedom" "UNMEASURED (znc binary not found; build znc first or pass --znc)" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A"
        record_row "$wl" "zag_freedom_on" "UNMEASURED (znc binary not found; build znc first or pass --znc)" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A"
    fi

    # 2. C++ Reference Baselines (g++ -O0 and g++ -O3)
    if [ "$HAS_GPP" -eq 1 ]; then
        for opt in O0 O3; do
            bin_cpp="$TMPDIR_WORK/${wl}_cpp_${opt}"
            c_out="$TMPDIR_WORK/${wl}_cpp_${opt}.out"
            c_err="$TMPDIR_WORK/${wl}_cpp_${opt}.err"
            measure_cmd "$c_out" "$c_err" "$GPP_BIN" -std=c++17 "-${opt}" -Wall -Wextra "$cpp_src" -o "$bin_cpp"
            if [ "$LAST_RC" -ne 0 ]; then
                echo "FATAL: g++ -${opt} failed to compile $cpp_src" >&2
                cat "$c_err" >&2 || true
                exit 1
            fi
            cpp_cold_ms="$LAST_MS"
            cpp_rss="$LAST_RSS_KB"
            run_binary_measurements "$wl" "cpp_${opt}" "$bin_cpp" "$cpp_cold_ms" "N/A" "$cpp_rss"
            if [ "$opt" = "O3" ]; then
                CPP_O3_MEASURED[$wl]=1
                CPP_O3_BENCH_MS[$wl]="$LAST_RUN_BENCH_MS"
                CPP_O3_WITNESS[$wl]="$LAST_RUN_WITNESS"
            fi
        done
    else
        record_row "$wl" "cpp_O0" "UNMEASURED (g++ not installed)" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A"
        record_row "$wl" "cpp_O3" "UNMEASURED (g++ not installed)" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A"
    fi

    # 3. Actual Equivalent Rattle / AnTT Execution (strictly fail-closed)
    # 3a. Tier-1 AnTT proof verification if built antt + matching <wl>.antt exist
    antt_verified=0
    if [ -f "$antt_src" ] && [ -n "$ANTT_BIN" ] && [ -n "$RATTLE_SOURCE_DIR" ] && [ -d "$RATTLE_SOURCE_DIR/antt/lib" ]; then
        if run_antt_verification "$wl" "$antt_src"; then
            antt_verified=1
        fi
    fi

    # 3b. Tier-2 Rattle native equivalent workload binary (pre-built or compiled from <wl>.rtt)
    rattle_exec=""
    rattle_compile_ms="N/A"
    rattle_compile_rss="N/A"
    if [ -n "$RATTLE_BIN_DIR" ] && [ -x "$RATTLE_BIN_DIR/${wl}_rattle" ]; then
        rattle_exec="$RATTLE_BIN_DIR/${wl}_rattle"
    elif [ -x "$RATTLE_BUILD_CACHE/out/bin/${wl}_rattle" ]; then
        rattle_exec="$RATTLE_BUILD_CACHE/out/bin/${wl}_rattle"
    elif [ -n "$RATTLE_BIN" ] && [ -f "$rtt_src" ]; then
        rtt_bin="$TMPDIR_WORK/${wl}_rattle"
        r_out="$LOG_DIR/rattle_compile_${wl}.out.log"
        r_err="$LOG_DIR/rattle_compile_${wl}.err.log"
        measure_cmd "$r_out" "$r_err" "$RATTLE_BIN" "$rtt_src" -o "$rtt_bin"
        if [ "$LAST_RC" -eq 0 ] && [ -x "$rtt_bin" ]; then
            rattle_exec="$rtt_bin"
            rattle_compile_ms="$LAST_MS"
            rattle_compile_rss="$LAST_RSS_KB"
        else
            RATTLE_REASON[$wl]="rattle_compile_failed_rc_${LAST_RC}_for_${wl}.rtt"
        fi
    fi

    if [ -n "$rattle_exec" ]; then
        run_binary_measurements "$wl" "rattle_source_build" "$rattle_exec" "$rattle_compile_ms" "N/A" "$rattle_compile_rss"
        RATTLE_BENCH_MEASURED[$wl]=1
        RATTLE_BENCH_MS[$wl]="$LAST_RUN_BENCH_MS"
        RATTLE_BENCH_RSS[$wl]="$LAST_RUN_BENCH_RSS"
        RATTLE_BENCH_WITNESS[$wl]="$LAST_RUN_WITNESS"
        if [ "${RATTLE_VERIFY_MEASURED[$wl]}" -eq 0 ]; then
            RATTLE_VERIFY_MEASURED[$wl]=1
            RATTLE_VERIFY_MS[$wl]="$LAST_RUN_VERIFY_MS"
            RATTLE_VERIFY_RSS[$wl]="$LAST_RUN_VERIFY_RSS"
        fi
        RATTLE_STATUS[$wl]="MEASURED"
        RATTLE_REASON[$wl]="equivalent_rattle_executed_and_checksum_matched"
    else
        # Record exact honest reason why this Rattle workload binary was not executed
        exact_reason=""
        if [ -n "$RATTLE_BIN" ] && [ ! -f "$rtt_src" ]; then
            exact_reason="missing_equivalent_rattle_source_or_binary (${wl}.rtt / ${wl}_rattle not present)"
        elif [ "$antt_verified" -eq 1 ]; then
            exact_reason="tier1_antt_verified_only (${RATTLE_VERIFY_MS[$wl]}ms); tier2_rattle_runtime_not_built (${RATTLE_TIER2_SKIP_REASON:-$RATTLE_BUILD_REASON})"
        elif [ -n "$ANTT_BIN" ] && [ ! -f "$antt_src" ]; then
            exact_reason="tier1_antt_built_but_no_${wl}.antt; tier2_rattle_runtime_not_built (${RATTLE_TIER2_SKIP_REASON:-$RATTLE_BUILD_REASON})"
        elif [ -n "${RATTLE_REASON[$wl]}" ]; then
            exact_reason="${RATTLE_REASON[$wl]}"
        else
            exact_reason="rattle_binary_not_built"
        fi
        RATTLE_STATUS[$wl]="UNMEASURED"
        RATTLE_REASON[$wl]="$exact_reason"
        record_row "$wl" "rattle_source_build" "UNMEASURED (${exact_reason})" \
                   "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "rattle_status=UNMEASURED"
    fi
done

# ── Compute Strict Fail-Closed Competitive Verdict (Brutal Honesty Rule) ──────
TOTAL_WORKLOADS=${#WORKLOADS[@]}
BOTH_BENCH_COUNT=0
RATTLE_UNMEASURED_COUNT=0
ZAG_UNMEASURED_COUNT=0

for wl in "${WORKLOADS[@]}"; do
    if [ "${ZAG_FREE_MEASURED[$wl]}" -eq 1 ] && [ "${RATTLE_BENCH_MEASURED[$wl]}" -eq 1 ] \
       && [ -n "${ZAG_FREE_WITNESS[$wl]}" ] && [ "${ZAG_FREE_WITNESS[$wl]}" = "${RATTLE_BENCH_WITNESS[$wl]}" ]; then
        BOTH_BENCH_COUNT=$((BOTH_BENCH_COUNT + 1))
        ratio=$(awk -v r="${RATTLE_BENCH_MS[$wl]}" -v z="${ZAG_FREE_BENCH_MS[$wl]}" 'BEGIN { if (z <= 0) print "N/A"; else printf "%.3fx", r / z }')
        WORKLOAD_VERDICT[$wl]="MEASURED_HEAD_TO_HEAD zag_freedom_ms=${ZAG_FREE_BENCH_MS[$wl]} rattle_ms=${RATTLE_BENCH_MS[$wl]} zag_vs_rattle_speedup=${ratio} checksum_match=1"
    else
        if [ "${RATTLE_BENCH_MEASURED[$wl]}" -ne 1 ]; then
            RATTLE_UNMEASURED_COUNT=$((RATTLE_UNMEASURED_COUNT + 1))
        fi
        if [ "${ZAG_FREE_MEASURED[$wl]}" -ne 1 ]; then
            ZAG_UNMEASURED_COUNT=$((ZAG_UNMEASURED_COUNT + 1))
        fi
        WORKLOAD_VERDICT[$wl]="INCOMPLETE rattle_status=${RATTLE_STATUS[$wl]} reason=${RATTLE_REASON[$wl]}"
    fi
done

OVERALL_RATTLE_STATUS="UNMEASURED"
if [ "$RATTLE_UNMEASURED_COUNT" -eq 0 ]; then
    OVERALL_RATTLE_STATUS="MEASURED"
fi

if [ "$BOTH_BENCH_COUNT" -eq "$TOTAL_WORKLOADS" ] && [ "$RATTLE_UNMEASURED_COUNT" -eq 0 ] && [ "$ZAG_UNMEASURED_COUNT" -eq 0 ]; then
    COMPETITIVE_VERDICT_LINE="COMPETITIVE_VERDICT=MEASURED_HEAD_TO_HEAD (both Zag and actual Rattle executed all ${TOTAL_WORKLOADS}/${TOTAL_WORKLOADS} equivalent workloads with 100% checksum match)"
else
    COMPETITIVE_VERDICT_LINE="COMPETITIVE_VERDICT=INCOMPLETE (actual equivalent Rattle execution required before declaring victory)"
fi

cp "$TSV_TMP" "$OUT_TSV"

# Only actual matched runtime rows count (PR #85 benchmark integrity guard).
# AnTT proof checks and tool detection are not equivalent runtime measurements;
# warm compile failures never qualify.
COMPARISON_COMPLETE=1
for wl in "${WORKLOADS[@]}"; do
    for impl in zag_no_freedom zag_freedom_on rattle_source_build; do
        if ! awk -F '\t' -v w="$wl" -v i="$impl" '$1 == w && $2 == i && $3 == "MEASURED" && $8 != "N/A" && $10 != "N/A" {found=1} END {exit !found}' "$OUT_TSV"; then
            COMPARISON_COMPLETE=0
        fi
    done
done

# ── Generate Honest Markdown Summary Report ───────────────────────────────────
CPU_MODEL=$(LC_ALL=C lscpu 2>/dev/null | sed -n 's/^Model name:[[:space:]]*//p' | head -n 1 || true)
[ -n "$CPU_MODEL" ] || CPU_MODEL="unavailable"
CPU_COUNT=$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo "unavailable")
KERNEL_INFO=$(uname -srm)
TIMESTAMP_UTC=$(date -u '+%Y-%m-%dT%H:%M:%SZ')

{
    echo "# Wave 10C-v2 Equivalent-Workload Head-to-Head Benchmark Report"
    echo ""
    echo "- **Timestamp (UTC)**: \`$TIMESTAMP_UTC\`"
    echo "- **Kernel / Arch**: \`$KERNEL_INFO\`"
    echo "- **CPU**: \`$CPU_MODEL\` (\`$CPU_COUNT\` logical cores)"
    echo "- **Repetitions (\`RUNS\`)**: \`$RUNS\` (median wall-clock ms; peak RSS via \`/usr/bin/time -v\` when available)"
    echo "- **Workload Parameters**: \`adler32_roundtrip --bench $ADLER_ITERS\`, \`ray_tracer --bench $RAY_FRAMES\`, \`equiv_verify --bench $VERIFY_ITERS\`"
    echo "- **Rattle Auto-Build**: \`ZAG_AUTO_BUILD_RATTLE=$ZAG_AUTO_BUILD_RATTLE\` | pinned \`anthropics/rattle@${RATTLE_PINNED_COMMIT}\` | state=\`$RATTLE_BUILD_STATE\` | wall=\`${RATTLE_BUILD_WALL_MS} ms\` | rss=\`${RATTLE_BUILD_RSS_KB} KiB\` | reason=\`$RATTLE_BUILD_REASON\`"
    echo "- **Tools Detected**:"
    echo "  - Zag \`znc\`: $([ "$HAS_ZNC" -eq 1 ] && echo "\`$ZNC_BIN\`" || echo "NOT FOUND")"
    echo "  - C++ \`g++\`: $([ "$HAS_GPP" -eq 1 ] && echo "\`$GPP_BIN\` ($("$GPP_BIN" --version | head -n 1))" || echo "NOT FOUND")"
    echo "  - Rattle \`antt\` (Tier 1): $([ -n "$ANTT_BIN" ] && echo "\`$ANTT_BIN\`" || echo "NOT BUILT")"
    echo "  - Rattle \`rattle\` (Tier 2): $([ -n "$RATTLE_BIN" ] && echo "\`$RATTLE_BIN\`" || echo "NOT BUILT")"
    echo ""
    echo "## Golden Checksum & Witness Equality Gate"
    echo ""
    echo "Every executed implementation was checked for exit code \`0\`, \`VERIFIED=1\`, and **100% identical stdout witness**:"
    echo ""
    for wl in "${WORKLOADS[@]}"; do
        echo "- **\`$wl\`** (\`--verify\`): \`${GOLDEN_VERIFY_LINE[$wl]}\`"
        echo "- **\`$wl\`** (\`--bench\`):  \`${GOLDEN_BENCH_LINE[$wl]}\`"
    done
    echo ""
    echo "## Independent Timing & Resource Matrix"
    echo ""
    echo "| Workload | Implementation | Status | Compile Cold (ms) | Compile Warm (ms) | Compile RSS (KiB) | Binary (B) | Verify (ms) | Verify RSS (KiB) | Bench (ms) | Bench RSS (KiB) | Throughput |"
    echo "|---|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|"
    awk -F'\t' 'NR > 1 {
        printf "| `%s` | `%s` | %s | %s | %s | %s | %s | %s | %s | %s | %s | %s |\n",
            $1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12
    }' "$OUT_TSV"
    echo ""
    if [ -s "$DIFF_SUMMARY" ]; then
        echo "## Zag Optimization Overhead & ELF Byte Diff (\`--no-freedom\` vs. Freedom-ON)"
        echo ""
        echo "| Workload | Compile Time Delta (ms) | Binary Size Delta (B) | ELF Differing Bytes | \`--no-freedom\` SHA-256 | Freedom-ON SHA-256 |"
        echo "|---|---:|---:|---:|---|---|"
        awk -F'\t' '{
            printf "| `%s` | %s | %s | %s | `%.16s` | `%.16s` |\n", $1, $2, $3, $4, $5, $6
        }' "$DIFF_SUMMARY"
        echo ""
    fi
    echo "## Per-Workload Head-to-Head Verdict (Brutal Honesty Rule)"
    echo ""
    echo "| Workload | Rattle Status | Tier-1 AnTT Verify (ms) | Zag Freedom Bench (ms) | Rattle Bench (ms) | C++ \`-O3\` Bench (ms) | Verdict / Exact Reason |"
    echo "|---|---|---:|---:|---:|---:|---|"
    for wl in "${WORKLOADS[@]}"; do
        echo "| \`$wl\` | \`${RATTLE_STATUS[$wl]}\` | ${RATTLE_VERIFY_MS[$wl]} | ${ZAG_FREE_BENCH_MS[$wl]} | ${RATTLE_BENCH_MS[$wl]} | ${CPP_O3_BENCH_MS[$wl]} | ${WORKLOAD_VERDICT[$wl]} |"
    done
    echo ""
    echo "## Overall Competitive Verdict"
    echo ""
    echo "\`\`\`text"
    echo "rattle_status=${OVERALL_RATTLE_STATUS} measured_workloads=${BOTH_BENCH_COUNT}/${TOTAL_WORKLOADS} build_state=${RATTLE_BUILD_STATE} reason=${RATTLE_BUILD_REASON}"
    echo "${COMPETITIVE_VERDICT_LINE}"
    echo "\`\`\`"
    echo ""
    if [ "$COMPARISON_COMPLETE" -eq 1 ]; then
        echo "**MATCHED RUNTIME ROWS COMPLETE.** All three workloads have witnessed Zag and Rattle runtime measurements. Compilation and proof axes remain separate; no overall victory is implied."
    else
        echo "**NO COMPLETE HEAD-TO-HEAD COMPARISON.** Smoke report only: one or more matching runtime rows failed or are UNMEASURED. Tool detection and proof-only rows do not count."
    fi
    echo ""
    echo "Raw TSV data saved to \`$OUT_TSV\`."
} > "$OUT_MD"

# Machine-parseable stdout summary (including mandatory Brutal Honesty lines)
for wl in "${WORKLOADS[@]}"; do
    echo "WORKLOAD_RATTLE_STATUS workload=${wl} rattle_status=${RATTLE_STATUS[$wl]} verify_measured=${RATTLE_VERIFY_MEASURED[$wl]} bench_measured=${RATTLE_BENCH_MEASURED[$wl]} reason=${RATTLE_REASON[$wl]}"
done
echo "rattle_status=${OVERALL_RATTLE_STATUS} measured_workloads=${BOTH_BENCH_COUNT}/${TOTAL_WORKLOADS} build_state=${RATTLE_BUILD_STATE} reason=${RATTLE_BUILD_REASON}"
echo "${COMPETITIVE_VERDICT_LINE}"
echo "Report written to: $OUT_MD"
echo "TSV written to:    $OUT_TSV"

if [ "$REQUIRE_COMPARISON" -eq 1 ] && [ "$COMPARISON_COMPLETE" -ne 1 ]; then
    echo "Comparison incomplete; see retained report and TSV." >&2
    exit 1
fi

if awk -F '\t' '$2 ~ /^zag_/ && $3 ~ /^FAILED_/ {bad=1} END {exit !bad}' "$OUT_TSV"; then
    echo "Zag compile failure; see retained report and TSV." >&2
    exit 1
fi
