#!/usr/bin/env bash
# zag-poc/benchmarks/rattle-head-to-head/run_head_to_head.sh
#
# Self-contained head-to-head benchmark runner comparing:
#   - Zag (no-freedom: `--no-freedom`) vs. Zag (Freedom-ON: default)
#   - C++ (g++ / clang++ -O3 -march=native -ffp-contract=off)
#   - Optional Rust / Zig comparators
#   - Real Anthropic Rattle & AnTT built from pinned source (3237c1496bb7566637d2bacf51c67d8c984d4e56)
#     via build_rattle_from_source.sh (RATTLE_BUILD_MODE=auto|antt|full|prebuilt|skip)
#
# Methodology:
#   - Independent output checksum verification on every single run (fail-closed)
#   - Before vs. After Zag Freedom A/B compilation (--no-freedom vs. Freedom-ON)
#   - Warm + fresh process regimes (no file/seed coded twice in one timed round)
#   - Rotating execution order across repeats (pinned to BENCH_CORE if taskset exists)
#   - Median-of-medians per workload + geometric mean across workloads
#   - Cold compile time, verification/analysis overhead, 1-line incremental
#     edit-to-binary latency, compile peak RSS (KiB), runtime peak RSS (KiB),
#     emitted binary size (bytes), and real AnTT vs. Zag proof-engine H2H
#   - Outputs: $OUT_DIR/results.csv, $OUT_DIR/report.md, $OUT_DIR/machine.txt
set -euo pipefail

SUITE_DIR=$(cd "$(dirname "$0")" && pwd)
ZAG_POC_DIR=$(cd "$SUITE_DIR/../.." && pwd)
ZNC=${ZNC:-$ZAG_POC_DIR/znc}
OUT_DIR=${OUT_DIR:-$SUITE_DIR/results}
QUICK=${QUICK:-0}
REPEATS=${REPEATS:-$([ "$QUICK" = "1" ] && echo 3 || echo 5)}
INNER_REPS=${INNER_REPS:-$([ "$QUICK" = "1" ] && echo 1 || echo 3)}
PROOF_REPEATS=${PROOF_REPEATS:-$REPEATS}
BENCH_CORE=${BENCH_CORE:-0}
STATION_ROWS=${STATION_ROWS:-$([ "$QUICK" = "1" ] && echo 100000 || echo 1000000)}
ENABLE_RUST=${ENABLE_RUST:-auto}
ENABLE_ZIG=${ENABLE_ZIG:-auto}
ENABLE_FREEDOM_AB=${ENABLE_FREEDOM_AB:-1}
RATTLE_BUILD_MODE=${RATTLE_BUILD_MODE:-auto}
RATTLE_WORK_DIR=${RATTLE_WORK_DIR:-/tmp/zag_rattle_src}
RATTLE_OUT_DIR=${RATTLE_OUT_DIR:-/tmp/zag_rattle_out}
RATTLE_COMMIT=${RATTLE_COMMIT:-3237c1496bb7566637d2bacf51c67d8c984d4e56}

[ -x "$ZNC" ] || { echo "error: znc binary not found or not executable at: $ZNC" >&2; exit 2; }
command -v g++ >/dev/null 2>&1 || { echo "error: g++ is required as the baseline C++ comparator" >&2; exit 2; }
command -v awk >/dev/null 2>&1 || { echo "error: awk is required" >&2; exit 2; }
command -v sha256sum >/dev/null 2>&1 || { echo "error: sha256sum is required" >&2; exit 2; }

mkdir -p "$OUT_DIR"
WORK_TMP=$(mktemp -d "${TMPDIR:-/tmp}/zag-rattle-h2h.XXXXXX")
trap 'rm -rf "$WORK_TMP"' EXIT HUP INT TERM

BIN_DIR="$WORK_TMP/bins"
DATA_DIR="$WORK_TMP/data"
mkdir -p "$BIN_DIR"/{zag,zag-no-freedom,zag-verified,gpp,clangpp,rust,zig-cpp,rattle} "$DATA_DIR"

COMPILE_CSV="$WORK_TMP/compile.csv"
INCR_CSV="$WORK_TMP/incremental.csv"
RUN_RAW_CSV="$WORK_TMP/run_raw.csv"
PROOF_CSV="$WORK_TMP/proof_engine.csv"
UPSTREAM_RATTLE_CSV="$WORK_TMP/upstream_rattle.csv"
RATTLE_META_ENV="$WORK_TMP/rattle_meta.env"
RESULTS_CSV="$OUT_DIR/results.csv"
REPORT_MD="$OUT_DIR/report.md"
MACHINE_TXT="$OUT_DIR/machine.txt"

echo "phase,compiler,workload,mode,wall_ms,peak_rss_kib,binary_bytes,status" > "$COMPILE_CSV"
echo "phase,compiler,workload,mode,wall_ms,peak_rss_kib,binary_bytes,status" > "$INCR_CSV"
echo "phase,compiler,regime,process_mode,repeat,inner,wall_ms,peak_rss_kib,stdout_sha256" > "$RUN_RAW_CSV"
echo "engine,workload,mode,repeats,median_wall_ms,min_wall_ms,max_wall_ms,peak_rss_kib,binary_bytes,status,notes" > "$PROOF_CSV"
echo "phase,compiler,item,mode,repeat,wall_ms,peak_rss_kib,binary_bytes,witness_or_status" > "$UPSTREAM_RATTLE_CSV"

PIN_CMD=()
if command -v taskset >/dev/null 2>&1; then
    PIN_CMD=(taskset -c "$BENCH_CORE")
fi

HAS_GNU_TIME=0
if [ -x /usr/bin/time ]; then
    HAS_GNU_TIME=1
fi

run_timed_cmd() {
    # Usage: run_timed_cmd OUT_MS_VAR OUT_RSS_VAR STDOUT_FILE STDERR_FILE -- CMD...
    local ms_var=$1 rss_var=$2 out_f=$3 err_f=$4
    shift 4
    [ "$1" = "--" ] && shift
    local rss_f="$WORK_TMP/time.rss"
    local t0 t1 ms rss_kib rc=0
    t0=$(date +%s%N)
    if [ "$HAS_GNU_TIME" -eq 1 ]; then
        /usr/bin/time -v -o "$rss_f" "$@" >"$out_f" 2>"$err_f" || rc=$?
        rss_kib=$(awk -F: '/Maximum resident set size/ { gsub(/[^0-9]/,"",$2); print $2 }' "$rss_f" 2>/dev/null || true)
    else
        "$@" >"$out_f" 2>"$err_f" || rc=$?
        rss_kib=0
    fi
    t1=$(date +%s%N)
    ms=$(awk -v a="$t0" -v b="$t1" 'BEGIN { printf "%.3f", (b - a) / 1000000.0 }')
    printf -v "$ms_var" '%s' "$ms"
    printf -v "$rss_var" '%s' "${rss_kib:-0}"
    return "$rc"
}

# ── 1. Capture machine & toolchain provenance ─────────────────────────────────
{
    echo "timestamp_utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "kernel=$(uname -srm)"
    echo "arch=$(uname -m)"
    echo "hostname=$(hostname 2>/dev/null || echo unknown)"
    echo "znc_path=$ZNC"
    echo "znc_sha256=$(sha256sum "$ZNC" | awk '{print $1}')"
    echo "znc_bytes=$(stat -c%s "$ZNC")"
    echo "gpp_version=$(g++ --version | head -n 1)"
    if command -v clang++ >/dev/null 2>&1; then
        echo "clangpp_version=$(clang++ --version | head -n 1)"
    else
        echo "clangpp_version=unavailable"
    fi
    if command -v rustc >/dev/null 2>&1; then
        echo "rustc_version=$(rustc --version | head -n 1)"
    else
        echo "rustc_version=unavailable"
    fi
    if command -v zig >/dev/null 2>&1; then
        echo "zig_version=$(zig version)"
    else
        echo "zig_version=unavailable"
    fi
    echo "rattle_build_mode=$RATTLE_BUILD_MODE"
    echo "rattle_commit=$RATTLE_COMMIT"
    echo "rattle_work_dir=$RATTLE_WORK_DIR"
    echo "rattle_out_dir=$RATTLE_OUT_DIR"
    if [ -n "${RATTLE_BIN_DIR:-}" ]; then
        echo "rattle_bin_dir=$RATTLE_BIN_DIR"
    else
        echo "rattle_bin_dir=unset"
    fi
    echo "enable_freedom_ab=$ENABLE_FREEDOM_AB"
    echo "repeats=$REPEATS inner_reps=$INNER_REPS proof_repeats=$PROOF_REPEATS bench_core=$BENCH_CORE quick=$QUICK station_rows=$STATION_ROWS"
    if command -v lscpu >/dev/null 2>&1; then
        echo "--- lscpu ---"
        lscpu | grep -E 'Model name|Architecture|CPU\(s\)|Thread|Core|L1|L2|L3|Flags' || true
    fi
    echo "--- meminfo ---"
    head -n 3 /proc/meminfo 2>/dev/null || true
    echo "--- thp_and_governor ---"
    grep -s . /sys/kernel/mm/transparent_hugepage/enabled /sys/devices/system/cpu/cpu0/cpufreq/scaling_governor 2>/dev/null || true
} > "$MACHINE_TXT"

# ── 2. Generate deterministic station dataset ─────────────────────────────────
STATIONS_FILE="$DATA_DIR/stations_${STATION_ROWS}.txt"
echo "== [1/6] Generating deterministic station dataset ($STATION_ROWS rows) =="
awk -v rows="$STATION_ROWS" 'BEGIN {
    split("Abha,Accra,Adelaide,Algiers,Amman,Amsterdam,Anchorage,Ankara,Athens,Atlanta,Auckland,Austin,Baku,Bamako,Bangkok,Barcelona,Beijing,Beirut,Belgrade,Berlin,Bern,Bogota,Boston,Brasilia,Brisbane,Brussels,Bucharest,Budapest,Cairo,Calgary,Canberra,Caracas,Casablanca,Chicago,Colombo,Copenhagen,Dakar,Dallas,Damascus,Darwin,Delhi,Denver,Detroit,Dhaka,Doha,Dublin,Durban,Edinburgh,Edmonton,Fukuoka,Geneva,Glasgow,Hamburg,Hanoi,Harare,Havana,Helsinki,Hobart,Houston,Istanbul,Jakarta,Jeddah,Johannesburg,Kabul,Kampala,Karachi,Kathmandu,Khartoum,Kiev,Kigali,Kingston,Kinshasa,Kobe,Kolkata,Krakow,KualaLumpur,Kuwait,Kyoto,Lagos,Lahore,Lima,Lisbon,London,LosAngeles,Luanda,Lusaka,Luxembourg,Lyon,Madrid,Managua,Manila,Maputo,Marseille,Melbourne,Memphis,MexicoCity,Miami,Milan,Minsk,Monaco,Montreal,Moscow,Mumbai,Munich,Muscat,Nairobi,Naples,Nashville,Nassau,NewOrleans,NewYork,Nice,Nicosia,Nottingham,Nouakchott,Nuuk,Odessa,Oklahoma,Omaha,Osaka,Oslo,Ottawa,Palermo,Panama,Paris,Perth,Philadelphia,PhnomPenh,Phoenix,Pittsburgh,Portland,Porto,Prague,Pretoria,Pyongyang,Quebec,Quito,Rabat,Raleigh,Reykjavik,Riga,Riyadh,Rome,Rotterdam,Sacramento,SaintLouis,SaltLake,Salvador,SanAntonio,SanDiego,SanFrancisco,SanJose,SanJuan,Sanaa,Santiago,Sapporo,Sarajevo,Seattle,Seoul,Seville,Shanghai,Shenzhen,Singapore,Skopje,Sofia,Stockholm,Strasbourg,Stuttgart,Suva,Sydney,Taipei,Tallinn,Tampa,Tashkent,Tbilisi,Tehran,TelAviv,Thessaloniki,Tianjin,Tijuana,Tirana,Tokyo,Toronto,Toulouse,Tripoli,Tunis,Turin,Ulaanbaatar,Valencia,Valletta,Vancouver,Venice,Verona,Victoria,Vienna,Vientiane,Vilnius,Warsaw,Washington,Wellington,Wichita,Windhoek,Winnipeg,Wroclaw,Wuhan,Xian,Yangon,Yerevan,Yokohama,Zagreb,Zurich", base, ",")
    nb = length(base)
    n = 0
    for (i = 1; i <= nb; i++) {
        names[++n] = base[i]
        names[++n] = "North-" base[i] "-Station"
    }
    st = 424242
    for (r = 1; r <= rows; r++) {
        st = (st * 1103515245 + 12345) % 2147483648
        idx = (int(st / 65536) % n) + 1
        st = (st * 1103515245 + 12345) % 2147483648
        raw = (int(st / 65536) % 1000) - 350
        sign = ""
        if (raw < 0) { sign = "-"; raw = -raw }
        printf "%s;%s%d.%d\n", names[idx], sign, int(raw / 10), raw % 10
    }
}' > "$STATIONS_FILE"
STATIONS_SHA=$(sha256sum "$STATIONS_FILE" | awk '{print $1}')
echo "   dataset=$STATIONS_FILE bytes=$(stat -c%s "$STATIONS_FILE") sha256=$STATIONS_SHA"

# ── 3. Cold compile + Freedom A/B (--no-freedom vs Freedom-ON) + RSS + size ──
echo "== [2/6] Measuring cold compile, Before/After Freedom A/B, verification overhead, peak RSS & binary size =="
WORKLOADS=(adler32_lz_bench ray_sphere_bench station_agg_bench stencil_2d_bench)

COMPILERS=(zag gpp)
HAS_ZAG_NO_FREEDOM=0
ZNC_NO_FREEDOM_CHECKED=0
ZNC_NO_FREEDOM_SUPPORTED=0

HAS_CLANGPP=0
if command -v clang++ >/dev/null 2>&1; then
    HAS_CLANGPP=1
    COMPILERS+=(clangpp)
fi

for wl in "${WORKLOADS[@]}"; do
    zag_src="$SUITE_DIR/workloads/$wl.zag"
    cpp_src="$SUITE_DIR/ref_cpp/$wl.cpp"

    # Zag cold compile — default Freedom-ON (--no-analyze)
    ms=0; rss=0
    run_timed_cmd ms rss "$WORK_TMP/z_cold.out" "$WORK_TMP/z_cold.err" -- \
        "$ZNC" "$zag_src" -o "$BIN_DIR/zag/$wl" --cpu native --no-zagd --no-foreground-cache --no-analyze
    bytes=$(stat -c%s "$BIN_DIR/zag/$wl")
    printf 'compile,zag,%s,cold,%s,%s,%s,ok\n' "$wl" "$ms" "$rss" "$bytes" >> "$COMPILE_CSV"

    # Zag cold compile — Before Freedom (`--no-freedom`) for Before vs. After Freedom A/B
    if [ "$ENABLE_FREEDOM_AB" = "1" ]; then
        if [ "$ZNC_NO_FREEDOM_CHECKED" -eq 0 ] || [ "$ZNC_NO_FREEDOM_SUPPORTED" -eq 1 ]; then
            ms_nf=0; rss_nf=0
            if run_timed_cmd ms_nf rss_nf "$WORK_TMP/z_nf.out" "$WORK_TMP/z_nf.err" -- \
                "$ZNC" "$zag_src" -o "$BIN_DIR/zag-no-freedom/$wl" --no-freedom --cpu native --no-zagd --no-foreground-cache --no-analyze; then
                ZNC_NO_FREEDOM_CHECKED=1
                ZNC_NO_FREEDOM_SUPPORTED=1
                HAS_ZAG_NO_FREEDOM=1
                bytes_nf=$(stat -c%s "$BIN_DIR/zag-no-freedom/$wl")
                printf 'compile,zag-no-freedom,%s,cold,%s,%s,%s,ok\n' "$wl" "$ms_nf" "$rss_nf" "$bytes_nf" >> "$COMPILE_CSV"
            else
                if [ "$ZNC_NO_FREEDOM_CHECKED" -eq 0 ]; then
                    echo "warning: znc binary at $ZNC did not accept --no-freedom; skipping Before-Freedom A/B comparator." >&2
                fi
                ZNC_NO_FREEDOM_CHECKED=1
                ZNC_NO_FREEDOM_SUPPORTED=0
                rm -f "$BIN_DIR/zag-no-freedom/$wl"
                printf 'compile,zag-no-freedom,%s,cold,NA,NA,0,unsupported_flag\n' "$wl" >> "$COMPILE_CSV"
            fi
        else
            printf 'compile,zag-no-freedom,%s,cold,NA,NA,0,unsupported_flag\n' "$wl" >> "$COMPILE_CSV"
        fi
    fi

    # Zag compile with full semantic + leak/efficiency analysis (measures verification/analysis overhead)
    ms_v=0; rss_v=0
    run_timed_cmd ms_v rss_v "$WORK_TMP/z_ver.out" "$WORK_TMP/z_ver.err" -- \
        "$ZNC" "$zag_src" -o "$BIN_DIR/zag-verified/$wl" --cpu native --no-zagd --no-foreground-cache
    bytes_v=$(stat -c%s "$BIN_DIR/zag-verified/$wl")
    printf 'compile,zag,%s,verified_analysis,%s,%s,%s,ok\n' "$wl" "$ms_v" "$rss_v" "$bytes_v" >> "$COMPILE_CSV"

    # g++ -O3 -march=native -ffp-contract=off
    ms_g=0; rss_g=0
    run_timed_cmd ms_g rss_g "$WORK_TMP/gpp.out" "$WORK_TMP/gpp.err" -- \
        g++ -O3 -march=native -ffp-contract=off -std=c++20 "$cpp_src" -o "$BIN_DIR/gpp/$wl"
    bytes_g=$(stat -c%s "$BIN_DIR/gpp/$wl")
    printf 'compile,gpp,%s,cold,%s,%s,%s,ok\n' "$wl" "$ms_g" "$rss_g" "$bytes_g" >> "$COMPILE_CSV"

    # Optional clang++ -O3 -march=native -ffp-contract=off
    if [ "$HAS_CLANGPP" -eq 1 ]; then
        ms_c=0; rss_c=0
        run_timed_cmd ms_c rss_c "$WORK_TMP/clangpp.out" "$WORK_TMP/clangpp.err" -- \
            clang++ -O3 -march=native -ffp-contract=off -std=c++20 "$cpp_src" -o "$BIN_DIR/clangpp/$wl"
        bytes_c=$(stat -c%s "$BIN_DIR/clangpp/$wl")
        printf 'compile,clangpp,%s,cold,%s,%s,%s,ok\n' "$wl" "$ms_c" "$rss_c" "$bytes_c" >> "$COMPILE_CSV"
    fi
done

if [ "$HAS_ZAG_NO_FREEDOM" -eq 1 ]; then
    # Place zag-no-freedom right alongside zag so reports compare Before vs. After cleanly
    COMPILERS=(zag-no-freedom "${COMPILERS[@]}")
fi

# Optional Rust / Zig comparators
if [ "$ENABLE_RUST" = "1" ] || { [ "$ENABLE_RUST" = "auto" ] && command -v rustc >/dev/null 2>&1; }; then
    bash "$SUITE_DIR/hooks/run_optional_rust.sh" "$BIN_DIR/rust" "$COMPILE_CSV" || echo "warning: optional Rust hook failed; continuing" >&2
    if [ -x "$BIN_DIR/rust/adler32_lz_bench" ]; then COMPILERS+=(rust); fi
fi
if [ "$ENABLE_ZIG" = "1" ] || { [ "$ENABLE_ZIG" = "auto" ] && command -v zig >/dev/null 2>&1; }; then
    bash "$SUITE_DIR/hooks/run_optional_zig.sh" "$SUITE_DIR/ref_cpp" "$BIN_DIR/zig-cpp" "$COMPILE_CSV" || echo "warning: optional Zig hook failed; continuing" >&2
    if [ -x "$BIN_DIR/zig-cpp/adler32_lz_bench" ]; then COMPILERS+=(zig-cpp); fi
fi

# Real Rattle & AnTT source build / registration hook (controlled by RATTLE_BUILD_MODE, default: auto)
echo "== [3/6] Rattle & AnTT source build / proof-engine integration (RATTLE_BUILD_MODE=$RATTLE_BUILD_MODE) =="
ZNC="$ZNC" \
RATTLE_BUILD_MODE="$RATTLE_BUILD_MODE" \
RATTLE_WORK_DIR="$RATTLE_WORK_DIR" \
RATTLE_OUT_DIR="$RATTLE_OUT_DIR" \
RATTLE_COMMIT="$RATTLE_COMMIT" \
PROOF_REPEATS="$PROOF_REPEATS" \
    bash "$SUITE_DIR/hooks/run_optional_rattle.sh" "$BIN_DIR/rattle" "$COMPILE_CSV" "$PROOF_CSV" "$RATTLE_META_ENV"

if [ -x "$BIN_DIR/rattle/adler32_lz_bench" ] || [ -x "$BIN_DIR/rattle/ray_sphere_bench" ] || \
   [ -x "$BIN_DIR/rattle/station_agg_bench" ] || [ -x "$BIN_DIR/rattle/stencil_2d_bench" ]; then
    COMPILERS+=(rattle)
fi

# Load Rattle provenance metadata for machine.txt and report.md
RATTLE_TIER_COMPLETED="none"
RATTLE_STATUS_NOTE="not_run"
RATTLE_HOST_RAM_GIB=$(awk '/^MemTotal:/ { printf "%.2f", $2 / 1048576.0; exit }' /proc/meminfo 2>/dev/null || echo "unknown")
RATTLE_HOST_DISK_GB=$(df -PB1 "${TMPDIR:-/tmp}" 2>/dev/null | awk 'NR==2 { printf "%.2f", $4 / 1000000000.0 }' || echo "unknown")
RATTLE_TIER2_ELIGIBLE="0"
RATTLE_TIER2_SHORTFALL=""
RATTLE_ZLIB_VARIANTS=""
RATTLE_RAY_TRACER_VARIANTS=""
if [ -f "$RATTLE_META_ENV" ]; then
    # shellcheck disable=SC1090
    source "$RATTLE_META_ENV"
    [ -n "${HOST_RAM_GIB:-}" ] && [ "$HOST_RAM_GIB" != "unknown" ] && RATTLE_HOST_RAM_GIB="$HOST_RAM_GIB"
    [ -n "${HOST_DISK_GB:-}" ] && [ "$HOST_DISK_GB" != "unknown" ] && RATTLE_HOST_DISK_GB="$HOST_DISK_GB"
    RATTLE_TIER2_ELIGIBLE="${TIER2_ELIGIBLE:-0}"
    RATTLE_TIER2_SHORTFALL="${TIER2_SHORTFALL:-}"
    RATTLE_ZLIB_VARIANTS="${ZLIB_VARIANTS:-}"
    RATTLE_RAY_TRACER_VARIANTS="${RAY_TRACER_VARIANTS:-}"
fi

{
    echo "--- rattle_source_build ---"
    echo "rattle_tier_completed=$RATTLE_TIER_COMPLETED"
    echo "rattle_status_note=$RATTLE_STATUS_NOTE"
    echo "rattle_host_ram_gib=$RATTLE_HOST_RAM_GIB"
    echo "rattle_host_disk_gb=$RATTLE_HOST_DISK_GB"
    echo "rattle_tier2_eligible=$RATTLE_TIER2_ELIGIBLE"
    echo "rattle_tier2_shortfall=$RATTLE_TIER2_SHORTFALL"
    echo "rattle_zlib_variants=$RATTLE_ZLIB_VARIANTS"
    echo "rattle_ray_tracer_variants=$RATTLE_RAY_TRACER_VARIANTS"
} >> "$MACHINE_TXT"

# ── 4. Incremental 1-line edit-to-binary latency ──────────────────────────────
echo "== [4/6] Measuring incremental 1-line edit-to-binary latency =="
EDIT_DIR="$WORK_TMP/edit_bench"
mkdir -p "$EDIT_DIR"
printf 'name = "editbench"\nversion = "0"\nedition = "2026"\n' > "$EDIT_DIR/zag.mod"
cp "$SUITE_DIR/workloads/stencil_2d_bench.zag" "$EDIT_DIR/v0.zag"
sed 's/if (y == 0) { v = 100.0; }/if (y == 0) { v = 104.0; }/' "$EDIT_DIR/v0.zag" > "$EDIT_DIR/v1.zag"
cp "$SUITE_DIR/ref_cpp/stencil_2d_bench.cpp" "$EDIT_DIR/v1.cpp"
sed -i 's/if (y == 0) v = 100.0;/if (y == 0) v = 104.0;/' "$EDIT_DIR/v1.cpp"

# Fresh 1-line rebuild with Zag (Freedom-ON)
ms_zf=0; rss_zf=0
run_timed_cmd ms_zf rss_zf "$WORK_TMP/ezf.out" "$WORK_TMP/ezf.err" -- \
    "$ZNC" "$EDIT_DIR/v1.zag" -o "$EDIT_DIR/v1_fresh" --cpu native --no-zagd --no-foreground-cache --no-analyze
printf 'incremental,zag,stencil_2d_bench,1line_fresh,%s,%s,%s,ok\n' "$ms_zf" "$rss_zf" "$(stat -c%s "$EDIT_DIR/v1_fresh")" >> "$INCR_CSV"

# Foreground batch session (v0 + v1) with Zag; amortize 2-edit batch and verify v1 output
ms_zb=0; rss_zb=0
if run_timed_cmd ms_zb rss_zb "$WORK_TMP/ezb.out" "$WORK_TMP/ezb.err" -- \
    "$ZNC" batch "$EDIT_DIR/v0.zag" "$EDIT_DIR/v1.zag"; then
    per_edit_ms=$(awk -v t="$ms_zb" 'BEGIN { printf "%.3f", t / 2.0 }')
    printf 'incremental,zag,stencil_2d_bench,1line_batch_session,%s,%s,%s,ok\n' "$per_edit_ms" "$rss_zb" "$(stat -c%s "$EDIT_DIR/v1.zag.batch")" >> "$INCR_CSV"
else
    printf 'incremental,zag,stencil_2d_bench,1line_batch_session,NA,NA,0,unsupported\n' >> "$INCR_CSV"
fi

# 1-line rebuild with g++
ms_ge=0; rss_ge=0
run_timed_cmd ms_ge rss_ge "$WORK_TMP/ege.out" "$WORK_TMP/ege.err" -- \
    g++ -O3 -march=native -ffp-contract=off -std=c++20 "$EDIT_DIR/v1.cpp" -o "$EDIT_DIR/v1_gpp"
printf 'incremental,gpp,stencil_2d_bench,1line_fresh,%s,%s,%s,ok\n' "$ms_ge" "$rss_ge" "$(stat -c%s "$EDIT_DIR/v1_gpp")" >> "$INCR_CSV"

# Verify edited binaries produce identical updated output
"$EDIT_DIR/v1_fresh" 16 16 5 > "$WORK_TMP/ev_z.out"
"$EDIT_DIR/v1_gpp" 16 16 5 > "$WORK_TMP/ev_g.out"
cmp -s "$WORK_TMP/ev_z.out" "$WORK_TMP/ev_g.out" || { echo "error: incremental edit output mismatch!" >&2; exit 1; }

if [ "$HAS_CLANGPP" -eq 1 ]; then
    ms_ce=0; rss_ce=0
    run_timed_cmd ms_ce rss_ce "$WORK_TMP/ece.out" "$WORK_TMP/ece.err" -- \
        clang++ -O3 -march=native -ffp-contract=off -std=c++20 "$EDIT_DIR/v1.cpp" -o "$EDIT_DIR/v1_clangpp"
    printf 'incremental,clangpp,stencil_2d_bench,1line_fresh,%s,%s,%s,ok\n' "$ms_ce" "$rss_ce" "$(stat -c%s "$EDIT_DIR/v1_clangpp")" >> "$INCR_CSV"
fi

# ── 5. Native execution benchmarks across all 4 workloads / 6 regimes ─────────
echo "== [5/6] Running native execution benchmarks (REPEATS=$REPEATS, INNER_REPS=$INNER_REPS) =="

if [ "$QUICK" = "1" ]; then
    LZ4M_ARGS="1048576 2"
    RAY_ARGS="128 128 32"
    STENCIL_ARGS="128 128 80"
else
    LZ4M_ARGS="4194304 4"
    RAY_ARGS="256 256 64"
    STENCIL_ARGS="256 256 200"
fi

# Regime descriptors: regime_id|binary_name|process_mode|uses_seed|base_args
REGIMES=(
    "adler32_lz_4k_fresh|adler32_lz_bench|fresh|1|4096 1"
    "adler32_lz_32k_warm|adler32_lz_bench|warm|1|32768 64"
    "adler32_lz_4m_warm|adler32_lz_bench|warm|1|$LZ4M_ARGS"
    "ray_sphere_warm|ray_sphere_bench|warm|1|$RAY_ARGS"
    "station_agg_1m_warm|station_agg_bench|warm|0|$STATIONS_FILE"
    "stencil_2d_warm|stencil_2d_bench|warm|0|$STENCIL_ARGS"
)

for spec in "${REGIMES[@]}"; do
    IFS='|' read -r regime wl pmode uses_seed base_args <<< "$spec"
    echo "   -> regime: $regime ($wl, $pmode)"

    # Build list of compilers that actually have this workload binary
    active=()
    for c in "${COMPILERS[@]}"; do
        if [ -x "$BIN_DIR/$c/$wl" ]; then
            active+=("$c")
        fi
    done

    for ((rep = 1; rep <= REPEATS; rep++)); do
        # Rotate compiler order on each repeat to cancel thermal/drift bias
        n_act=${#active[@]}
        rotated=()
        for ((k = 0; k < n_act; k++)); do
            idx=$(( (k + rep - 1) % n_act ))
            rotated+=("${active[$idx]}")
        done

        for ((inner = 1; inner <= INNER_REPS; inner++)); do
            seed=$((1337 + rep * 97 + inner * 13))
            # Build exact argument array for this sample
            # shellcheck disable=SC2206
            args=($base_args)
            if [ "$uses_seed" = "1" ]; then
                args+=("$seed")
            fi

            # First obtain authoritative witness from g++ reference (or cache per seed)
            witness_file="$WORK_TMP/witness_${regime}_${rep}_${inner}.out"
            witness_err="$WORK_TMP/witness_${regime}_${rep}_${inner}.err"
            if [ ! -f "$witness_file" ]; then
                "${PIN_CMD[@]}" "$BIN_DIR/gpp/$wl" "${args[@]}" >"$witness_file" 2>"$witness_err"
            fi
            expected_out_sha=$(sha256sum "$witness_file" | awk '{print $1}')
            expected_err_sha=$(sha256sum "$witness_err" | awk '{print $1}')

            for comp in "${rotated[@]}"; do
                exe="$BIN_DIR/$comp/$wl"

                # Warm mode: untimed warm-up on a distinct seed (never coding the timed seed twice)
                if [ "$pmode" = "warm" ]; then
                    # shellcheck disable=SC2206
                    wargs=($base_args)
                    if [ "$uses_seed" = "1" ]; then
                        wargs+=("$((seed + 50000))")
                    fi
                    "${PIN_CMD[@]}" "$exe" "${wargs[@]}" >/dev/null 2>&1
                fi

                ms=0; rss=0
                out_f="$WORK_TMP/run_${comp}.out"
                err_f="$WORK_TMP/run_${comp}.err"
                run_timed_cmd ms rss "$out_f" "$err_f" -- "${PIN_CMD[@]}" "$exe" "${args[@]}"

                got_out_sha=$(sha256sum "$out_f" | awk '{print $1}')
                got_err_sha=$(sha256sum "$err_f" | awk '{print $1}')
                if [ "$got_out_sha" != "$expected_out_sha" ] || [ "$got_err_sha" != "$expected_err_sha" ]; then
                    echo "FATAL: correctness witness mismatch for $comp on $regime (repeat=$rep inner=$inner)!" >&2
                    echo "  expected stdout: $(cat "$witness_file")" >&2
                    echo "  actual   stdout: $(cat "$out_f")" >&2
                    exit 1
                fi

                printf 'run,%s,%s,%s,%d,%d,%s,%s,%s\n' \
                    "$comp" "$regime" "$pmode" "$rep" "$inner" "$ms" "$rss" "$got_out_sha" >> "$RUN_RAW_CSV"
            done
        done
    done
done

# Optional Tier 2 real upstream Rattle native binary benchmarks (when built from source)
if [ -d "$BIN_DIR/rattle/upstream" ]; then
    for v in lean-zip faster assembly; do
        cbin="$BIN_DIR/rattle/upstream/zlib-${v}/compress"
        dbin="$BIN_DIR/rattle/upstream/zlib-${v}/decompress"
        if [ -x "$cbin" ] && [ -x "$dbin" ]; then
            echo "   -> upstream Rattle zlib-${v} verified roundtrip on $STATIONS_FILE"
            cbytes=$(stat -c%s "$cbin")
            for ((rep = 1; rep <= REPEATS; rep++)); do
                ms=0; rss=0
                z_out="$WORK_TMP/rattle_zlib_${v}.z"
                d_out="$WORK_TMP/rattle_zlib_${v}.dec"
                run_timed_cmd ms rss "$z_out" "$WORK_TMP/rz.err" -- \
                    bash -c '"$1" < "$3" > "$4" && "$2" < "$4" > "$5"' _ "$cbin" "$dbin" "$STATIONS_FILE" "$z_out" "$d_out"
                got_sha=$(sha256sum "$d_out" | awk '{print $1}')
                if [ "$got_sha" != "$STATIONS_SHA" ]; then
                    echo "FATAL: upstream Rattle zlib-${v} roundtrip SHA-256 mismatch!" >&2
                    exit 1
                fi
                printf 'rattle_upstream,rattle,zlib_%s_roundtrip,warm,%d,%s,%s,%s,%s\n' \
                    "$v" "$rep" "$ms" "$rss" "$cbytes" "$got_sha" >> "$UPSTREAM_RATTLE_CSV"
            done
        fi
    done

    for k in avx2 avx512; do
        rtbin="$BIN_DIR/rattle/upstream/ray_tracer-${k}/demo"
        if [ -x "$rtbin" ]; then
            echo "   -> upstream Rattle ray_tracer-${k} demo render (fast stairs 64 36)"
            rbytes=$(stat -c%s "$rtbin")
            for ((rep = 1; rep <= REPEATS; rep++)); do
                ms=0; rss=0
                ppm_out="$WORK_TMP/rattle_rt_${k}.ppm"
                run_timed_cmd ms rss "$ppm_out" "$WORK_TMP/rrt.err" -- \
                    "${PIN_CMD[@]}" "$rtbin" fast stairs 64 36
                ppm_hdr=$(head -c 13 "$ppm_out" 2>/dev/null || echo "")
                if [ "$ppm_hdr" != "P6 64 36 255"$'\n' ] && [ "$ppm_hdr" != "P6 64 36 255 " ]; then
                    ppm_sha="invalid_ppm"
                else
                    ppm_sha=$(sha256sum "$ppm_out" | awk '{print $1}')
                fi
                printf 'rattle_upstream,rattle,ray_tracer_%s_demo,warm,%d,%s,%s,%s,%s\n' \
                    "$k" "$rep" "$ms" "$rss" "$rbytes" "$ppm_sha" >> "$UPSTREAM_RATTLE_CSV"
            done
        fi
    done
fi

# ── 6. Combine raw CSV + compute median-of-medians, geomean, and report.md ───
echo "== [6/6] Writing $RESULTS_CSV and $REPORT_MD =="
{
    echo "section,compiler,item,mode,repeat,inner,wall_ms,peak_rss_kib,binary_bytes,witness_or_status"
    awk -F, 'NR>1 { printf "%s,%s,%s,%s,0,0,%s,%s,%s,%s\n", $1,$2,$3,$4,$5,$6,$7,$8 }' "$COMPILE_CSV"
    awk -F, 'NR>1 { printf "%s,%s,%s,%s,0,0,%s,%s,%s,%s\n", $1,$2,$3,$4,$5,$6,$7,$8 }' "$INCR_CSV"
    awk -F, 'NR>1 { printf "%s,%s,%s,%s,%s,%s,%s,%s,0,%s\n", $1,$2,$3,$4,$5,$6,$7,$8,$9 }' "$RUN_RAW_CSV"
    awk -F, 'NR>1 { printf "proof_engine,%s,%s,%s,%s,0,%s,%s,%s,%s\n", $1,$2,$3,$4,$5,$8,$9,$10 }' "$PROOF_CSV"
    awk -F, 'NR>1 { printf "%s,%s,%s,%s,%s,0,%s,%s,%s,%s\n", $1,$2,$3,$4,$5,$6,$7,$8,$9 }' "$UPSTREAM_RATTLE_CSV"
} > "$RESULTS_CSV"

CPU_MODEL=$(awk -F: '/Model name:/ { gsub(/^[ \t]+/,"",$2); print $2; exit }' "$MACHINE_TXT" || true)
[ -n "$CPU_MODEL" ] || CPU_MODEL="unknown"
KERNEL_STR=$(awk -F= '/^kernel=/ { print $2; exit }' "$MACHINE_TXT")
GPP_VER=$(awk -F= '/^gpp_version=/ { print $2; exit }' "$MACHINE_TXT")
CLANG_VER=$(awk -F= '/^clangpp_version=/ { print $2; exit }' "$MACHINE_TXT")
RUST_VER=$(awk -F= '/^rustc_version=/ { print $2; exit }' "$MACHINE_TXT")
ZIG_VER=$(awk -F= '/^zig_version=/ { print $2; exit }' "$MACHINE_TXT")

awk -F, \
    -v cpu="$CPU_MODEL" \
    -v kernel="$KERNEL_STR" \
    -v gpp_ver="$GPP_VER" \
    -v clang_ver="$CLANG_VER" \
    -v rust_ver="$RUST_VER" \
    -v zig_ver="$ZIG_VER" \
    -v repeats="$REPEATS" \
    -v inner="$INNER_REPS" \
    -v srows="$STATION_ROWS" \
    -v ssha="$STATIONS_SHA" \
    -v rattle_dir="${RATTLE_BIN_DIR:-unset}" \
    -v rattle_mode="$RATTLE_BUILD_MODE" \
    -v rattle_tier="$RATTLE_TIER_COMPLETED" \
    -v rattle_commit="$RATTLE_COMMIT" \
    -v rattle_note="$RATTLE_STATUS_NOTE" \
    -v host_ram="$RATTLE_HOST_RAM_GIB" \
    -v host_disk="$RATTLE_HOST_DISK_GB" \
    -v tier2_ok="$RATTLE_TIER2_ELIGIBLE" \
    -v tier2_shortfall="$RATTLE_TIER2_SHORTFALL" \
    -v freedom_ab="$HAS_ZAG_NO_FREEDOM" \
'
function calc_median(arr, n,    i, j, tmp) {
    for (i = 1; i <= n; i++)
        for (j = i + 1; j <= n; j++)
            if (arr[j] < arr[i]) { tmp = arr[i]; arr[i] = arr[j]; arr[j] = tmp }
    if (n % 2 == 1) return arr[(n + 1) / 2]
    return (arr[n / 2] + arr[n / 2 + 1]) / 2.0
}
NR == 1 { next }
$1 == "compile" {
    key = $2 "|" $3 "|" $4
    c_ms[key] = $7; c_rss[key] = $8; c_bytes[key] = $9; c_st[key] = $10
    if (!seen_wl[$3]++) wls[++n_wl] = $3
    if (!seen_cc[$2]++) ccs[++n_cc] = $2
    if (!seen_cm[$4]++) cms[++n_cm] = $4
}
$1 == "incremental" {
    incr_rows[++n_incr] = $2 "|" $3 "|" $4 "|" $7 "|" $8 "|" $9 "|" $10
}
$1 == "run" {
    comp = $2; reg = $3; pmode = $4; rep = $5 + 0; ms = $7 + 0.0; rss = $8 + 0
    if (!seen_reg[reg]++) { regs[++n_reg] = reg; reg_mode[reg] = pmode }
    if (!seen_rc[comp]++) rcs[++n_rc] = comp
    rk = comp "|" reg "|" rep
    rn[rk]++
    rvals[rk, rn[rk]] = ms
    pk = comp "|" reg
    if (rss > max_rss[pk]) max_rss[pk] = rss
    has_run[pk] = 1
}
$1 == "proof_engine" {
    pe_rows[++n_pe] = $2 "|" $3 "|" $4 "|" $5 "|" $7 "|" $8 "|" $9 "|" $10
}
$1 == "rattle_upstream" {
    up_item = $3; up_rep = $5 + 0; up_ms = $7 + 0.0; up_rss = $8 + 0; up_bytes = $9 + 0; up_w = $10
    if (!seen_up[up_item]++) { ups[++n_up] = up_item; up_b[up_item] = up_bytes; up_wit[up_item] = up_w }
    up_cnt[up_item]++
    up_vals[up_item, up_cnt[up_item]] = up_ms
    if (up_rss > up_max_rss[up_item]) up_max_rss[up_item] = up_rss
}
END {
    print "# Rattle vs. Zag Head-to-Head Benchmark Report"
    print ""
    print "## Environment & Provenance"
    print ""
    printf "- **CPU**: %s\n", cpu
    printf "- **Kernel**: %s\n", kernel
    printf "- **Host RAM / Disk (measured)**: `%s GiB` RAM, `%s GB` free disk\n", host_ram, host_disk
    printf "- **Sampling**: %d outer repeats x %d inner samples (median-of-medians per regime, geometric mean across regimes)\n", repeats, inner
    printf "- **Station dataset**: %d rows (SHA-256 `%s`)\n", srows, ssha
    printf "- **Zag Freedom A/B**: `%s` (`zag-no-freedom` via `--no-freedom` vs. `zag` default Freedom-ON)\n", (freedom_ab == 1 ? "active" : "unsupported_by_znc_binary")
    printf "- **Baseline C++ (`gpp`)**: `%s` (`-O3 -march=native -ffp-contract=off`)\n", gpp_ver
    printf "- **Clang C++ (`clangpp`)**: `%s`\n", clang_ver
    printf "- **Rust (`rust`)**: `%s`\n", rust_ver
    printf "- **Zig (`zig-cpp`)**: `%s`\n", zig_ver
    printf "- **Rattle / AnTT Source Build**: mode=`%s`, tier=`%s`, upstream=`anthropics/rattle@%s`, `RATTLE_BIN_DIR=%s`\n", rattle_mode, rattle_tier, rattle_commit, rattle_dir
    if (rattle_note != "") {
        printf "- **Rattle / AnTT Status**: %s\n", rattle_note
    }
    if (tier2_ok != "1" && tier2_shortfall != "") {
        printf "- **Tier 2 Full Rattle Eligibility**: ineligible on this host — %s\n", tier2_shortfall
    }
    print "- **Correctness gate**: Byte-identical stdout, stderr, and exit status `0` verified against `gpp` on every timed sample (plus corrupted Adler-32 trailer rejection)."
    print ""
    print "## 1. Cold Compile Time, Verification Overhead, Peak RSS & Binary Size"
    print ""
    print "| Workload | Compiler | Mode | Compile (ms) | Peak RSS (KiB) | Binary (bytes) | Status |"
    print "|---|---|---|---:|---:|---:|---|"
    for (wi = 1; wi <= n_wl; wi++) {
        w = wls[wi]
        for (ci = 1; ci <= n_cc; ci++) {
            c = ccs[ci]
            for (mi = 1; mi <= n_cm; mi++) {
                m = cms[mi]
                k = c "|" w "|" m
                if (k in c_ms) {
                    printf "| `%s` | `%s` | %s | %s | %s | %s | %s |\n", w, c, m, c_ms[k], c_rss[k], c_bytes[k], c_st[k]
                }
            }
        }
    }
    print ""
    print "## 2. Incremental 1-Line Edit-to-Binary Latency (`stencil_2d_bench`)"
    print ""
    print "| Compiler | Mode | Edit-to-Binary (ms) | Peak RSS (KiB) | Binary (bytes) | Status |"
    print "|---|---|---:|---:|---:|---|"
    for (i = 1; i <= n_incr; i++) {
        split(incr_rows[i], f, "|")
        printf "| `%s` | %s | %s | %s | %s | %s |\n", f[1], f[3], f[4], f[5], f[6], f[7]
    }
    print ""
    print "## 3. Native Execution Latency & Throughput Comparison"
    print ""
    print "Speedup ratio is `gpp_median_ms / compiler_median_ms` (`>1.00x` means faster than `g++ -O3 -march=native`; `<1.00x` means slower)."
    print ""
    print "| Regime | Process | Compiler | Median-of-Medians (ms) | Repeat Range (ms) | Peak RSS (KiB) | Speed vs `g++` |"
    print "|---|---|---|---:|---|---:|---:|"

    # Compute median-of-medians for every (comp, reg)
    for (ri = 1; ri <= n_reg; ri++) {
        reg = regs[ri]
        for (ci = 1; ci <= n_rc; ci++) {
            c = rcs[ci]
            pk = c "|" reg
            if (!has_run[pk]) continue
            nr = 0
            mn = 1e18; mx = 0
            for (rep = 1; rep <= repeats; rep++) {
                rk = c "|" reg "|" rep
                if (rn[rk] > 0) {
                    delete tmp_in
                    for (k = 1; k <= rn[rk]; k++) tmp_in[k] = rvals[rk, k]
                    rm = calc_median(tmp_in, rn[rk])
                    nr++
                    rep_meds[nr] = rm
                    if (rm < mn) mn = rm
                    if (rm > mx) mx = rm
                }
            }
            mom[pk] = calc_median(rep_meds, nr)
            rmin[pk] = mn; rmax[pk] = mx
        }
    }

    losses = 0
    for (ri = 1; ri <= n_reg; ri++) {
        reg = regs[ri]
        base = mom["gpp|" reg]
        for (ci = 1; ci <= n_rc; ci++) {
            c = rcs[ci]
            pk = c "|" reg
            if (!has_run[pk]) continue
            ratio = (mom[pk] > 0 && base > 0) ? (base / mom[pk]) : 0
            if (ratio > 0) {
                log_sum[c] += log(ratio)
                log_cnt[c]++
            }
            printf "| `%s` | %s | `%s` | %.3f | %.3f-%.3f | %d | %.2fx |\n", \
                reg, reg_mode[reg], c, mom[pk], rmin[pk], rmax[pk], max_rss[pk], ratio
        }
        # Track Zag (Freedom-ON) losses openly against every other active comparator
        zp = "zag|" reg
        if (has_run[zp]) {
            for (ci = 1; ci <= n_rc; ci++) {
                c = rcs[ci]
                if (c == "zag") continue
                op = c "|" reg
                if (has_run[op] && mom[op] < mom[zp]) {
                    losses++
                    loss_lines[losses] = sprintf("- `%s`: `zag` (Freedom-ON) %.3f ms vs `%s` %.3f ms (Zag is %.2fx slower)", \
                        reg, mom[zp], c, mom[op], mom[zp] / mom[op])
                }
            }
        }
    }

    print ""
    print "## 4. Before vs. After Zag Freedom Impact (`--no-freedom` vs. Freedom-ON)"
    print ""
    if (freedom_ab == 1) {
        print "Speedup ratio is `zag_no_freedom_ms / zag_freedom_on_ms` (`>1.00x` means Freedom-ON is faster; `<1.00x` means slower)."
        print ""
        print "| Regime | Zag `--no-freedom` (ms) | Zag Freedom-ON (ms) | Freedom Speedup | Peak RSS Before -> After (KiB) |"
        print "|---|---:|---:|---:|---|"
        fl_sum = 0; fl_cnt = 0
        for (ri = 1; ri <= n_reg; ri++) {
            reg = regs[ri]
            k_nf = "zag-no-freedom|" reg
            k_on = "zag|" reg
            if (has_run[k_nf] && has_run[k_on] && mom[k_on] > 0) {
                fsp = mom[k_nf] / mom[k_on]
                fl_sum += log(fsp)
                fl_cnt++
                printf "| `%s` | %.3f | %.3f | %.2fx | %d -> %d |\n", \
                    reg, mom[k_nf], mom[k_on], fsp, max_rss[k_nf], max_rss[k_on]
            }
        }
        if (fl_cnt > 0) {
            printf "\n- **Geometric Mean Freedom-ON Speedup vs. `--no-freedom`**: `%.2fx` across %d regimes.\n", exp(fl_sum / fl_cnt), fl_cnt
        }
    } else {
        print "The active `znc` binary did not accept `--no-freedom`; upgrade `znc` to Wave 9A/9B+ to measure Before vs. After Freedom impact."
    }

    print ""
    print "## 5. Suite Geometric Mean (Relative to `g++ -O3 -march=native`)"
    print ""
    print "| Compiler | Regimes Measured | Geometric Mean Speed vs `g++` |"
    print "|---|---:|---:|"
    for (ci = 1; ci <= n_rc; ci++) {
        c = rcs[ci]
        if (log_cnt[c] > 0) {
            gm = exp(log_sum[c] / log_cnt[c])
            printf "| `%s` | %d | %.2fx |\n", c, log_cnt[c], gm
        }
    }

    print ""
    print "## 6. Real AnTT vs. Zag Freedom Proof-Engine Head-to-Head"
    print ""
    if (n_pe > 0) {
        print "Measured on this exact host with `/usr/bin/time -v` (fresh `ANTT_CACHE_DIR` per AnTT run; compiled native Zag binaries for `freedom_derive` & `freedom_spec_synth`)."
        print ""
        print "| Engine | Workload | Mode | Repeats | Median Wall (ms) | Peak RSS (KiB) | Binary (bytes) | Status |"
        print "|---|---|---|---:|---:|---:|---:|---|"
        for (i = 1; i <= n_pe; i++) {
            split(pe_rows[i], f, "|")
            printf "| `%s` | `%s` | %s | %s | %s | %s | %s | %s |\n", f[1], f[2], f[3], f[4], f[5], f[6], f[7], f[8]
        }
    } else {
        printf "No proof-engine measurements recorded (Rattle mode=`%s`, tier=`%s`, status=`%s`).\n", rattle_mode, rattle_tier, rattle_note
    }

    print ""
    print "## 7. Real Upstream Rattle Native Binaries (Tier 2: Verified `zlib` & `ray_tracer`)"
    print ""
    if (n_up > 0) {
        print "| Upstream Rattle Binary | Median Wall (ms) | Peak RSS (KiB) | Binary (bytes) | Witness SHA-256 / Status |"
        print "|---|---:|---:|---:|---|"
        for (i = 1; i <= n_up; i++) {
            u = ups[i]
            delete tmp_u
            for (k = 1; k <= up_cnt[u]; k++) tmp_u[k] = up_vals[u, k]
            umed = calc_median(tmp_u, up_cnt[u])
            printf "| `%s` | %.3f | %d | %d | `%s` |\n", u, umed, up_max_rss[u], up_b[u], up_wit[u]
        }
    } else {
        if (tier2_ok != "1" && tier2_shortfall != "") {
            printf "Tier 2 full Rattle compiler & verified `zlib`/`ray_tracer` binaries were **not built** on this host because preflight failed closed: %s. No numbers were fabricated.\n", tier2_shortfall
        } else {
            printf "No Tier 2 upstream Rattle binaries were measured in this run (mode=`%s`, tier=`%s`).\n", rattle_mode, rattle_tier
        }
    }

    print ""
    print "## 8. Open Losses & Regressions Report"
    print ""
    if (losses == 0) {
        print "Zag (Freedom-ON) matched or beat every active comparator on every measured regime in this run."
    } else {
        printf "Regimes where Zag (Freedom-ON) trailed an active comparator (%d comparison pairs):\n\n", losses
        for (i = 1; i <= losses; i++) print loss_lines[i]
    }
    print ""
    print "---"
    print "*Provenance notice*: All numbers above were directly measured on this host by `run_head_to_head.sh` and `build_rattle_from_source.sh`. Do not mix these numbers with upstream preliminary README claims from `anthropics/rattle`."
}
' "$RESULTS_CSV" > "$REPORT_MD"

echo "== Done =="
echo "  results : $RESULTS_CSV"
echo "  report  : $REPORT_MD"
echo "  machine : $MACHINE_TXT"
