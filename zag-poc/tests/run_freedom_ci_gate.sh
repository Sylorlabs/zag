#!/usr/bin/env bash
# tests/run_freedom_ci_gate.sh — Wave 9B Executable CI Gate for All Freedom-Space
# & Wave 5–8 Components (plus Wave 9A live ordinary-compilation integration).
#
# Solves Founder Directive #3:
#   "Add executable CI coverage for every new Freedom component. Existing CI
#    does not explicitly exercise them."
#
# Pure Zag + bash (zero Python/C/JS/Rust/Zig dependencies, zero daemon, zero network).
# Fail-closed: prints a per-component ok / XX scorecard and exits non-zero if ANY
# required component fails compilation, execution, output verification, static
# provenance hygiene, or CLI fail-closed checks.

set -euo pipefail
cd "$(dirname "$0")/.."

if [ -f ./tests/portable.sh ]; then
    # shellcheck source=tests/portable.sh
    . ./tests/portable.sh
    ZNC=${ZNC:-$(zag_native_compiler "$PWD")}
else
    ZNC=${ZNC:-./znc}
fi

case "$ZNC" in
    /*) ;;
    *) ZNC="$PWD/${ZNC#./}" ;;
esac

if [ ! -x "$ZNC" ]; then
    echo "  XX  freedom-ci-gate: compiler not found or not executable: $ZNC" >&2
    exit 1
fi

export ZAG_NO_ZAGD=1

WORK=$(mktemp -d "${TMPDIR:-/tmp}/zag-freedom-ci-gate.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

PASS=0
FAIL=0
SKIP=0
COMP_IDX=0

run_component() {
    local label=$1
    shift
    local log_file="$WORK/comp_${COMP_IDX}.log"
    COMP_IDX=$((COMP_IDX + 1))
    if "$@" >"$log_file" 2>&1; then
        echo "  ok  $label"
        PASS=$((PASS + 1))
    else
        echo "  XX  $label"
        sed 's/^/      | /' "$log_file" >&2 || true
        FAIL=$((FAIL + 1))
    fi
}

compile_and_run_zag() {
    local bin_name=$1
    local src_path=$2
    local expected_substr=$3
    shift 3

    if [ ! -f "$src_path" ]; then
        echo "missing test source: $src_path"
        return 1
    fi

    local out_bin="$WORK/$bin_name"
    local run_log="$WORK/${bin_name}.run.log"

    "$ZNC" "$src_path" --no-zagd --no-foreground-cache "$@" -o "$out_bin" || return 1
    if [ ! -x "$out_bin" ]; then
        echo "compiler produced no executable for $src_path"
        return 1
    fi

    "$out_bin" >"$run_log" || return 1
    cat "$run_log"
    if [ -n "$expected_substr" ]; then
        if ! grep -Fq -- "$expected_substr" "$run_log"; then
            echo "missing expected output marker: $expected_substr"
            return 1
        fi
    fi
    return 0
}

assert_contains() {
    local haystack=$1
    local needle=$2
    local label=$3
    if ! printf '%s\n' "$haystack" | grep -Fq -- "$needle"; then
        echo "FAIL [$label]: missing expected substring: $needle"
        return 1
    fi
    return 0
}

assert_jsonl_lines() {
    local payload=$1
    local min_lines=$2
    local label=$3
    local count=0
    local bad=0
    local line
    while IFS= read -r line; do
        [ -z "$line" ] && continue
        count=$((count + 1))
        case "$line" in
            \{*\}) ;;
            *) bad=1 ;;
        esac
    done <<< "$payload"
    if [ "$bad" -ne 0 ] || [ "$count" -lt "$min_lines" ]; then
        echo "FAIL [$label]: invalid JSONL output (count=$count min=$min_lines bad=$bad)"
        return 1
    fi
    return 0
}

assert_cli_fail_closed() {
    local label=$1
    local expected_err=$2
    shift 2
    local err_out=""
    local rc=0
    err_out=$("$ZNC" "$@" 2>&1 >/dev/null) || rc=$?
    if [ "$rc" -eq 0 ]; then
        echo "FAIL [$label]: expected non-zero exit code, got 0"
        return 1
    fi
    if [ -n "$expected_err" ] && ! printf '%s\n' "$err_out" | grep -Fq -- "$expected_err"; then
        echo "FAIL [$label]: expected stderr containing '$expected_err', got: $err_out"
        return 1
    fi
    return 0
}

# ── Wave 5A: Freedom-Space E-Graph Core & Proof Verifier ─────────────────────

check_wave5a_egraph() {
    [ -f selfhost/freedom_egraph.zag ] || { echo "missing selfhost/freedom_egraph.zag"; return 1; }
    "$ZNC" check tests/freedom_egraph_test.zag --no-zagd --no-zagd-profile --no-foreground-cache || return 1
    compile_and_run_zag \
        "freedom_egraph_test" \
        "tests/freedom_egraph_test.zag" \
        "──── v2 freedom-egraph: pass=26 fail=0 ────" \
        --no-zagd-profile
}

# ── Wave 5B: Automatic Algorithm & Representation Discovery Engine ───────────

check_wave5b_algo_synth() {
    [ -f selfhost/freedom_algo_synth.zag ] || { echo "missing selfhost/freedom_algo_synth.zag"; return 1; }
    compile_and_run_zag \
        "freedom_algo_synth_test" \
        "tests/freedom_algo_synth_test.zag" \
        "algorithm-discovery checks=26 diff_cases=16119 fail=0" \
        --no-analyze
}

# ── Wave 5C: Verified Law Discovery, Ambiguity Witnesses & ZFL1 Table ────────

check_wave5c_laws() {
    [ -f selfhost/freedom_laws.zag ] || { echo "missing selfhost/freedom_laws.zag"; return 1; }
    # Static architecture check: zero background daemon, zero network/cloud dependency.
    if grep -En 'zagd|net_rt|http://|https://' selfhost/freedom_laws.zag; then
        echo "freedom_laws.zag must have zero background daemon or network/cloud dependency"
        return 1
    fi
    "$ZNC" check tests/freedom_laws_test.zag --no-zagd --no-foreground-cache --no-analyze || return 1
    local out_bin="$WORK/freedom_laws_test"
    "$ZNC" tests/freedom_laws_test.zag --no-zagd --no-foreground-cache --no-analyze -o "$out_bin" || return 1
    [ -x "$out_bin" ] || return 1
    "$out_bin" >"$WORK/freedom_laws.run1.out" || return 1
    "$out_bin" >"$WORK/freedom_laws.run2.out" || return 1
    cmp -s "$WORK/freedom_laws.run1.out" "$WORK/freedom_laws.run2.out" || {
        echo "freedom_laws_test output was non-deterministic across runs"
        return 1
    }
    cat "$WORK/freedom_laws.run1.out"
    grep -Fq 'freedom_laws_test: passed=' "$WORK/freedom_laws.run1.out" || return 1
    grep -Fq 'failed=0' "$WORK/freedom_laws.run1.out" || return 1
}

# ── Wave 5D: Hardware-Adaptive ZFS1 Capsule & Target Specializer ─────────────

check_wave5d_adapt() {
    [ -f selfhost/freedom_adapt.zag ] || { echo "missing selfhost/freedom_adapt.zag"; return 1; }
    compile_and_run_zag \
        "freedom_adapt_test" \
        "tests/freedom_adapt_test.zag" \
        "v2-hardware-adaptive checks=22 fail=0" \
        --no-analyze
}

# ── Wave 6A: Live `znc freedom-*` CLI Subcommands ────────────────────────────

check_wave6a_cli_laws() {
    local help_out laws_1 laws_2
    help_out=$("$ZNC" --help) || return 1
    assert_contains "$help_out" "znc freedom-laws" "help lists freedom-laws" || return 1

    laws_1=$("$ZNC" freedom-laws --verify --format=jsonl) || return 1
    laws_2=$("$ZNC" freedom-laws --verify --format=jsonl) || return 1
    assert_jsonl_lines "$laws_1" 1 "freedom-laws jsonl" || return 1
    assert_contains "$laws_1" '"kind":"freedom_laws_summary"' "freedom-laws kind" || return 1
    assert_contains "$laws_1" '"verified_mode":true' "freedom-laws verified_mode" || return 1
    assert_contains "$laws_1" '"laws_verified":35' "freedom-laws 35 laws" || return 1
    assert_contains "$laws_1" '"table_bytes":4112' "freedom-laws 4112 bytes" || return 1
    assert_contains "$laws_1" '"seal_verified":true' "freedom-laws seal_verified" || return 1
    if [ "$laws_1" != "$laws_2" ]; then
        echo "freedom-laws JSONL output differed across repeated invocations"
        return 1
    fi
}

check_wave6a_cli_discover() {
    local help_out city_jsonl prefix_jsonl tiny_jsonl
    help_out=$("$ZNC" --help) || return 1
    assert_contains "$help_out" "znc freedom-discover" "help lists freedom-discover" || return 1

    city_jsonl=$("$ZNC" freedom-discover --workload=city --format=jsonl) || return 1
    prefix_jsonl=$("$ZNC" freedom-discover --workload=prefix --format=jsonl) || return 1
    tiny_jsonl=$("$ZNC" freedom-discover --workload=tiny --format=jsonl) || return 1

    assert_jsonl_lines "$city_jsonl" 5 "freedom-discover city jsonl" || return 1
    assert_jsonl_lines "$prefix_jsonl" 5 "freedom-discover prefix jsonl" || return 1
    assert_jsonl_lines "$tiny_jsonl" 5 "freedom-discover tiny jsonl" || return 1

    assert_contains "$city_jsonl" '"ce_rolling":-73,"ce_direct":0' "sat_i8 counterexample" || return 1
    assert_contains "$city_jsonl" '"workload":"city","layout":"soa_split","scan_strategy":"swar_8byte_word"' "city strategy" || return 1
    assert_contains "$prefix_jsonl" '"workload":"prefix","layout":"soa_split","scan_strategy":"prefix_skip_hash"' "prefix flip" || return 1
    assert_contains "$tiny_jsonl" '"workload":"tiny","layout":"aos","scan_strategy":"scalar_byte"' "tiny flip" || return 1
}

check_wave6a_cli_adapt() {
    local help_out avx2_jsonl dgpu_rt_jsonl
    help_out=$("$ZNC" --help) || return 1
    assert_contains "$help_out" "znc freedom-adapt" "help lists freedom-adapt" || return 1

    # Note: selfhost/freedom_adapt.zag bounds ZFS1_MAX_CALLS() == 100000.
    avx2_jsonl=$("$ZNC" freedom-adapt --target=avx2 --rows=100000 --format=jsonl) || return 1
    assert_jsonl_lines "$avx2_jsonl" 9 "freedom-adapt avx2 jsonl" || return 1
    assert_contains "$avx2_jsonl" '"kind":"zfs1_capsule","bytes":936,"verified":true' "936-byte ZFS1 capsule" || return 1
    assert_contains "$avx2_jsonl" '"selected_target":"x86_avx2"' "avx2 selected target" || return 1

    dgpu_rt_jsonl=$("$ZNC" freedom-adapt --target=vk-dgpu --rows=1000 --realtime --format=jsonl) || return 1
    assert_jsonl_lines "$dgpu_rt_jsonl" 9 "freedom-adapt realtime jsonl" || return 1
    assert_contains "$dgpu_rt_jsonl" '"selected_target":"portable_baseline"' "realtime fallback target" || return 1
    assert_contains "$dgpu_rt_jsonl" '"used_fallback":true' "realtime used_fallback" || return 1
    assert_contains "$dgpu_rt_jsonl" '"reason":"realtime_forbids_gpu_or_blocking"' "realtime gpu guard" || return 1
}

check_wave6a_cli_fail_closed() {
    assert_cli_fail_closed "freedom-laws unknown flag" "unknown_flag" freedom-laws --bogus || return 1
    assert_cli_fail_closed "freedom-laws invalid format" "invalid_format" freedom-laws --format=xml || return 1
    assert_cli_fail_closed "freedom-discover invalid workload" "invalid_workload" freedom-discover --workload=bogus || return 1
    assert_cli_fail_closed "freedom-discover unknown flag" "unknown_flag" freedom-discover --bogus || return 1
    assert_cli_fail_closed "freedom-adapt invalid target" "invalid_target" freedom-adapt --target=cuda || return 1
    assert_cli_fail_closed "freedom-adapt rows=0" "invalid_rows" freedom-adapt --rows=0 || return 1
    assert_cli_fail_closed "freedom-adapt rows>ZFS1_MAX_CALLS(100000)" "invalid_rows" freedom-adapt --rows=1000000 || return 1
    assert_cli_fail_closed "freedom-adapt jsonl error on unknown flag" '"kind":"freedom_cli_error"' freedom-adapt --bogus --format=jsonl || return 1
}

check_optional_cli_subcmd() {
    local subcmd=$1
    local out
    out=$("$ZNC" "$subcmd" --format=jsonl) || return 1
    assert_jsonl_lines "$out" 1 "$subcmd jsonl" || return 1
    assert_cli_fail_closed "$subcmd unknown flag" "" "$subcmd" --bogus-ci-flag || return 1
}

# ── Wave 6B: Unseen Workloads (Section 17 Held-Out Generalization) ───────────

check_wave6b_telemetry() {
    compile_and_run_zag \
        "unseen_telemetry_fusion" \
        "tests/unseen_telemetry_fusion.zag" \
        "unseen-telemetry-fusion checks=7 fail=0" \
        --no-analyze
}

check_wave6b_packet_filter() {
    compile_and_run_zag \
        "unseen_packet_filter" \
        "tests/unseen_packet_filter.zag" \
        "unseen-packet-filter checks=8 fail=0" \
        --no-analyze
}

check_wave6b_stencil() {
    compile_and_run_zag \
        "unseen_stencil_adapt" \
        "tests/unseen_stencil_adapt.zag" \
        "unseen-stencil-adapt checks=12 fail=0" \
        --no-analyze
}

check_wave6b_proof_bundle() {
    compile_and_run_zag \
        "unseen_workloads_proof" \
        "tests/unseen_workloads_proof.zag" \
        "section17-unseen-workloads checks=11 fail=0" \
        --no-analyze
}

# ── Wave 7A: Performance-First Freedom-Space ZIR Pass ────────────────────────

check_wave7a_zir_freedom_pass() {
    [ -f selfhost/zir_freedom_pass.zag ] || { echo "missing selfhost/zir_freedom_pass.zag"; return 1; }
    compile_and_run_zag \
        "zir_freedom_pass_test" \
        "tests/zir_freedom_pass_test.zag" \
        "v2-zir-freedom-pass pass=11 fail=0" \
        --no-analyze
}

# ── Wave 8B: Constructive Zero-Rule Derivation Engine ────────────────────────

check_wave8b_derive() {
    local engine="selfhost/freedom_derive.zag"
    local doc="docs/MATHEMATICS_OF_FREEDOM_CONSTRUCTIVE.md"
    [ -f "$engine" ] || { echo "missing $engine"; return 1; }
    [ -f "$doc" ] || { echo "missing $doc"; return 1; }
    if ! grep -Fq 'supplied_rewrite_rules = 0' "$engine"; then
        echo "ProvenanceLedger zero-rule invariant missing in $engine"
        return 1
    fi
    if grep -Eq 'fn[[:space:]]+rule_table|handcoded_rules|x \* 2 ->|x \* 3 ->' "$engine"; then
        echo "forbidden hardcoded rewrite rule table detected in $engine"
        return 1
    fi
    compile_and_run_zag \
        "freedom_derive_test" \
        "tests/freedom_derive_test.zag" \
        "wave8b freedom_derive_test passed: supplied_rules=0 supplied_primitives=9"
}

# ── Wave 8C: Microarchitectural Performance-First Cost Model ─────────────────

check_wave8c_microarch() {
    local model="selfhost/freedom_microarch.zag"
    [ -f "$model" ] || { echo "missing $model"; return 1; }
    local sym
    for sym in \
        ARCH_X86_ZEN5 ARCH_X86_GOLDEN_COVE ARCH_ARM64_NEOVERSE_V2 \
        ARCH_VULKAN_IGPU ARCH_VULKAN_DGPU MicroarchProfile MaDag \
        ma_evaluate_dag ma_evaluate_parallel_workload ma_compare_candidates \
        OBJ_PERF_FIRST OBJ_SIZE_FIRST OBJ_ENERGY_FIRST OBJ_REALTIME_WCET \
        MaCalibration ma_calib_report; do
        if ! grep -Fq "$sym" "$model"; then
            echo "required Wave 8C symbol missing from $model: $sym"
            return 1
        fi
    done
    compile_and_run_zag \
        "freedom_microarch_test" \
        "tests/freedom_microarch_test.zag" \
        "freedom_microarch: pass=29 fail=0"
}

# ── Wave 8D: Compositional Spec-to-Impl Synthesis & Trusted Proof Kernel ─────

check_wave8d_spec_synth() {
    local synth="selfhost/freedom_spec_synth.zag"
    [ -f "$synth" ] || { echo "missing $synth"; return 1; }
    if grep -Eq '(^|[^0-9A-Za-z_])(5552|360)([^0-9A-Za-z_]|$)' "$synth"; then
        echo "hardcoded chunk bound (5552 or 360) detected in $synth"
        return 1
    fi
    local kernel_lines
    kernel_lines=$(awk '
        /=== BEGIN TRUSTED PROOF KERNEL ===/ { in_k = 1; next }
        /=== END TRUSTED PROOF KERNEL ===/   { in_k = 0; next }
        in_k && $0 !~ /^[[:space:]]*$/ && $0 !~ /^[[:space:]]*\/\// { c++ }
        END { print c + 0 }
    ' "$synth")
    if [ "$kernel_lines" -lt 80 ] || [ "$kernel_lines" -gt 180 ]; then
        echo "trusted proof kernel size ($kernel_lines lines) outside compact bound [80, 180]"
        return 1
    fi
    local rule
    for rule in PR_REFL PR_SYMM PR_TRANS PR_CONG PR_MOD_DEFER \
        PR_AFFINE_FOLD_SPLIT PR_MONOID_ASSOC PR_LAYOUT_BIJECTION PR_MAY_TOLERANCE; do
        if ! grep -Fq "$rule" "$synth"; then
            echo "missing proof rule $rule in $synth"
            return 1
        fi
    done
    compile_and_run_zag \
        "freedom_spec_synth_test" \
        "tests/freedom_spec_synth_test.zag" \
        "ALL WAVE 8D TESTS PASSED" \
        --no-analyze
}

# ── Wave 9A: Live Ordinary-Compilation Freedom-Pass Integration ──────────────

check_wave9a_integration() {
    ZNC="$ZNC" bash tests/run_freedom_integration.sh
}


# ── Wave 10A/10B/10C: Autonomous Discovery, Unified Synergy & Equiv Rattle ───

check_wave10a_ablation() {
    [ -f docs/WAVE10_KNOWLEDGE_AUDIT.md ] || { echo "missing docs/WAVE10_KNOWLEDGE_AUDIT.md"; return 1; }
    [ -f selfhost/freedom_ablation_discover.zag ] || { echo "missing selfhost/freedom_ablation_discover.zag"; return 1; }
    ZNC="$ZNC" bash tests/run_wave10_ablation.sh
}

check_wave10b_synergy() {
    [ -f docs/WAVE10_UNIFIED_SYNERGY.md ] || { echo "missing docs/WAVE10_UNIFIED_SYNERGY.md"; return 1; }
    [ -f selfhost/freedom_unified_synergy.zag ] || { echo "missing selfhost/freedom_unified_synergy.zag"; return 1; }
    ZNC="$ZNC" bash tests/run_wave10_synergy.sh
}

check_wave10c_equiv_rattle() {
    [ -f docs/WAVE10_RATTLE_EQUIVALENT_METHODOLOGY.md ] || { echo "missing docs/WAVE10_RATTLE_EQUIVALENT_METHODOLOGY.md"; return 1; }
    local report_dir="${WAVE10C_REPORT_DIR:-}"
    if [ -z "$report_dir" ]; then
        report_dir=$(mktemp -d "${TMPDIR:-/tmp}/zag-wave10c-report.XXXXXX")
    fi
    mkdir -p "$report_dir"
    echo "Wave 10C smoke report (retained): $report_dir"
    bash tests/test_wave10c_reporting.sh || return 1
    bash benchmarks/rattle-head-to-head/run_equivalent_head_to_head.sh --znc "$ZNC" --runs 3 --out "$report_dir/wave10c_equiv_report.md"
}

# ═════════════════════════════════════════════════════════════════════════════
# Execute Full Freedom-Space & Wave 5–8 CI Scorecard
# ═════════════════════════════════════════════════════════════════════════════

echo "── Freedom-Space & Wave 5–8 executable CI gate ($ZNC) ──"

run_component "Wave 5A: Freedom-Space E-Graph Core & Proof Verifier" check_wave5a_egraph
run_component "Wave 5B: Algorithm & Representation Discovery Engine" check_wave5b_algo_synth
run_component "Wave 5C: Verified Law Discovery & O(1) ZFL1 Table" check_wave5c_laws
run_component "Wave 5D: Hardware-Adaptive ZFS1 Capsule & Specializer" check_wave5d_adapt

run_component "Wave 6A: CLI znc freedom-laws (--verify --format=jsonl)" check_wave6a_cli_laws
run_component "Wave 6A: CLI znc freedom-discover (city/prefix/tiny JSONL)" check_wave6a_cli_discover
run_component "Wave 6A: CLI znc freedom-adapt (avx2 + realtime GPU guard)" check_wave6a_cli_adapt
run_component "Wave 6A: CLI fail-closed invalid-flag & bounds rejection" check_wave6a_cli_fail_closed

# Automatically exercise future freedom-* CLI subcommands once wired into znc --help.
ZNC_HELP_CACHE=$("$ZNC" --help 2>/dev/null || true)
for opt_subcmd in freedom-derive freedom-microarch freedom-synth; do
    if printf '%s\n' "$ZNC_HELP_CACHE" | grep -Fq "znc $opt_subcmd"; then
        run_component "Wave 6A+: CLI znc $opt_subcmd (JSONL + fail-closed)" check_optional_cli_subcmd "$opt_subcmd"
    fi
done

run_component "Wave 6B: Unseen Telemetry Fusion (unseen_telemetry_fusion.zag)" check_wave6b_telemetry
run_component "Wave 6B: Unseen Packet Filter (unseen_packet_filter.zag)" check_wave6b_packet_filter
run_component "Wave 6B: Unseen Stencil Adapt (unseen_stencil_adapt.zag)" check_wave6b_stencil
run_component "Wave 6B: Unseen Workloads Unified Proof Bundle" check_wave6b_proof_bundle
if [ -f tests/freedom_unseen_workloads_test.zag ]; then
    run_component "Wave 6B: Unified Unseen Workloads Test" \
        compile_and_run_zag "freedom_unseen_workloads_test" "tests/freedom_unseen_workloads_test.zag" "" --no-analyze
fi

run_component "Wave 7A: Performance-First Freedom-Space ZIR Pass" check_wave7a_zir_freedom_pass
run_component "Wave 8B: Constructive Zero-Rule Derivation Engine" check_wave8b_derive
run_component "Wave 8C: Microarchitectural Performance-First Cost Model" check_wave8c_microarch
run_component "Wave 8D: Compositional Spec-to-Impl Synthesis & Proof Kernel" check_wave8d_spec_synth

if [ -f tests/run_freedom_integration.sh ]; then
    run_component "Wave 9A: Live Ordinary-Compilation Freedom Integration" check_wave9a_integration
elif [ "${ZAG_REQUIRE_FREEDOM_INTEGRATION:-0}" = "1" ]; then
    echo "  XX  Wave 9A: tests/run_freedom_integration.sh missing (required)" >&2
    FAIL=$((FAIL + 1))
else
    echo "  --  Wave 9A: tests/run_freedom_integration.sh not present yet (auto-enabled once Wave 9A lands)"
    SKIP=$((SKIP + 1))
fi


if [ -f tests/run_wave10_ablation.sh ]; then
    run_component "Wave 10A: Knowledge Audit, Progressive Ablation & Novel Discovery" check_wave10a_ablation
fi
if [ -f tests/run_wave10_synergy.sh ]; then
    run_component "Wave 10B: Unified 5-Pillar Synergy & 3 Integrated Programs" check_wave10b_synergy
fi
if [ -f benchmarks/rattle-head-to-head/run_equivalent_head_to_head.sh ]; then
    run_component "Wave 10C: Equivalent-Workload Smoke (not a comparison verdict)" check_wave10c_equiv_rattle
fi

echo "════ freedom-ci-gate pass=$PASS fail=$FAIL skip=$SKIP ════"
[ "$FAIL" -eq 0 ]
