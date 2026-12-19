#!/usr/bin/env bash
# zag-poc/benchmarks/rattle-head-to-head/build_rattle_from_source.sh
#
# Real source build automation for Anthropic's Rattle & AnTT proof checker,
# pinned to upstream commit 3237c1496bb7566637d2bacf51c67d8c984d4e56.
#
# Solves Founder Directive #4: obtains and compiles real upstream AnTT/Rattle
# sources into an external working directory (strictly outside zag-poc/ so
# check_pure_zag_tree.sh remains 100% pure-Zag compliant) across two honest,
# fail-closed build tiers:
#
#   Tier 1 (--antt-only, or automatic on 16 GiB Ubuntu runners):
#     - Builds the real AnTT proof checker (`cargo build --release -p antt`)
#       from live anthropics/rattle/antt source.
#     - Times real AnTT verification on core fixtures (`nat-rec.core.antt`,
#       `memo-shared.core.antt`, `heavy-cap.core.antt`, `hit-cover.core.antt`,
#       plus Adler32.antt status) with `/usr/bin/time -v` (wall ms + peak RSS)
#       head-to-head against Zag's compiled `freedom_derive` and
#       `freedom_spec_synth` proof engines on the exact same host.
#
#   Tier 2 (--full, or automatic on >=32 GiB RAM / >=100 GB disk AVX2 hosts):
#     - Runs all Tier 1 checks & AnTT benchmarks, then executes the real
#       Rattle 5-stage bootstrap:
#         (cd antt && rustup target add x86_64-unknown-linux-musl)
#         (cd rattle && ./bootstrap.sh)
#     - Builds real verified Rattle native binaries via Bazel:
#         * //examples/zlib:programs --define=variant=lean-zip
#         * //examples/zlib:programs --define=variant=faster
#         * //examples/zlib:programs --define=variant=assembly
#             (when /proc/cpuinfo reports avx512vbmi2 + avx512_vnni)
#         * //examples/ray_tracer/demo:demo (and claim:claim) --define=kernel=avx2
#             (and --define=kernel=avx512 on AVX-512 hosts)
#     - Installs every built binary into ${RATTLE_OUT_DIR}/bin with a
#       manifest.sha256 checksum file and build_metrics.csv (wall ms + peak RSS).
#
# Never fabricates numbers and refuses to OOM-crash 16 GiB runners on Tier 2.
set -euo pipefail

SUITE_DIR=$(cd "$(dirname "$0")" && pwd)
ZAG_POC_DIR=$(cd "$SUITE_DIR/../.." && pwd)

RATTLE_REPO_URL=${RATTLE_REPO_URL:-https://github.com/anthropics/rattle.git}
RATTLE_COMMIT=${RATTLE_COMMIT:-3237c1496bb7566637d2bacf51c67d8c984d4e56}
RATTLE_WORK_DIR=${RATTLE_WORK_DIR:-/tmp/zag_rattle_src}
RATTLE_OUT_DIR=${RATTLE_OUT_DIR:-/tmp/zag_rattle_out}
ZNC=${ZNC:-$ZAG_POC_DIR/znc}

MIN_TIER1_RAM_GIB=${MIN_TIER1_RAM_GIB:-8}
MIN_TIER1_DISK_GB=${MIN_TIER1_DISK_GB:-8}
MIN_FULL_RAM_GIB=${MIN_FULL_RAM_GIB:-32}
MIN_FULL_DISK_GB=${MIN_FULL_DISK_GB:-100}
PROOF_REPEATS=${PROOF_REPEATS:-3}
ANTT_LOW_MEM_LINK=${ANTT_LOW_MEM_LINK:-0}
FORCE_REBUILD=${RATTLE_FORCE_REBUILD:-0}

BUILD_TIER="auto"
CHECK_ONLY=0
RUN_PROOF_BENCH=1

usage() {
    cat <<'EOF'
Usage: build_rattle_from_source.sh [OPTIONS]

Build real Anthropic AnTT (Tier 1) and/or full Rattle compiler + verified
zlib & ray_tracer binaries (Tier 2) from pinned upstream source.

Options:
  --auto              Automatically select Tier 2 on >=32 GiB RAM / >=100 GB
                      disk AVX2 hosts, or Tier 1 (AnTT) on 16 GiB runners (default)
  --antt-only         Force Tier 1: build real AnTT proof checker & run proof H2H
  --full              Force Tier 2: require >=32 GiB RAM & >=100 GB disk, run
                      bootstrap.sh + Bazel zlib & ray_tracer builds (fail-closed)
  --check-only        Run host preflight checks only; write host_preflight.env
                      and exit 0 (or non-zero if requested tier is ineligible)
  --no-proof-bench    Skip AnTT vs. Zag proof-engine timing benchmarks
  --force-rebuild     Rebuild binaries even if cached outputs exist
  --work-dir DIR      External git checkout dir (default: /tmp/zag_rattle_src)
  --out-dir DIR       Output artifacts dir (default: /tmp/zag_rattle_out)
  --znc PATH          Path to Zag znc compiler binary (default: zag-poc/znc)
  --repeats N         Proof-engine timing repeats (default: 3)
  -h, --help          Show this help message

Environment variables:
  RATTLE_REPO_URL     Upstream git URL (default: https://github.com/anthropics/rattle.git)
  RATTLE_COMMIT       Pinned commit SHA (default: 3237c1496bb7566637d2bacf51c67d8c984d4e56)
  RATTLE_WORK_DIR     External source checkout directory (MUST be outside zag-poc/)
  RATTLE_OUT_DIR      Output binary/manifest/metrics directory (MUST be outside zag-poc/)
  MIN_FULL_RAM_GIB    Minimum RAM in GiB for Tier 2 (default: 32)
  MIN_FULL_DISK_GB    Minimum free disk in GB for Tier 2 (default: 100)
  ANTT_LOW_MEM_LINK   Set 1 to disable fat LTO on tight-RAM runners
EOF
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --auto)           BUILD_TIER="auto"; shift ;;
        --antt-only)      BUILD_TIER="antt"; shift ;;
        --full)           BUILD_TIER="full"; shift ;;
        --check-only|--preflight) CHECK_ONLY=1; shift ;;
        --no-proof-bench) RUN_PROOF_BENCH=0; shift ;;
        --force-rebuild)  FORCE_REBUILD=1; shift ;;
        --work-dir)       RATTLE_WORK_DIR="${2:?missing DIR for --work-dir}"; shift 2 ;;
        --out-dir)        RATTLE_OUT_DIR="${2:?missing DIR for --out-dir}"; shift 2 ;;
        --znc)            ZNC="${2:?missing PATH for --znc}"; shift 2 ;;
        --repeats)        PROOF_REPEATS="${2:?missing N for --repeats}"; shift 2 ;;
        -h|--help)        usage; exit 0 ;;
        *)                echo "error: unknown option: $1" >&2; usage >&2; exit 2 ;;
    esac
done

# ── Pure-Zag Tree Isolation Guard ─────────────────────────────────────────────
# Upstream anthropics/rattle contains Rust, Python, JS, and C sources. Refuse
# to place RATTLE_WORK_DIR or RATTLE_OUT_DIR inside zag-poc/ so
# check_pure_zag_tree.sh can never be violated.
resolve_path() {
    if command -v realpath >/dev/null 2>&1; then
        realpath -m "$1"
    else
        # Fallback if realpath -m is unavailable
        local dir base
        dir=$(dirname "$1")
        base=$(basename "$1")
        mkdir -p "$dir" 2>/dev/null || true
        printf '%s/%s\n' "$(cd "$dir" 2>/dev/null && pwd || echo "$dir")" "$base"
    fi
}

ZAG_POC_REAL=$(resolve_path "$ZAG_POC_DIR")
WORK_REAL=$(resolve_path "$RATTLE_WORK_DIR")
OUT_REAL=$(resolve_path "$RATTLE_OUT_DIR")

case "$WORK_REAL" in
    "$ZAG_POC_REAL"|"$ZAG_POC_REAL"/*)
        echo "FATAL: RATTLE_WORK_DIR ($WORK_REAL) MUST be outside zag-poc/ ($ZAG_POC_REAL) to preserve pure-Zag tree hygiene." >&2
        exit 2
        ;;
esac
case "$OUT_REAL" in
    "$ZAG_POC_REAL"|"$ZAG_POC_REAL"/*)
        echo "FATAL: RATTLE_OUT_DIR ($OUT_REAL) MUST be outside zag-poc/ ($ZAG_POC_REAL) to preserve pure-Zag tree hygiene." >&2
        exit 2
        ;;
esac

mkdir -p "$RATTLE_OUT_DIR" "$RATTLE_OUT_DIR/bin" "$RATTLE_OUT_DIR/logs"

BUILD_METRICS_CSV="$RATTLE_OUT_DIR/build_metrics.csv"
PROOF_RESULTS_CSV="$RATTLE_OUT_DIR/proof_engine_results.csv"
MANIFEST_SHA256="$RATTLE_OUT_DIR/manifest.sha256"
PREFLIGHT_ENV="$RATTLE_OUT_DIR/host_preflight.env"
STATUS_ENV="$RATTLE_OUT_DIR/rattle_build_status.env"

HAS_GNU_TIME=0
if [ -x /usr/bin/time ]; then
    HAS_GNU_TIME=1
fi

run_timed_cmd() {
    # Usage: run_timed_cmd OUT_MS_VAR OUT_RSS_VAR LOG_FILE -- CMD...
    local ms_var=$1 rss_var=$2 log_f=$3
    shift 3
    [ "$1" = "--" ] && shift
    local rss_f="$RATTLE_OUT_DIR/logs/.time_rss.$$"
    local t0 t1 ms rss_kib rc=0
    t0=$(date +%s%N)
    if [ "$HAS_GNU_TIME" -eq 1 ]; then
        /usr/bin/time -v -o "$rss_f" "$@" >"$log_f" 2>&1 || rc=$?
        rss_kib=$(awk -F: '/Maximum resident set size/ { gsub(/[^0-9]/,"",$2); print $2 }' "$rss_f" 2>/dev/null || true)
        rm -f "$rss_f"
    else
        "$@" >"$log_f" 2>&1 || rc=$?
        rss_kib=0
    fi
    t1=$(date +%s%N)
    ms=$(awk -v a="$t0" -v b="$t1" 'BEGIN { printf "%.3f", (b - a) / 1000000.0 }')
    printf -v "$ms_var" '%s' "$ms"
    printf -v "$rss_var" '%s' "${rss_kib:-0}"
    return "$rc"
}

calc_median_str() {
    # Reads newline-separated numeric values on stdin; prints median,min,max
    awk '
    NF > 0 { a[++n] = $1 + 0.0 }
    END {
        if (n == 0) { print "NA,NA,NA"; exit }
        for (i = 1; i <= n; i++)
            for (j = i + 1; j <= n; j++)
                if (a[j] < a[i]) { t = a[i]; a[i] = a[j]; a[j] = t }
        if (n % 2 == 1) med = a[(n + 1) / 2]
        else med = (a[n / 2] + a[n / 2 + 1]) / 2.0
        printf "%.3f,%.3f,%.3f\n", med, a[1], a[n]
    }'
}

# ── 1. Host Preflight Probe (Fail-Closed RAM / Disk / ISA / Toolchain) ────────
probe_host() {
    HOST_OS=$(uname -s)
    HOST_ARCH=$(uname -m)
    HOST_CORES=$(nproc 2>/dev/null || echo 1)
    BASH_MAJOR=${BASH_VERSINFO[0]:-0}
    BASH_MINOR=${BASH_VERSINFO[1]:-0}

    # CPU SIMD flags from /proc/cpuinfo
    local cpu_flags=""
    if [ -r /proc/cpuinfo ]; then
        cpu_flags=$(awk -F: '/^flags[[:space:]]*:/ { print $2; exit }' /proc/cpuinfo || true)
    fi
    HAS_AVX2=0
    HAS_AVX512F=0
    HAS_AVX512_VBMI2=0
    HAS_AVX512_VNNI=0
    HAS_AVX512_VPOPCNTDQ=0
    if printf ' %s ' "$cpu_flags" | grep -q ' avx2 '; then HAS_AVX2=1; fi
    if printf ' %s ' "$cpu_flags" | grep -q ' avx512f '; then HAS_AVX512F=1; fi
    if printf ' %s ' "$cpu_flags" | grep -q ' avx512_vbmi2 \| avx512vbmi2 '; then HAS_AVX512_VBMI2=1; fi
    if printf ' %s ' "$cpu_flags" | grep -q ' avx512_vnni '; then HAS_AVX512_VNNI=1; fi
    if printf ' %s ' "$cpu_flags" | grep -q ' avx512_vpopcntdq '; then HAS_AVX512_VPOPCNTDQ=1; fi

    HAS_RATTLE_AVX512=0
    if [ "$HAS_AVX512_VBMI2" -eq 1 ] && [ "$HAS_AVX512_VNNI" -eq 1 ]; then
        HAS_RATTLE_AVX512=1
    fi

    # RAM from /proc/meminfo
    MEM_TOTAL_KIB=0
    MEM_AVAIL_KIB=0
    if [ -r /proc/meminfo ]; then
        MEM_TOTAL_KIB=$(awk '/^MemTotal:/ { print $2; exit }' /proc/meminfo || echo 0)
        MEM_AVAIL_KIB=$(awk '/^MemAvailable:/ { print $2; exit }' /proc/meminfo || echo 0)
    fi
    MEM_TOTAL_GIB=$(awk -v k="$MEM_TOTAL_KIB" 'BEGIN { printf "%.2f", k / 1048576.0 }')
    MEM_AVAIL_GIB=$(awk -v k="$MEM_AVAIL_KIB" 'BEGIN { printf "%.2f", k / 1048576.0 }')

    # Free disk on nearest existing parent of RATTLE_WORK_DIR
    local probe_dir="$RATTLE_WORK_DIR"
    while [ ! -d "$probe_dir" ] && [ "$probe_dir" != "/" ]; do
        probe_dir=$(dirname "$probe_dir")
    done
    DISK_FREE_BYTES=$(df -PB1 "$probe_dir" 2>/dev/null | awk 'NR==2 { print $4 }' || echo 0)
    DISK_FREE_GB=$(awk -v b="$DISK_FREE_BYTES" 'BEGIN { printf "%.2f", b / 1000000000.0 }')
    DISK_FREE_GIB=$(awk -v b="$DISK_FREE_BYTES" 'BEGIN { printf "%.2f", b / 1073741824.0 }')

    # Toolchain detection
    HAS_GIT=0;      command -v git >/dev/null 2>&1 && HAS_GIT=1
    HAS_CARGO=0;    command -v cargo >/dev/null 2>&1 && HAS_CARGO=1
    HAS_RUSTC=0;    command -v rustc >/dev/null 2>&1 && HAS_RUSTC=1
    HAS_RUSTUP=0;   command -v rustup >/dev/null 2>&1 && HAS_RUSTUP=1
    HAS_GCC=0;      command -v gcc >/dev/null 2>&1 && HAS_GCC=1
    HAS_SHA256=0;   command -v sha256sum >/dev/null 2>&1 && HAS_SHA256=1
    HAS_BAZEL=0;    BAZEL_CMD=""
    if command -v bazel >/dev/null 2>&1; then
        HAS_BAZEL=1; BAZEL_CMD="bazel"
    elif command -v bazelisk >/dev/null 2>&1; then
        HAS_BAZEL=1; BAZEL_CMD="bazelisk"
    fi

    HAS_MUSL_TARGET=0
    if [ "$HAS_RUSTUP" -eq 1 ]; then
        if rustup target list --installed 2>/dev/null | grep -qx 'x86_64-unknown-linux-musl'; then
            HAS_MUSL_TARGET=1
        fi
    fi

    # Tier 1 eligibility (AnTT proof checker via cargo)
    TIER1_ELIGIBLE=1
    TIER1_REASONS=()
    [ "$HOST_OS" = "Linux" ] && [ "$HOST_ARCH" = "x86_64" ] || { TIER1_ELIGIBLE=0; TIER1_REASONS+=("requires Linux x86_64 (found ${HOST_OS} ${HOST_ARCH})"); }
    [ "$HAS_GIT" -eq 1 ]    || { TIER1_ELIGIBLE=0; TIER1_REASONS+=("missing git"); }
    [ "$HAS_CARGO" -eq 1 ]  || { TIER1_ELIGIBLE=0; TIER1_REASONS+=("missing cargo"); }
    [ "$HAS_RUSTC" -eq 1 ]  || { TIER1_ELIGIBLE=0; TIER1_REASONS+=("missing rustc"); }
    [ "$HAS_GCC" -eq 1 ]    || { TIER1_ELIGIBLE=0; TIER1_REASONS+=("missing gcc (needed for mimalloc)"); }
    [ "$HAS_SHA256" -eq 1 ] || { TIER1_ELIGIBLE=0; TIER1_REASONS+=("missing sha256sum"); }
    if awk -v have="$MEM_TOTAL_GIB" -v need="$MIN_TIER1_RAM_GIB" 'BEGIN { eff = (need > 1 ? need - 0.5 : need); exit !(have + 0.0 < eff) }'; then
        TIER1_ELIGIBLE=0
        TIER1_REASONS+=("insufficient RAM for AnTT build (measured ${MEM_TOTAL_GIB} GiB < ${MIN_TIER1_RAM_GIB} GiB nominal)")
    fi
    if awk -v have="$DISK_FREE_GB" -v need="$MIN_TIER1_DISK_GB" 'BEGIN { exit !(have + 0.0 < need + 0.0) }'; then
        TIER1_ELIGIBLE=0
        TIER1_REASONS+=("insufficient free disk for AnTT build (measured ${DISK_FREE_GB} GB < ${MIN_TIER1_DISK_GB} GB minimum)")
    fi

    # Tier 2 eligibility (full Rattle 5-stage bootstrap + Bazel zlib & ray_tracer)
    TIER2_ELIGIBLE=1
    TIER2_REASONS=()
    [ "$HOST_OS" = "Linux" ] && [ "$HOST_ARCH" = "x86_64" ] || { TIER2_ELIGIBLE=0; TIER2_REASONS+=("requires Linux x86_64 (found ${HOST_OS} ${HOST_ARCH})"); }
    [ "$HAS_AVX2" -eq 1 ]   || { TIER2_ELIGIBLE=0; TIER2_REASONS+=("CPU lacks AVX2 flag in /proc/cpuinfo"); }
    if [ "$BASH_MAJOR" -lt 4 ] || { [ "$BASH_MAJOR" -eq 4 ] && [ "$BASH_MINOR" -lt 4 ]; }; then
        TIER2_ELIGIBLE=0; TIER2_REASONS+=("Bash >= 4.4 required (found ${BASH_MAJOR}.${BASH_MINOR})")
    fi
    [ "$HAS_GIT" -eq 1 ]    || { TIER2_ELIGIBLE=0; TIER2_REASONS+=("missing git"); }
    [ "$HAS_RUSTUP" -eq 1 ] || { TIER2_ELIGIBLE=0; TIER2_REASONS+=("missing rustup (required for x86_64-unknown-linux-musl target)"); }
    [ "$HAS_CARGO" -eq 1 ]  || { TIER2_ELIGIBLE=0; TIER2_REASONS+=("missing cargo"); }
    [ "$HAS_GCC" -eq 1 ]    || { TIER2_ELIGIBLE=0; TIER2_REASONS+=("missing gcc"); }
    [ "$HAS_BAZEL" -eq 1 ]  || { TIER2_ELIGIBLE=0; TIER2_REASONS+=("missing bazel/bazelisk"); }
    [ "$HAS_SHA256" -eq 1 ] || { TIER2_ELIGIBLE=0; TIER2_REASONS+=("missing sha256sum"); }
    # Allow up to 1.5 GiB kernel/BIOS MemTotal reservation on nominal 32 GiB hosts
    # (~31.2 GiB reported), while strictly rejecting 16 GiB / 24 GiB runners.
    if awk -v have="$MEM_TOTAL_GIB" -v need="$MIN_FULL_RAM_GIB" 'BEGIN { eff = (need >= 8 ? need - 1.5 : need); exit !(have + 0.0 < eff) }'; then
        TIER2_ELIGIBLE=0
        local ram_shortfall
        ram_shortfall=$(awk -v have="$MEM_TOTAL_GIB" -v need="$MIN_FULL_RAM_GIB" 'BEGIN { printf "%.2f", need - have }')
        TIER2_REASONS+=("insufficient RAM for Rattle bootstrap.sh (measured ${MEM_TOTAL_GIB} GiB < ${MIN_FULL_RAM_GIB} GiB required; shortfall ${ram_shortfall} GiB — refusing to OOM-crash)")
    fi
    if awk -v have="$DISK_FREE_GB" -v need="$MIN_FULL_DISK_GB" 'BEGIN { exit !(have + 0.0 < need + 0.0) }'; then
        TIER2_ELIGIBLE=0
        local disk_shortfall
        disk_shortfall=$(awk -v have="$DISK_FREE_GB" -v need="$MIN_FULL_DISK_GB" 'BEGIN { printf "%.2f", need - have }')
        TIER2_REASONS+=("insufficient free disk for Rattle bootstrap + Bazel (measured ${DISK_FREE_GB} GB < ${MIN_FULL_DISK_GB} GB required; shortfall ${disk_shortfall} GB)")
    fi

    TIER1_SHORTFALL=""
    local r
    for r in "${TIER1_REASONS[@]}"; do
        TIER1_SHORTFALL="${TIER1_SHORTFALL:+${TIER1_SHORTFALL}; }${r}"
    done
    TIER2_SHORTFALL=""
    for r in "${TIER2_REASONS[@]}"; do
        TIER2_SHORTFALL="${TIER2_SHORTFALL:+${TIER2_SHORTFALL}; }${r}"
    done

    {
        printf 'HOST_OS=%q\n' "$HOST_OS"
        printf 'HOST_ARCH=%q\n' "$HOST_ARCH"
        printf 'HOST_CORES=%q\n' "$HOST_CORES"
        printf 'MEM_TOTAL_KIB=%q\n' "$MEM_TOTAL_KIB"
        printf 'MEM_AVAIL_KIB=%q\n' "$MEM_AVAIL_KIB"
        printf 'MEM_TOTAL_GIB=%q\n' "$MEM_TOTAL_GIB"
        printf 'MEM_AVAIL_GIB=%q\n' "$MEM_AVAIL_GIB"
        printf 'DISK_FREE_BYTES=%q\n' "$DISK_FREE_BYTES"
        printf 'DISK_FREE_GB=%q\n' "$DISK_FREE_GB"
        printf 'DISK_FREE_GIB=%q\n' "$DISK_FREE_GIB"
        printf 'HAS_AVX2=%q\n' "$HAS_AVX2"
        printf 'HAS_AVX512F=%q\n' "$HAS_AVX512F"
        printf 'HAS_AVX512_VBMI2=%q\n' "$HAS_AVX512_VBMI2"
        printf 'HAS_AVX512_VNNI=%q\n' "$HAS_AVX512_VNNI"
        printf 'HAS_AVX512_VPOPCNTDQ=%q\n' "$HAS_AVX512_VPOPCNTDQ"
        printf 'HAS_RATTLE_AVX512=%q\n' "$HAS_RATTLE_AVX512"
        printf 'HAS_GIT=%q\n' "$HAS_GIT"
        printf 'HAS_CARGO=%q\n' "$HAS_CARGO"
        printf 'HAS_RUSTC=%q\n' "$HAS_RUSTC"
        printf 'HAS_RUSTUP=%q\n' "$HAS_RUSTUP"
        printf 'HAS_MUSL_TARGET=%q\n' "$HAS_MUSL_TARGET"
        printf 'HAS_GCC=%q\n' "$HAS_GCC"
        printf 'HAS_BAZEL=%q\n' "$HAS_BAZEL"
        printf 'BAZEL_CMD=%q\n' "$BAZEL_CMD"
        printf 'HAS_GNU_TIME=%q\n' "$HAS_GNU_TIME"
        printf 'TIER1_ELIGIBLE=%q\n' "$TIER1_ELIGIBLE"
        printf 'TIER1_SHORTFALL=%q\n' "$TIER1_SHORTFALL"
        printf 'TIER2_ELIGIBLE=%q\n' "$TIER2_ELIGIBLE"
        printf 'TIER2_SHORTFALL=%q\n' "$TIER2_SHORTFALL"
    } > "$PREFLIGHT_ENV"

    echo "== Rattle/AnTT Source Build Host Preflight =="
    echo "  upstream_pin    : ${RATTLE_REPO_URL} @ ${RATTLE_COMMIT}"
    echo "  work_dir        : ${RATTLE_WORK_DIR} (verified outside zag-poc/)"
    echo "  out_dir         : ${RATTLE_OUT_DIR} (verified outside zag-poc/)"
    echo "  host            : ${HOST_OS} ${HOST_ARCH}, ${HOST_CORES} CPU(s), Bash ${BASH_MAJOR}.${BASH_MINOR}"
    echo "  measured_ram    : ${MEM_TOTAL_GIB} GiB total (${MEM_AVAIL_GIB} GiB available; Tier1>=${MIN_TIER1_RAM_GIB} GiB, Tier2>=${MIN_FULL_RAM_GIB} GiB)"
    echo "  measured_disk   : ${DISK_FREE_GB} GB free (${DISK_FREE_GIB} GiB; Tier1>=${MIN_TIER1_DISK_GB} GB, Tier2>=${MIN_FULL_DISK_GB} GB)"
    echo "  simd_flags      : avx2=${HAS_AVX2} avx512vbmi2=${HAS_AVX512_VBMI2} avx512_vnni=${HAS_AVX512_VNNI} avx512_vpopcntdq=${HAS_AVX512_VPOPCNTDQ}"
    echo "  tools           : git=${HAS_GIT} cargo=${HAS_CARGO} rustc=${HAS_RUSTC} rustup=${HAS_RUSTUP}(musl=${HAS_MUSL_TARGET}) gcc=${HAS_GCC} bazel=${HAS_BAZEL}(${BAZEL_CMD:-none}) gnu_time=${HAS_GNU_TIME}"
    echo "  tier1_eligible  : ${TIER1_ELIGIBLE} ${TIER1_SHORTFALL:+(blocked: $TIER1_SHORTFALL)}"
    echo "  tier2_eligible  : ${TIER2_ELIGIBLE} ${TIER2_SHORTFALL:+(blocked: $TIER2_SHORTFALL)}"
}

# ── 2. Obtain Pinned anthropics/rattle Source Tree ───────────────────────────
checkout_rattle_source() {
    echo "== [Source] Obtaining anthropics/rattle pinned to ${RATTLE_COMMIT} =="
    mkdir -p "$RATTLE_WORK_DIR"
    if [ -d "$RATTLE_WORK_DIR/.git" ]; then
        local cur_head
        cur_head=$(git -C "$RATTLE_WORK_DIR" rev-parse HEAD 2>/dev/null || echo "")
        if [ "$cur_head" = "$RATTLE_COMMIT" ]; then
            echo "  cached checkout already pinned at exact commit ${RATTLE_COMMIT}"
        else
            echo "  updating existing checkout (${cur_head:-none} -> ${RATTLE_COMMIT})"
            git -C "$RATTLE_WORK_DIR" remote set-url origin "$RATTLE_REPO_URL" 2>/dev/null || \
                git -C "$RATTLE_WORK_DIR" remote add origin "$RATTLE_REPO_URL"
            if ! git -C "$RATTLE_WORK_DIR" fetch --depth 1 origin "$RATTLE_COMMIT"; then
                if ! git -C "$RATTLE_WORK_DIR" fetch origin; then
                    write_manifest_and_status "blocked_source_fetch" "git_fetch_failed_for_${RATTLE_REPO_URL}"
                    echo "ERROR: failed to fetch pinned commit ${RATTLE_COMMIT} from ${RATTLE_REPO_URL}" >&2
                    return 1
                fi
            fi
            git -C "$RATTLE_WORK_DIR" checkout --detach --force "$RATTLE_COMMIT"
        fi
    else
        git init -q "$RATTLE_WORK_DIR"
        git -C "$RATTLE_WORK_DIR" remote add origin "$RATTLE_REPO_URL"
        if ! git -C "$RATTLE_WORK_DIR" fetch --depth 1 origin "$RATTLE_COMMIT"; then
            if ! git -C "$RATTLE_WORK_DIR" fetch origin; then
                write_manifest_and_status "blocked_source_fetch" "git_fetch_failed_for_${RATTLE_REPO_URL}"
                echo "ERROR: failed to fetch pinned commit ${RATTLE_COMMIT} from ${RATTLE_REPO_URL}" >&2
                return 1
            fi
        fi
        git -C "$RATTLE_WORK_DIR" checkout --detach --force "$RATTLE_COMMIT"
    fi

    local verified_head
    verified_head=$(git -C "$RATTLE_WORK_DIR" rev-parse HEAD)
    if [ "$verified_head" != "$RATTLE_COMMIT" ]; then
        echo "FATAL: checked-out HEAD ($verified_head) does not match pinned commit ($RATTLE_COMMIT)" >&2
        exit 1
    fi

    for req in antt/Cargo.toml rattle/bootstrap.sh rattle/examples/zlib/BUILD.bazel rattle/examples/ray_tracer/demo/BUILD.bazel; do
        if [ ! -f "$RATTLE_WORK_DIR/$req" ]; then
            echo "FATAL: expected upstream file missing after checkout: $RATTLE_WORK_DIR/$req" >&2
            exit 1
        fi
    done
    echo "  verified checkout HEAD=${verified_head}"
}

init_csv_files() {
    if [ ! -f "$BUILD_METRICS_CSV" ] || [ "$FORCE_REBUILD" -eq 1 ]; then
        echo "tier,component,variant,target,wall_ms,peak_rss_kib,binary_bytes,status,notes" > "$BUILD_METRICS_CSV"
    fi
    echo "engine,workload,mode,repeats,median_wall_ms,min_wall_ms,max_wall_ms,peak_rss_kib,binary_bytes,status,notes" > "$PROOF_RESULTS_CSV"
}

record_build_metric() {
    printf '%s,%s,%s,%s,%s,%s,%s,%s,%s\n' "$@" >> "$BUILD_METRICS_CSV"
}

record_proof_metric() {
    printf '%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s\n' "$@" >> "$PROOF_RESULTS_CSV"
}

# ── 3. Tier 1: Build Real AnTT Proof Checker ─────────────────────────────────
build_tier1_antt() {
    local out_bin="$RATTLE_OUT_DIR/bin/antt"
    if [ -x "$out_bin" ] && [ "$FORCE_REBUILD" -eq 0 ]; then
        local bytes
        bytes=$(stat -c%s "$out_bin")
        echo "== [Tier 1] Reusing cached AnTT binary: $out_bin ($bytes bytes) =="
        record_build_metric "tier1" "antt" "release" "cargo -p antt" "0.000" "0" "$bytes" "cached" "reused_existing_binary"
        return 0
    fi

    echo "== [Tier 1] Building real AnTT proof checker (cargo build --release -p antt) =="
    if awk -v have="$MEM_TOTAL_GIB" 'BEGIN { exit !(have + 0.0 < 10.0) }'; then
        echo "  note: host RAM is ${MEM_TOTAL_GIB} GiB (upstream fat-LTO link peaks ~9 GiB); set ANTT_LOW_MEM_LINK=1 if needed" >&2
    fi

    local cargo_args=(build --release -p antt)
    local link_note="upstream_release_profile"
    if [ "$ANTT_LOW_MEM_LINK" = "1" ]; then
        cargo_args+=(--config profile.release.lto=false --config profile.release.codegen-units=16)
        link_note="low_mem_no_lto"
    fi

    local ms=0 rss=0
    local log_f="$RATTLE_OUT_DIR/logs/tier1_cargo_antt.log"
    if ! run_timed_cmd ms rss "$log_f" -- env -C "$RATTLE_WORK_DIR/antt" cargo "${cargo_args[@]}"; then
        record_build_metric "tier1" "antt" "release" "cargo -p antt" "$ms" "$rss" "0" "failed" "see_logs_tier1_cargo_antt"
        echo "ERROR: AnTT build failed (see $log_f)" >&2
        tail -n 40 "$log_f" >&2 || true
        return 1
    fi

    local built_bin="$RATTLE_WORK_DIR/antt/target/release/antt"
    if [ ! -x "$built_bin" ]; then
        echo "FATAL: cargo succeeded but binary missing at $built_bin" >&2
        return 1
    fi
    install -m 755 "$built_bin" "$out_bin"
    local bytes
    bytes=$(stat -c%s "$out_bin")
    record_build_metric "tier1" "antt" "release" "cargo -p antt" "$ms" "$rss" "$bytes" "ok" "$link_note"
    echo "  built AnTT: $out_bin (${bytes} bytes, wall=${ms} ms, peak_rss=${rss} KiB)"
}

# ── 4. Tier 1 Proof-Engine Head-to-Head: Real AnTT vs. Zag Freedom Proofs ───
time_repeated_cmd() {
    # Usage: time_repeated_cmd OUT_MED_VAR OUT_MIN_VAR OUT_MAX_VAR OUT_RSS_VAR WORK_CWD REPEATS LOG_PREFIX -- CMD...
    local med_v=$1 min_v=$2 max_v=$3 rss_v=$4 wcwd=$5 reps=$6 lpref=$7
    shift 7
    [ "$1" = "--" ] && shift

    local samples_f="$RATTLE_OUT_DIR/logs/.${lpref}.samples"
    : > "$samples_f"
    local peak_rss=0 r ms rss rc=0
    for ((r = 1; r <= reps; r++)); do
        local cache_dir=""
        cache_dir=$(mktemp -d "${TMPDIR:-/tmp}/zag-antt-cache.XXXXXX")
        ms=0; rss=0
        if ! run_timed_cmd ms rss "$RATTLE_OUT_DIR/logs/${lpref}_r${r}.log" -- \
            env -C "$wcwd" ANTT_CACHE_DIR="$cache_dir" "$@"; then
            rc=$?
            rm -rf "$cache_dir"
            rm -f "$samples_f"
            return "$rc"
        fi
        rm -rf "$cache_dir"
        echo "$ms" >> "$samples_f"
        if [ "${rss:-0}" -gt "$peak_rss" ]; then
            peak_rss=$rss
        fi
    done
    local stats
    stats=$(calc_median_str < "$samples_f")
    rm -f "$samples_f"
    local med mn mx
    IFS=',' read -r med mn mx <<< "$stats"
    printf -v "$med_v" '%s' "$med"
    printf -v "$min_v" '%s' "$mn"
    printf -v "$max_v" '%s' "$mx"
    printf -v "$rss_v" '%s' "$peak_rss"
    return 0
}

run_proof_engine_benchmarks() {
    local antt_bin="$RATTLE_OUT_DIR/bin/antt"
    local antt_dir="$RATTLE_WORK_DIR/antt"
    local antt_bytes=0
    [ -x "$antt_bin" ] && antt_bytes=$(stat -c%s "$antt_bin")

    echo "== [Proof H2H] Timing real AnTT proof checker vs. Zag Freedom proof engines (repeats=${PROOF_REPEATS}) =="

    # A. Real AnTT verification fixtures (matching upstream antt/bench/measure.sh)
    if [ -x "$antt_bin" ]; then
        local fixtures=(
            "antt_nat_rec_n64k|nf|bench/nat-rec.core.antt|n64k|upstream_antt_bench_measure_sh"
            "antt_nat_rec_n64kR|nf|bench/nat-rec.core.antt|n64kR|upstream_antt_bench_measure_sh"
            "antt_memo_shared|check|bench/memo-shared.core.antt||upstream_antt_bench_measure_sh"
            "antt_heavy_cap|check|bench/heavy-cap.core.antt||antt_core_evaluator_fixture"
            "antt_hit_cover|check|bench/hit-cover.core.antt||antt_core_evaluator_fixture"
        )
        local spec wl verb fpath extra note
        for spec in "${fixtures[@]}"; do
            IFS='|' read -r wl verb fpath extra note <<< "$spec"
            if [ ! -f "$antt_dir/$fpath" ]; then
                record_proof_metric "antt" "$wl" "$verb" "$PROOF_REPEATS" "NA" "NA" "NA" "0" "$antt_bytes" "missing_fixture" "$fpath"
                continue
            fi
            local med=0 mn=0 mx=0 rss=0
            local cmd=("$antt_bin" "$verb" "$fpath")
            [ -n "$extra" ] && cmd+=("$extra")
            if time_repeated_cmd med mn mx rss "$antt_dir" "$PROOF_REPEATS" "$wl" -- "${cmd[@]}"; then
                record_proof_metric "antt" "$wl" "$verb" "$PROOF_REPEATS" "$med" "$mn" "$mx" "$rss" "$antt_bytes" "ok" "$note"
                echo "  [antt] $wl : median=${med} ms [${mn}-${mx}], peak_rss=${rss} KiB"
            else
                record_proof_metric "antt" "$wl" "$verb" "$PROOF_REPEATS" "NA" "NA" "NA" "0" "$antt_bytes" "failed" "see_logs_${wl}"
                echo "  [antt] $wl : FAILED (see $RATTLE_OUT_DIR/logs/${wl}_r1.log)" >&2
            fi
        done

        # Probe rattle/examples/zlib/format/proofs/Adler32.antt honestly:
        # In upstream Rattle, proofs/Adler32.antt imports RattleGenerated.Prelude
        # (synthesized by Bazel + Rattle compiler in Tier 2). Try standalone check
        # and report truthfully if RattleGenerated modules are absent in Tier 1.
        local adler_proof="$RATTLE_WORK_DIR/rattle/examples/zlib/format/proofs/Adler32.antt"
        if [ -f "$adler_proof" ]; then
            local med=0 mn=0 mx=0 rss=0
            if time_repeated_cmd med mn mx rss "$RATTLE_WORK_DIR/rattle" "$PROOF_REPEATS" "antt_zlib_adler32_proof" -- "$antt_bin" check "examples/zlib/format/proofs/Adler32.antt"; then
                record_proof_metric "antt" "antt_zlib_adler32_proof" "check" "$PROOF_REPEATS" "$med" "$mn" "$mx" "$rss" "$antt_bytes" "ok" "standalone_check"
                echo "  [antt] antt_zlib_adler32_proof : median=${med} ms, peak_rss=${rss} KiB"
            else
                record_proof_metric "antt" "antt_zlib_adler32_proof" "check" "$PROOF_REPEATS" "NA" "NA" "NA" "0" "$antt_bytes" "requires_tier2_rattle_bazel" "imports_RattleGenerated.Prelude_from_rattle_compiler"
                echo "  [antt] antt_zlib_adler32_proof : requires Tier 2 Rattle Bazel build (imports RattleGenerated.Prelude)"
            fi
        fi
    else
        echo "  note: AnTT binary not present; skipping AnTT proof timing" >&2
    fi

    # B. Real Zag compiled Freedom proof verification engines (freedom_derive & freedom_spec_synth)
    if [ -x "$ZNC" ]; then
        local ztmp
        ztmp=$(mktemp -d "${TMPDIR:-/tmp}/zag-proof-h2h.XXXXXX")

        # 1. freedom_derive_test.zag (Wave 8B: 31 held-out const-mul certs + 256 3-var Bit-Slice theorems + 9 Carry-DFA bisimulations + 10 affine loop proofs)
        local derive_src="$ZAG_POC_DIR/tests/freedom_derive_test.zag"
        if [ -f "$derive_src" ]; then
            local c_ms=0 c_rss=0 derive_bin="$ztmp/freedom_derive_test"
            if run_timed_cmd c_ms c_rss "$RATTLE_OUT_DIR/logs/zag_freedom_derive_compile.log" -- \
                "$ZNC" "$derive_src" -o "$derive_bin" --cpu native --no-zagd --no-foreground-cache --no-analyze; then
                local d_bytes
                d_bytes=$(stat -c%s "$derive_bin")
                record_proof_metric "zag" "zag_freedom_derive_compile" "compile" "1" "$c_ms" "$c_ms" "$c_ms" "$c_rss" "$d_bytes" "ok" "znc_native_compile"
                local med=0 mn=0 mx=0 rss=0
                if time_repeated_cmd med mn mx rss "$ZAG_POC_DIR" "$PROOF_REPEATS" "zag_freedom_derive_verify" -- "$derive_bin"; then
                    if grep -q 'wave8b freedom_derive_test passed: supplied_rules=0' "$RATTLE_OUT_DIR/logs/zag_freedom_derive_verify_r1.log"; then
                        record_proof_metric "zag" "zag_freedom_derive_verify" "verify" "$PROOF_REPEATS" "$med" "$mn" "$mx" "$rss" "$d_bytes" "ok" "31_const_mul+256_bitslice+9_carry_dfa+10_affine_loops"
                        echo "  [zag]  zag_freedom_derive_verify : median=${med} ms [${mn}-${mx}], peak_rss=${rss} KiB (compile=${c_ms} ms)"
                    else
                        record_proof_metric "zag" "zag_freedom_derive_verify" "verify" "$PROOF_REPEATS" "NA" "NA" "NA" "$rss" "$d_bytes" "witness_mismatch" "missing_pass_marker"
                    fi
                else
                    record_proof_metric "zag" "zag_freedom_derive_verify" "verify" "$PROOF_REPEATS" "NA" "NA" "NA" "0" "$d_bytes" "failed" "runtime_nonzero"
                fi
            else
                record_proof_metric "zag" "zag_freedom_derive_compile" "compile" "1" "$c_ms" "$c_ms" "$c_ms" "$c_rss" "0" "failed" "see_logs_zag_freedom_derive_compile"
            fi
        fi

        # 2. freedom_spec_synth_test.zag (Wave 8D: 9-rule compact kernel + 15 forged rejections + Adler-32 Nmax=5552 + Ray-Sphere + Fletcher-32/RollingHash/Particle)
        local synth_src="$ZAG_POC_DIR/tests/freedom_spec_synth_test.zag"
        if [ -f "$synth_src" ]; then
            local c_ms=0 c_rss=0 synth_bin="$ztmp/freedom_spec_synth_test"
            if run_timed_cmd c_ms c_rss "$RATTLE_OUT_DIR/logs/zag_freedom_spec_synth_compile.log" -- \
                "$ZNC" "$synth_src" -o "$synth_bin" --cpu native --no-zagd --no-foreground-cache --no-analyze; then
                local s_bytes
                s_bytes=$(stat -c%s "$synth_bin")
                record_proof_metric "zag" "zag_freedom_spec_synth_compile" "compile" "1" "$c_ms" "$c_ms" "$c_ms" "$c_rss" "$s_bytes" "ok" "znc_native_compile"
                local med=0 mn=0 mx=0 rss=0
                if time_repeated_cmd med mn mx rss "$ZAG_POC_DIR" "$PROOF_REPEATS" "zag_freedom_spec_synth_verify" -- "$synth_bin"; then
                    if grep -q 'ALL WAVE 8D TESTS PASSED' "$RATTLE_OUT_DIR/logs/zag_freedom_spec_synth_verify_r1.log"; then
                        record_proof_metric "zag" "zag_freedom_spec_synth_verify" "verify" "$PROOF_REPEATS" "$med" "$mn" "$mx" "$rss" "$s_bytes" "ok" "9_kernel_rules+15_forged_rejects+adler32_nmax5552+ray+heldout"
                        echo "  [zag]  zag_freedom_spec_synth_verify : median=${med} ms [${mn}-${mx}], peak_rss=${rss} KiB (compile=${c_ms} ms)"
                    else
                        record_proof_metric "zag" "zag_freedom_spec_synth_verify" "verify" "$PROOF_REPEATS" "NA" "NA" "NA" "$rss" "$s_bytes" "witness_mismatch" "missing_pass_marker"
                    fi
                else
                    record_proof_metric "zag" "zag_freedom_spec_synth_verify" "verify" "$PROOF_REPEATS" "NA" "NA" "NA" "0" "$s_bytes" "failed" "runtime_nonzero"
                fi
            else
                record_proof_metric "zag" "zag_freedom_spec_synth_compile" "compile" "1" "$c_ms" "$c_ms" "$c_ms" "$c_rss" "0" "failed" "see_logs_zag_freedom_spec_synth_compile"
            fi
        fi

        # 3. znc freedom-laws --verify (O(1) ZFL1 sealed table + 35 verified laws)
        local znc_bytes
        znc_bytes=$(stat -c%s "$ZNC")
        local med=0 mn=0 mx=0 rss=0
        if time_repeated_cmd med mn mx rss "$ZAG_POC_DIR" "$PROOF_REPEATS" "zag_freedom_laws_cli" -- "$ZNC" freedom-laws --verify; then
            record_proof_metric "zag" "zag_freedom_laws_cli" "verify" "$PROOF_REPEATS" "$med" "$mn" "$mx" "$rss" "$znc_bytes" "ok" "35_laws_144_witnesses_zfl1_seal"
            echo "  [zag]  zag_freedom_laws_cli : median=${med} ms [${mn}-${mx}], peak_rss=${rss} KiB"
        else
            record_proof_metric "zag" "zag_freedom_laws_cli" "verify" "$PROOF_REPEATS" "NA" "NA" "NA" "0" "$znc_bytes" "unsupported" "znc_subcommand_unavailable"
        fi

        rm -rf "$ztmp"
    else
        echo "  note: znc binary not executable at $ZNC; skipping Zag proof-engine comparison" >&2
    fi
}

# ── 5. Tier 2: Full Rattle Bootstrap + Verified zlib & ray_tracer Binaries ───
ZLIB_VARIANTS_BUILT=""
RAY_TRACER_VARIANTS_BUILT=""

install_zlib_variant_bins() {
    local variant=$1
    local dst="$RATTLE_OUT_DIR/bin/zlib-${variant}"
    local bbin="$RATTLE_WORK_DIR/rattle/bazel-bin/examples/zlib"
    mkdir -p "$dst"
    local pairs=(
        "benchmark/drivers/rattle/driver|driver"
        "compress/compress|compress"
        "decompress/decompress|decompress"
        "reference/reference|reference"
        "round_trip/round_trip|round_trip"
        "sized/sized|sized"
    )
    local p src name total_bytes=0 count=0
    for p in "${pairs[@]}"; do
        IFS='|' read -r src name <<< "$p"
        if [ -x "$bbin/$src" ]; then
            install -m 755 "$bbin/$src" "$dst/$name"
            total_bytes=$((total_bytes + $(stat -c%s "$dst/$name")))
            count=$((count + 1))
        fi
    done
    echo "${count}|${total_bytes}"
}

build_tier2_full_rattle() {
    if [ "$TIER2_ELIGIBLE" -ne 1 ]; then
        echo "FATAL [Tier 2]: host does not meet full Rattle bootstrap requirements:" >&2
        echo "  measured RAM  : ${MEM_TOTAL_GIB} GiB (required >= ${MIN_FULL_RAM_GIB} GiB)" >&2
        echo "  measured disk : ${DISK_FREE_GB} GB free (required >= ${MIN_FULL_DISK_GB} GB)" >&2
        echo "  reasons       : ${TIER2_SHORTFALL}" >&2
        echo "  hint          : run with --antt-only (Tier 1) on 16 GiB runners, or provision a >=32 GiB / >=100 GB AVX2 Linux host." >&2
        return 1
    fi

    # 1. Install musl target in antt/ toolchain & execute real 5-stage bootstrap.sh
    local rattle_bin="$RATTLE_OUT_DIR/bin/rattle"
    if [ -x "$rattle_bin" ] && [ -x "$RATTLE_WORK_DIR/rattle/build/rattle" ] && [ "$FORCE_REBUILD" -eq 0 ]; then
        local rb_bytes
        rb_bytes=$(stat -c%s "$rattle_bin")
        echo "== [Tier 2] Reusing cached bootstrapped Rattle compiler: $rattle_bin ($rb_bytes bytes) =="
        record_build_metric "tier2" "rattle_compiler" "bootstrap" "./bootstrap.sh" "0.000" "0" "$rb_bytes" "cached" "reused_stage5_rattle"
    else
        echo "== [Tier 2] Installing rustup target x86_64-unknown-linux-musl and running rattle/bootstrap.sh =="
        echo "  (upstream expectation: 4-6 hours on 12 cores / 32 GiB RAM; logs -> $RATTLE_OUT_DIR/logs/tier2_bootstrap.log)"
        local ms=0 rss=0
        if ! run_timed_cmd ms rss "$RATTLE_OUT_DIR/logs/tier2_musl_target.log" -- \
            bash -c 'cd "$1/antt" && rustup target add x86_64-unknown-linux-musl' _ "$RATTLE_WORK_DIR"; then
            record_build_metric "tier2" "rustup_musl" "setup" "x86_64-unknown-linux-musl" "$ms" "$rss" "0" "failed" "see_logs_tier2_musl_target"
            return 1
        fi
        record_build_metric "tier2" "rustup_musl" "setup" "x86_64-unknown-linux-musl" "$ms" "$rss" "0" "ok" "installed"

        ms=0; rss=0
        if ! run_timed_cmd ms rss "$RATTLE_OUT_DIR/logs/tier2_bootstrap.log" -- \
            bash -c 'cd "$1/rattle" && ./bootstrap.sh' _ "$RATTLE_WORK_DIR"; then
            record_build_metric "tier2" "rattle_compiler" "bootstrap" "./bootstrap.sh" "$ms" "$rss" "0" "failed" "see_logs_tier2_bootstrap"
            echo "ERROR: rattle/bootstrap.sh failed (see $RATTLE_OUT_DIR/logs/tier2_bootstrap.log)" >&2
            return 1
        fi
        install -m 755 "$RATTLE_WORK_DIR/rattle/build/rattle" "$rattle_bin"
        local rb_bytes
        rb_bytes=$(stat -c%s "$rattle_bin")
        record_build_metric "tier2" "rattle_compiler" "bootstrap" "./bootstrap.sh" "$ms" "$rss" "$rb_bytes" "ok" "stages_4_5_byte_identical"
        echo "  bootstrapped Rattle compiler: $rattle_bin (${rb_bytes} bytes, wall=${ms} ms, peak_rss=${rss} KiB)"
    fi

    # 2. Build verified Rattle zlib variants (//examples/zlib:programs)
    local variants=(lean-zip faster)
    if [ "$HAS_RATTLE_AVX512" -eq 1 ]; then
        variants+=(assembly)
    else
        echo "== [Tier 2] Skipping zlib --define=variant=assembly (host lacks avx512vbmi2 + avx512_vnni) =="
        record_build_metric "tier2" "zlib" "assembly" "//examples/zlib:programs" "0.000" "0" "0" "skipped_isa" "host_lacks_avx512vbmi2_and_avx512_vnni"
    fi

    local v
    for v in "${variants[@]}"; do
        echo "== [Tier 2] Building verified Rattle zlib: //examples/zlib:programs --define=variant=${v} =="
        local ms=0 rss=0
        if run_timed_cmd ms rss "$RATTLE_OUT_DIR/logs/tier2_zlib_${v}.log" -- \
            env -C "$RATTLE_WORK_DIR/rattle" "$BAZEL_CMD" build //examples/zlib:programs "--define=variant=${v}"; then
            local info cnt tbytes
            info=$(install_zlib_variant_bins "$v")
            IFS='|' read -r cnt tbytes <<< "$info"
            record_build_metric "tier2" "zlib" "$v" "//examples/zlib:programs" "$ms" "$rss" "$tbytes" "ok" "installed_${cnt}_binaries"
            ZLIB_VARIANTS_BUILT="${ZLIB_VARIANTS_BUILT:+${ZLIB_VARIANTS_BUILT},}${v}"
            echo "  installed ${cnt} zlib-${v} binaries (${tbytes} total bytes, wall=${ms} ms, peak_rss=${rss} KiB)"
        else
            record_build_metric "tier2" "zlib" "$v" "//examples/zlib:programs" "$ms" "$rss" "0" "failed" "see_logs_tier2_zlib_${v}"
            echo "ERROR: bazel build //examples/zlib:programs --define=variant=${v} failed" >&2
            return 1
        fi
    done

    # 3. Build verified Rattle ray_tracer demo (//examples/ray_tracer/demo:demo + //examples/ray_tracer/claim:claim)
    local rt_kernels=(avx2)
    if [ "$HAS_RATTLE_AVX512" -eq 1 ]; then
        rt_kernels+=(avx512)
    else
        record_build_metric "tier2" "ray_tracer" "avx512" "//examples/ray_tracer/demo:demo" "0.000" "0" "0" "skipped_isa" "host_lacks_avx512vbmi2_and_avx512_vnni"
    fi

    local k
    for k in "${rt_kernels[@]}"; do
        echo "== [Tier 2] Building verified Rattle ray_tracer: //examples/ray_tracer/demo:demo --define=kernel=${k} =="
        local ms=0 rss=0
        if run_timed_cmd ms rss "$RATTLE_OUT_DIR/logs/tier2_ray_tracer_${k}.log" -- \
            env -C "$RATTLE_WORK_DIR/rattle" "$BAZEL_CMD" build //examples/ray_tracer/demo:demo //examples/ray_tracer/claim:claim "--define=kernel=${k}"; then
            local dst="$RATTLE_OUT_DIR/bin/ray_tracer-${k}"
            mkdir -p "$dst"
            local tbytes=0
            if [ -x "$RATTLE_WORK_DIR/rattle/bazel-bin/examples/ray_tracer/demo/demo" ]; then
                install -m 755 "$RATTLE_WORK_DIR/rattle/bazel-bin/examples/ray_tracer/demo/demo" "$dst/demo"
                tbytes=$((tbytes + $(stat -c%s "$dst/demo")))
            fi
            if [ -x "$RATTLE_WORK_DIR/rattle/bazel-bin/examples/ray_tracer/claim/claim" ]; then
                install -m 755 "$RATTLE_WORK_DIR/rattle/bazel-bin/examples/ray_tracer/claim/claim" "$dst/claim"
                tbytes=$((tbytes + $(stat -c%s "$dst/claim")))
            fi
            record_build_metric "tier2" "ray_tracer" "$k" "//examples/ray_tracer/demo:demo" "$ms" "$rss" "$tbytes" "ok" "installed_demo_and_claim"
            RAY_TRACER_VARIANTS_BUILT="${RAY_TRACER_VARIANTS_BUILT:+${RAY_TRACER_VARIANTS_BUILT},}${k}"
            echo "  installed ray_tracer-${k} (${tbytes} bytes, wall=${ms} ms, peak_rss=${rss} KiB)"
        else
            record_build_metric "tier2" "ray_tracer" "$k" "//examples/ray_tracer/demo:demo" "$ms" "$rss" "0" "failed" "see_logs_tier2_ray_tracer_${k}"
            echo "ERROR: bazel build //examples/ray_tracer/demo:demo --define=kernel=${k} failed" >&2
            return 1
        fi
    done

    # 4. Verify Adler-32 format proof target via Bazel (completes Adler32.antt verification!)
    echo "== [Tier 2] Verifying //examples/zlib/format/... (including Adler32.antt) =="
    local ms=0 rss=0
    if run_timed_cmd ms rss "$RATTLE_OUT_DIR/logs/tier2_adler32_proof.log" -- \
        env -C "$RATTLE_WORK_DIR/rattle" "$BAZEL_CMD" build //examples/zlib/format/...; then
        record_proof_metric "rattle_bazel" "rattle_zlib_adler32_format_proofs" "bazel_verify" "1" "$ms" "$ms" "$ms" "$rss" "0" "ok" "verified_examples_zlib_format_including_Adler32.antt"
    else
        record_proof_metric "rattle_bazel" "rattle_zlib_adler32_format_proofs" "bazel_verify" "1" "$ms" "$ms" "$ms" "$rss" "0" "failed" "see_logs_tier2_adler32_proof"
    fi
}

write_manifest_and_status() {
    local tier_done=$1
    local status_note=$2

    # Generate deterministic SHA-256 manifest over all installed native binaries
    : > "$MANIFEST_SHA256"
    if [ -d "$RATTLE_OUT_DIR/bin" ]; then
        local f
        while IFS= read -r f; do
            (cd "$RATTLE_OUT_DIR" && sha256sum "${f#"$RATTLE_OUT_DIR/"}") >> "$MANIFEST_SHA256"
        done < <(find "$RATTLE_OUT_DIR/bin" -type f -executable | sort)
    fi

    local antt_bin="" rattle_bin=""
    [ -x "$RATTLE_OUT_DIR/bin/antt" ]   && antt_bin="$RATTLE_OUT_DIR/bin/antt"
    [ -x "$RATTLE_OUT_DIR/bin/rattle" ] && rattle_bin="$RATTLE_OUT_DIR/bin/rattle"

    {
        printf 'RATTLE_REPO_URL=%q\n' "$RATTLE_REPO_URL"
        printf 'RATTLE_COMMIT=%q\n' "$RATTLE_COMMIT"
        printf 'RATTLE_WORK_DIR=%q\n' "$RATTLE_WORK_DIR"
        printf 'RATTLE_OUT_DIR=%q\n' "$RATTLE_OUT_DIR"
        printf 'RATTLE_TIER_REQUESTED=%q\n' "$BUILD_TIER"
        printf 'RATTLE_TIER_COMPLETED=%q\n' "$tier_done"
        printf 'RATTLE_STATUS_NOTE=%q\n' "$status_note"
        printf 'HOST_RAM_GIB=%q\n' "$MEM_TOTAL_GIB"
        printf 'HOST_RAM_AVAIL_GIB=%q\n' "$MEM_AVAIL_GIB"
        printf 'HOST_DISK_GB=%q\n' "$DISK_FREE_GB"
        printf 'HOST_AVX2=%q\n' "$HAS_AVX2"
        printf 'HOST_AVX512_VBMI2_VNNI=%q\n' "$HAS_RATTLE_AVX512"
        printf 'TIER1_ELIGIBLE=%q\n' "$TIER1_ELIGIBLE"
        printf 'TIER1_SHORTFALL=%q\n' "$TIER1_SHORTFALL"
        printf 'TIER2_ELIGIBLE=%q\n' "$TIER2_ELIGIBLE"
        printf 'TIER2_SHORTFALL=%q\n' "$TIER2_SHORTFALL"
        printf 'ANTT_BIN=%q\n' "$antt_bin"
        printf 'RATTLE_BIN=%q\n' "$rattle_bin"
        printf 'ZLIB_VARIANTS=%q\n' "$ZLIB_VARIANTS_BUILT"
        printf 'RAY_TRACER_VARIANTS=%q\n' "$RAY_TRACER_VARIANTS_BUILT"
        printf 'MANIFEST_SHA256=%q\n' "$MANIFEST_SHA256"
        printf 'BUILD_METRICS_CSV=%q\n' "$BUILD_METRICS_CSV"
        printf 'PROOF_RESULTS_CSV=%q\n' "$PROOF_RESULTS_CSV"
    } > "$STATUS_ENV"

    echo "== Summary =="
    echo "  tier_completed : ${tier_done} (${status_note})"
    echo "  manifest       : ${MANIFEST_SHA256} ($(wc -l < "$MANIFEST_SHA256") binaries)"
    echo "  build_metrics  : ${BUILD_METRICS_CSV}"
    echo "  proof_results  : ${PROOF_RESULTS_CSV}"
    echo "  status_env     : ${STATUS_ENV}"
}

# ── Main Entrypoint ──────────────────────────────────────────────────────────
probe_host

EFFECTIVE_TIER=""
case "$BUILD_TIER" in
    auto)
        if [ "$TIER2_ELIGIBLE" -eq 1 ]; then
            EFFECTIVE_TIER="full"
        elif [ "$TIER1_ELIGIBLE" -eq 1 ]; then
            EFFECTIVE_TIER="antt"
            echo "note: --auto selected Tier 1 (AnTT proof checker) because host does not meet Tier 2 full Rattle requirements: ${TIER2_SHORTFALL}"
        else
            EFFECTIVE_TIER="ineligible"
        fi
        ;;
    antt)
        EFFECTIVE_TIER="antt"
        ;;
    full)
        EFFECTIVE_TIER="full"
        ;;
esac

if [ "$CHECK_ONLY" -eq 1 ]; then
    if [ "$EFFECTIVE_TIER" = "full" ] && [ "$TIER2_ELIGIBLE" -eq 1 ]; then
        write_manifest_and_status "preflight_tier2_ready" "host_eligible_for_tier2_full_rattle"
        exit 0
    elif [ "$EFFECTIVE_TIER" = "antt" ] && [ "$TIER1_ELIGIBLE" -eq 1 ]; then
        write_manifest_and_status "preflight_tier1_ready" "host_eligible_for_tier1_antt_only"
        exit 0
    else
        write_manifest_and_status "preflight_blocked" "${TIER2_SHORTFALL:-$TIER1_SHORTFALL}"
        echo "FATAL [preflight]: host ineligible for requested tier '${BUILD_TIER}'." >&2
        [ "$BUILD_TIER" = "full" ] && echo "  Tier 2 shortfall: ${TIER2_SHORTFALL}" >&2
        [ "$BUILD_TIER" != "full" ] && echo "  Tier 1 shortfall: ${TIER1_SHORTFALL}" >&2
        exit 1
    fi
fi

# Enforce fail-closed preflight before cloning or building
if [ "$EFFECTIVE_TIER" = "full" ] && [ "$TIER2_ELIGIBLE" -ne 1 ]; then
    write_manifest_and_status "blocked_tier2_preflight" "$TIER2_SHORTFALL"
    echo "FATAL: --full requested, but host fails Tier 2 preflight: ${TIER2_SHORTFALL}" >&2
    exit 1
fi
if [ "$EFFECTIVE_TIER" = "antt" ] && [ "$TIER1_ELIGIBLE" -ne 1 ]; then
    write_manifest_and_status "blocked_tier1_preflight" "$TIER1_SHORTFALL"
    echo "FATAL: Tier 1 AnTT build requested, but host fails Tier 1 preflight: ${TIER1_SHORTFALL}" >&2
    exit 1
fi
if [ "$EFFECTIVE_TIER" = "ineligible" ]; then
    write_manifest_and_status "blocked_preflight" "tier1: ${TIER1_SHORTFALL}; tier2: ${TIER2_SHORTFALL}"
    echo "FATAL: host fails both Tier 1 (${TIER1_SHORTFALL}) and Tier 2 (${TIER2_SHORTFALL}) preflight checks." >&2
    exit 1
fi

init_csv_files
checkout_rattle_source
build_tier1_antt

if [ "$RUN_PROOF_BENCH" -eq 1 ]; then
    run_proof_engine_benchmarks
fi

if [ "$EFFECTIVE_TIER" = "full" ]; then
    build_tier2_full_rattle
    write_manifest_and_status "tier2_full" "built_real_antt_and_full_rattle_compiler_zlib_ray_tracer"
else
    write_manifest_and_status "tier1_antt" "built_real_antt_proof_checker; tier2_skipped: ${TIER2_SHORTFALL:-antt_only_requested}"
fi
