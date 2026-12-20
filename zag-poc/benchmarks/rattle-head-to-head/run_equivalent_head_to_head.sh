#!/usr/bin/env bash
# run_equivalent_head_to_head.sh — Wave 10C Equivalent-Workload Head-to-Head Benchmark Runner
#
# Compares Zag (--no-freedom vs. Freedom-ON), C++ (g++ -O0 vs. -O3), and real
# source-built Anthropic Rattle / AnTT binaries on 100% equivalent workloads:
#   1. adler32_roundtrip (RFC 1950 Adler-32 + RFC 1951 Stored-Block Round-Trip)
#   2. ray_tracer        (Bit-exact Q16.16 128x128 3D Ray-Sphere + AABB Scene Tracer)
#   3. equiv_verify      (6 Identical Algebraic / Bit-Vector / Bounds Proof Obligations)
#
# Scientific & Anti-Inflation Rules (strictly enforced):
#   - Every executed implementation MUST match the exact golden stdout witness
#     and agree byte-for-byte with every other executed implementation. Any
#     checksum or digest mismatch aborts the run non-zero.
#   - Verification time, optimization overhead, compilation latency/RSS, and
#     executable runtime are measured and reported independently.
#   - If Rattle/AnTT binaries are not built on this host, Rattle rows are marked
#     explicitly as UNMEASURED — never fabricated and never filled with README
#     targets. No head-to-head victory is claimed unless both binaries execute on
#     the same host.

set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(cd "$SCRIPT_DIR/../.." && pwd)
WORKLOAD_ROOT="$SCRIPT_DIR/equivalent_workloads"

OUT_MD="/tmp/zag_equiv_h2h_report.md"
OUT_TSV=""
REQUIRE_COMPARISON=0
ZNC_BIN="${ZNC:-}"
RATTLE_BIN_DIR="${RATTLE_BIN_DIR:-}"
RATTLE_SOURCE_DIR="${RATTLE_SOURCE_DIR:-}"
RUNS="${RUNS:-5}"
ADLER_ITERS="${ADLER_ITERS:-64}"
RAY_FRAMES="${RAY_FRAMES:-16}"
VERIFY_ITERS="${VERIFY_ITERS:-5}"

usage() {
    cat <<'EOF' >&2
Usage: run_equivalent_head_to_head.sh [options]
  --out <path>               Markdown report output path (default: /tmp/zag_equiv_h2h_report.md)
  --tsv <path>               TSV summary output path (default: <out without .md>.tsv)
  --require-comparison       Exit nonzero unless all Zag/Rattle runtime rows are measured
  --znc <path>               Path to Zag native compiler znc (auto-detected if omitted)
  --rattle-bin-dir <path>    Directory containing real source-built Rattle/AnTT binaries
  --rattle-source-dir <path> Path to checked-out anthropics/rattle source tree (for antt/lib)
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
        --require-comparison) REQUIRE_COMPARISON=1; shift ;;
        --znc) [ "$#" -ge 2 ] || usage; ZNC_BIN="$2"; shift 2 ;;
        --rattle-bin-dir) [ "$#" -ge 2 ] || usage; RATTLE_BIN_DIR="$2"; shift 2 ;;
        --rattle-source-dir) [ "$#" -ge 2 ] || usage; RATTLE_SOURCE_DIR="$2"; shift 2 ;;
        --runs) [ "$#" -ge 2 ] || usage; RUNS="$2"; shift 2 ;;
        --adler-iters) [ "$#" -ge 2 ] || usage; ADLER_ITERS="$2"; shift 2 ;;
        --ray-frames) [ "$#" -ge 2 ] || usage; RAY_FRAMES="$2"; shift 2 ;;
        --verify-iters) [ "$#" -ge 2 ] || usage; VERIFY_ITERS="$2"; shift 2 ;;
        -h|--help) usage ;;
        *) echo "error: unknown option: $1" >&2; usage ;;
    esac
done

for num_var in RUNS ADLER_ITERS RAY_FRAMES VERIFY_ITERS; do
    val="${!num_var}"
    case "$val" in
        ''|*[!0-9]*) echo "error: $num_var must be a positive integer (got '$val')" >&2; exit 2 ;;
    esac
    if [ "$val" -lt 1 ]; then
        echo "error: $num_var must be >= 1" >&2
        exit 2
    fi
done

if [ -z "$OUT_TSV" ]; then
    case "$OUT_MD" in
        *.md) OUT_TSV="${OUT_MD%.md}.tsv" ;;
        *)    OUT_TSV="${OUT_MD}.tsv" ;;
    esac
fi

mkdir -p "$(dirname "$OUT_MD")" "$(dirname "$OUT_TSV")"

TMPDIR_WORK=$(mktemp -d /tmp/zag_equiv_h2h.XXXXXX)
trap 'rm -rf "$TMPDIR_WORK"' EXIT HUP INT TERM

# ── Tool discovery ────────────────────────────────────────────────────────────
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

HAS_GNU_TIME=0
if [ -x /usr/bin/time ]; then
    if /usr/bin/time -v true >/dev/null 2>&1; then
        HAS_GNU_TIME=1
    fi
fi

# Discover Rattle/AnTT binaries only if actually built from source.
if [ -z "$RATTLE_SOURCE_DIR" ]; then
    for cand in "$SCRIPT_DIR/rattle-src" "$REPO_ROOT/.rattle-src" "/tmp/rattle-src"; do
        if [ -d "$cand/antt" ]; then
            RATTLE_SOURCE_DIR="$cand"
            break
        fi
    done
fi

ANTT_BIN=""
RATTLE_BIN=""
for d in "$RATTLE_BIN_DIR" \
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

UNMEASURED_RATTLE_MSG="UNMEASURED (matching Rattle workload executable unavailable; supply --rattle-bin-dir with equivalent workload binaries)"

# ── Timing & Measurement Helpers ──────────────────────────────────────────────
now_ns() {
    date +%s%N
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

# median_from_file <file_with_numbers>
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

# Cross-implementation golden witness registry
declare -A GOLDEN_VERIFY_LINE
declare -A GOLDEN_BENCH_LINE

GOLDEN_VERIFY_LINE[adler32_roundtrip]="WORKLOAD=adler32_roundtrip MODE=verify OBLIGATIONS=4/4 VERIFIED=1"
GOLDEN_VERIFY_LINE[ray_tracer]="WORKLOAD=ray_tracer MODE=verify OBLIGATIONS=4/4 VERIFIED=1"
GOLDEN_VERIFY_LINE[equiv_verify]="WORKLOAD=equiv_verify OBLIGATIONS=6/6 VERIFIED=1 DIGEST=31920043327567"

# Known exact golden lines for canonical default iteration counts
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
            # Pin first executed implementation's witness as cross-language reference
            GOLDEN_BENCH_LINE[$workload]="$actual"
        elif [ "$actual" != "$expected" ]; then
            echo "FATAL: GOLDEN CHECKSUM MISMATCH for $workload ($impl)" >&2
            echo "  expected: $expected" >&2
            echo "  actual:   $actual" >&2
            exit 1
        fi
    fi
}

# TSV header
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

    record_row "$workload" "$impl" "MEASURED" "$c_cold" "$c_warm" "$c_rss" "$bin_bytes" \
               "$med_v_ms" "$max_v_rss" "$med_b_ms" "$max_b_rss" "$tput" "$b_witness"
}

# Store Freedom-ON vs --no-freedom diff records
DIFF_SUMMARY="$TMPDIR_WORK/freedom_diff.txt"
: > "$DIFF_SUMMARY"

# ── Execute All 3 Equivalent Workloads ────────────────────────────────────────
WORKLOADS=(adler32_roundtrip ray_tracer equiv_verify)

for wl in "${WORKLOADS[@]}"; do
    wl_dir="$WORKLOAD_ROOT/$wl"
    zag_src="$wl_dir/${wl}.zag"
    cpp_src="$wl_dir/${wl}.cpp"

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
        if [ "$LAST_RC" -ne 0 ]; then
            echo "WARN: znc --no-freedom failed for $wl (rc=$LAST_RC); recording FAILED_COMPILE" >&2
            record_row "$wl" "zag_no_freedom" "FAILED_COMPILE" "$LAST_MS" "N/A" "$LAST_RSS_KB" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "compile_rc=$LAST_RC"
        else
            nf_cold_ms="$LAST_MS"
            nf_rss="$LAST_RSS_KB"
            # Incremental / warm compile pass
            measure_cmd "$c_out" "$c_err" "$ZNC_BIN" "$zag_src" -o "$bin_nofree" --no-freedom --no-zagd --no-analyze
            if [ "$LAST_RC" -ne 0 ] || [ ! -x "$bin_nofree" ]; then
                echo "WARN: zag_no_freedom warm compile failed for $wl (rc=$LAST_RC); rejecting retained output" >&2
                cat "$c_err" >&2 || true
                cp "$c_err" "${OUT_TSV}.$wl.zag_no_freedom.warm.stderr"
                record_row "$wl" "zag_no_freedom" "FAILED_WARM_COMPILE" "$nf_cold_ms" "N/A" "$nf_rss" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "warm_rc=$LAST_RC"
            else
                nf_warm_ms="$LAST_MS"
                run_binary_measurements "$wl" "zag_no_freedom" "$bin_nofree" "$nf_cold_ms" "$nf_warm_ms" "$nf_rss"
                nf_ok=1
            fi
        fi

        # Cold compile (Freedom-ON, default)
        measure_cmd "$c_out" "$c_err" "$ZNC_BIN" "$zag_src" -o "$bin_free" --no-zagd --no-analyze --no-foreground-cache
        if [ "$LAST_RC" -ne 0 ]; then
            echo "WARN: znc Freedom-ON failed for $wl (rc=$LAST_RC); recording FAILED_COMPILE" >&2
            record_row "$wl" "zag_freedom_on" "FAILED_COMPILE" "$LAST_MS" "N/A" "$LAST_RSS_KB" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "compile_rc=$LAST_RC"
        else
            fr_cold_ms="$LAST_MS"
            fr_rss="$LAST_RSS_KB"
            measure_cmd "$c_out" "$c_err" "$ZNC_BIN" "$zag_src" -o "$bin_free" --no-zagd --no-analyze
            if [ "$LAST_RC" -ne 0 ] || [ ! -x "$bin_free" ]; then
                echo "WARN: zag_freedom_on warm compile failed for $wl (rc=$LAST_RC); rejecting retained output" >&2
                cat "$c_err" >&2 || true
                cp "$c_err" "${OUT_TSV}.$wl.zag_freedom_on.warm.stderr"
                record_row "$wl" "zag_freedom_on" "FAILED_WARM_COMPILE" "$fr_cold_ms" "N/A" "$fr_rss" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "warm_rc=$LAST_RC"
            else
                fr_warm_ms="$LAST_MS"
                run_binary_measurements "$wl" "zag_freedom_on" "$bin_free" "$fr_cold_ms" "$fr_warm_ms" "$fr_rss"
                fr_ok=1
            fi
        fi

        if [ "$nf_ok" -eq 1 ] && [ "$fr_ok" -eq 1 ]; then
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
        done
    else
        record_row "$wl" "cpp_O0" "UNMEASURED (g++ not installed)" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A"
        record_row "$wl" "cpp_O3" "UNMEASURED (g++ not installed)" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A"
    fi

    # 3. Rattle / AnTT Real Source Build Integration (strictly fail-closed)
    rattle_exec=""
    if [ -n "$RATTLE_BIN_DIR" ] && [ -x "$RATTLE_BIN_DIR/${wl}_rattle" ]; then
        rattle_exec="$RATTLE_BIN_DIR/${wl}_rattle"
    fi

    if [ -n "$rattle_exec" ]; then
        run_binary_measurements "$wl" "rattle_source_build" "$rattle_exec" "N/A" "N/A" "N/A"
    else
        # Check whether Tier 1 AnTT proof checker is available for adler32_roundtrip.antt
        if [ "$wl" = "adler32_roundtrip" ] && [ -n "$ANTT_BIN" ] && [ -n "$RATTLE_SOURCE_DIR" ] && [ -d "$RATTLE_SOURCE_DIR/antt/lib" ]; then
            antt_proj="$TMPDIR_WORK/antt_adler32"
            mkdir -p "$antt_proj/src"
            cp "$wl_dir/adler32_roundtrip.antt" "$antt_proj/src/Lib.antt"
            cat > "$antt_proj/antt-project.json" <<JSONEOF
{
  "name": "zag_equiv_adler32",
  "edition": "1",
  "src": "src",
  "native-extensions": ["nat"],
  "mounts": {
    "std": "$RATTLE_SOURCE_DIR/antt/lib",
    "native": "$RATTLE_SOURCE_DIR/antt/lib/native"
  }
}
JSONEOF
            a_out="$TMPDIR_WORK/antt_adler32.out"
            a_err="$TMPDIR_WORK/antt_adler32.err"
            measure_cmd "$a_out" "$a_err" "$ANTT_BIN" check --no-cache "$antt_proj/src"
            if [ "$LAST_RC" -eq 0 ]; then
                record_row "$wl" "rattle_antt_verify" "MEASURED (Tier 1 AnTT proof check only; Tier 2 Rattle runtime binary not built)" \
                           "N/A" "N/A" "N/A" "N/A" "$LAST_MS" "$LAST_RSS_KB" "N/A" "N/A" "N/A" "antt_check=accepted"
            else
                # Fail-closed: report adapter/syntax rejection openly instead of faking a pass.
                record_row "$wl" "rattle_antt_verify" "FAILED_ADAPTER (antt exited $LAST_RC; see stderr log; verify syntax against pinned commit 3237c149)" \
                           "N/A" "N/A" "N/A" "N/A" "$LAST_MS" "$LAST_RSS_KB" "N/A" "N/A" "N/A" "antt_rc=$LAST_RC"
            fi
            record_row "$wl" "rattle_source_build" "$UNMEASURED_RATTLE_MSG" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A"
        else
            record_row "$wl" "rattle_source_build" "$UNMEASURED_RATTLE_MSG" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A" "N/A"
        fi
    fi
done

cp "$TSV_TMP" "$OUT_TSV"

# Only actual matched runtime rows count. AnTT proof checks and tool detection
# are not equivalent runtime measurements; warm failures never qualify.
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
    echo "# Wave 10C Equivalent-Workload Head-to-Head Benchmark Report"
    echo ""
    echo "- **Timestamp (UTC)**: \`$TIMESTAMP_UTC\`"
    echo "- **Kernel / Arch**: \`$KERNEL_INFO\`"
    echo "- **CPU**: \`$CPU_MODEL\` (\`$CPU_COUNT\` logical cores)"
    echo "- **Repetitions (\`RUNS\`)**: \`$RUNS\` (median wall-clock ms; peak RSS via \`/usr/bin/time -v\` when available)"
    echo "- **Workload Parameters**: \`adler32_roundtrip --bench $ADLER_ITERS\`, \`ray_tracer --bench $RAY_FRAMES\`, \`equiv_verify --bench $VERIFY_ITERS\`"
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
    echo "## Head-to-Head Verdict Policy (No Fabrication)"
    echo ""
    if [ "$COMPARISON_COMPLETE" -eq 1 ]; then
        echo "**MATCHED RUNTIME ROWS COMPLETE.** All three workloads have witnessed Zag and Rattle runtime measurements. Compilation and proof axes remain separate; no overall victory is implied."
    else
        echo "**NO COMPLETE HEAD-TO-HEAD COMPARISON.** Smoke report only: one or more matching runtime rows failed or are UNMEASURED. Tool detection and proof-only rows do not count."
    fi
    echo ""
    echo "Raw TSV data saved to \`$OUT_TSV\`."
} > "$OUT_MD"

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
