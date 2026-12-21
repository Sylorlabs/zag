#!/usr/bin/env bash
# tests/run_v2_freedom_cli.sh — Wave 6A end-to-end CLI verification for:
#   - `znc freedom-laws [--verify] [--format=jsonl]`
#   - `znc freedom-discover [--workload=city|prefix|tiny] [--format=jsonl]`
#   - `znc freedom-adapt [--target=sse2|avx2|avx512|arm64|vk-igpu|vk-dgpu] [--rows=N] [--realtime] [--format=jsonl]`
#
# Pure Zag + bash (no daemon, no network, no external runtime required).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ZNC="${ZNC:-$ROOT/znc}"

export ZAG_NO_ZAGD=1

if [[ ! -x "$ZNC" ]]; then
  echo "XX znc binary not found or not executable: $ZNC" >&2
  exit 1
fi

PASS=0
FAIL=0

ok() {
  echo "  ok  $1"
  PASS=$((PASS + 1))
}

fail() {
  echo "  XX  $1" >&2
  FAIL=$((FAIL + 1))
}

assert_contains() {
  local haystack="$1"
  local needle="$2"
  local label="$3"
  if printf '%s\n' "$haystack" | grep -Fq -- "$needle"; then
    ok "$label"
  else
    fail "$label (missing: $needle)"
  fi
}

assert_jsonl_lines() {
  local payload="$1"
  local min_lines="$2"
  local label="$3"
  local count=0
  local bad=0
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    count=$((count + 1))
    if [[ "$line" != \{*\} ]]; then
      bad=1
    fi
  done <<< "$payload"
  if [[ "$bad" -eq 0 && "$count" -ge "$min_lines" ]]; then
    ok "$label ($count JSONL lines)"
  else
    fail "$label (count=$count bad=$bad)"
  fi
}

assert_fail_closed() {
  local label="$1"
  local expected_err="$2"
  shift 2
  local err_out=""
  local rc=0
  err_out="$("$ZNC" "$@" 2>&1 >/dev/null)" || rc=$?
  if [[ "$rc" -ne 0 ]] && printf '%s\n' "$err_out" | grep -Fq -- "$expected_err"; then
    ok "$label (exit=$rc)"
  else
    fail "$label (exit=$rc, stderr=$err_out)"
  fi
}

echo "════ v2-freedom-cli: testing $ZNC ════"

# 1. Help text registration
HELP_OUT="$("$ZNC" --help)"
assert_contains "$HELP_OUT" "znc freedom-laws" "help lists freedom-laws"
assert_contains "$HELP_OUT" "znc freedom-discover" "help lists freedom-discover"
assert_contains "$HELP_OUT" "znc freedom-adapt" "help lists freedom-adapt"

# 2. `znc freedom-laws` (text + verified JSONL + determinism)
LAWS_TXT="$("$ZNC" freedom-laws)"
assert_contains "$LAWS_TXT" "znc freedom-laws: ok" "freedom-laws text ok"
assert_contains "$LAWS_TXT" "laws_verified     : 35" "freedom-laws verifies 35 laws"
assert_contains "$LAWS_TXT" "4112 bytes" "freedom-laws packs 4112-byte ZFL1 table"
assert_contains "$LAWS_TXT" "seal=verified" "freedom-laws verifies ZFL1 seal"
assert_contains "$LAWS_TXT" "ambiguity_witness" "freedom-laws reports ambiguity witness"

LAWS_JSONL_1="$("$ZNC" freedom-laws --verify --format=jsonl)"
LAWS_JSONL_2="$("$ZNC" freedom-laws --verify --format=jsonl)"
assert_jsonl_lines "$LAWS_JSONL_1" 1 "freedom-laws --verify --format=jsonl valid JSONL"
assert_contains "$LAWS_JSONL_1" '"kind":"freedom_laws_summary"' "freedom-laws JSONL kind"
assert_contains "$LAWS_JSONL_1" '"verified_mode":true' "freedom-laws JSONL verified_mode"
assert_contains "$LAWS_JSONL_1" '"laws_verified":35' "freedom-laws JSONL 35 laws"
assert_contains "$LAWS_JSONL_1" '"table_bytes":4112' "freedom-laws JSONL 4112 bytes"
assert_contains "$LAWS_JSONL_1" '"seal_verified":true' "freedom-laws JSONL seal verified"
if [[ "$LAWS_JSONL_1" == "$LAWS_JSONL_2" ]]; then
  ok "freedom-laws deterministic across repeated invocations"
else
  fail "freedom-laws output differed across repeated invocations"
fi

# 3. `znc freedom-discover` (text + JSONL + workload flipping + sat_i8 counterexample)
DISC_CITY_TXT="$("$ZNC" freedom-discover --workload=city)"
assert_contains "$DISC_CITY_TXT" "znc freedom-discover (workload=city): ok" "freedom-discover city text ok"
assert_contains "$DISC_CITY_TXT" "window_cancel  : rolling" "freedom-discover selects rolling window"
assert_contains "$DISC_CITY_TXT" "rolling=-73 vs direct=0" "freedom-discover emits sat_i8 counterexample (-73 vs 0)"
assert_contains "$DISC_CITY_TXT" "4 passes -> 1 pass" "freedom-discover fuses 4 monoid passes to 1"
assert_contains "$DISC_CITY_TXT" "layout=soa_split scan=swar_8byte_word" "freedom-discover city selects SoA + swar_8byte_word"
assert_contains "$DISC_CITY_TXT" "egraph_proof   : verified" "freedom-discover verifies E-Graph certificate"

DISC_CITY_JSONL="$("$ZNC" freedom-discover --workload=city --format=jsonl)"
DISC_PREFIX_JSONL="$("$ZNC" freedom-discover --workload=prefix --format=jsonl)"
DISC_TINY_JSONL="$("$ZNC" freedom-discover --workload=tiny --format=jsonl)"

assert_jsonl_lines "$DISC_CITY_JSONL" 5 "freedom-discover city JSONL lines"
assert_jsonl_lines "$DISC_PREFIX_JSONL" 5 "freedom-discover prefix JSONL lines"
assert_jsonl_lines "$DISC_TINY_JSONL" 5 "freedom-discover tiny JSONL lines"

assert_contains "$DISC_CITY_JSONL" '"ce_rolling":-73,"ce_direct":0' "freedom-discover JSONL sat_i8 counterexample"
assert_contains "$DISC_CITY_JSONL" '"workload":"city","layout":"soa_split","scan_strategy":"swar_8byte_word"' "workload=city -> swar_8byte_word"
assert_contains "$DISC_PREFIX_JSONL" '"workload":"prefix","layout":"soa_split","scan_strategy":"prefix_skip_hash"' "workload=prefix flips -> prefix_skip_hash"
assert_contains "$DISC_TINY_JSONL" '"workload":"tiny","layout":"aos","scan_strategy":"scalar_byte"' "workload=tiny flips -> aos + scalar_byte"

# 4. `znc freedom-adapt` (936-byte ZFS1 capsule + targets + --realtime GPU blocking)
ADAPT_SSE2_TXT="$("$ZNC" freedom-adapt --target=sse2 --rows=1000)"
assert_contains "$ADAPT_SSE2_TXT" "znc freedom-adapt: ok" "freedom-adapt sse2 text ok"
assert_contains "$ADAPT_SSE2_TXT" "936 bytes (verified=true)" "freedom-adapt verifies 936-byte ZFS1 capsule"
assert_contains "$ADAPT_SSE2_TXT" "selected_target : x86_sse2" "freedom-adapt sse2 selects x86_sse2"

ADAPT_AVX512="$("$ZNC" freedom-adapt --target=avx512 --rows=1000 --format=jsonl)"
assert_jsonl_lines "$ADAPT_AVX512" 9 "freedom-adapt avx512 JSONL lines"
assert_contains "$ADAPT_AVX512" '"kind":"zfs1_capsule","bytes":936,"verified":true' "freedom-adapt JSONL capsule verified"
assert_contains "$ADAPT_AVX512" '"selected_target":"x86_avx512"' "freedom-adapt avx512 selects x86_avx512"

ADAPT_ARM64="$("$ZNC" freedom-adapt --target=arm64 --rows=1000 --format=jsonl)"
assert_contains "$ADAPT_ARM64" '"selected_target":"arm64_neon"' "freedom-adapt arm64 selects arm64_neon"

ADAPT_DGPU="$("$ZNC" freedom-adapt --target=vk-dgpu --rows=1000 --format=jsonl)"
assert_contains "$ADAPT_DGPU" '"selected_target":"gpu_vulkan_discrete"' "freedom-adapt vk-dgpu selects discrete GPU at rows=1000"
assert_contains "$ADAPT_DGPU" '"used_fallback":false' "freedom-adapt vk-dgpu uses specialized variant without realtime"

ADAPT_DGPU_RT="$("$ZNC" freedom-adapt --target=vk-dgpu --rows=1000 --realtime --format=jsonl)"
assert_contains "$ADAPT_DGPU_RT" '"selected_target":"portable_baseline"' "freedom-adapt vk-dgpu --realtime falls back to portable_baseline"
assert_contains "$ADAPT_DGPU_RT" '"used_fallback":true' "freedom-adapt vk-dgpu --realtime sets used_fallback=true"
assert_contains "$ADAPT_DGPU_RT" '"reason":"realtime_forbids_gpu_or_blocking"' "freedom-adapt vk-dgpu --realtime records GPU block reason"

ADAPT_IGPU_RT="$("$ZNC" freedom-adapt --target=vk-igpu --rows=1000 --realtime --format=jsonl)"
assert_contains "$ADAPT_IGPU_RT" '"selected_target":"portable_baseline"' "freedom-adapt vk-igpu --realtime blocks integrated GPU"
assert_contains "$ADAPT_IGPU_RT" '"reason":"realtime_forbids_gpu_or_blocking"' "freedom-adapt vk-igpu --realtime records GPU block reason"

# 5. Negative fail-closed tests (invalid flags, invalid workloads, invalid targets, invalid rows)
assert_fail_closed "freedom-laws rejects unknown flag" "unknown_flag" freedom-laws --bogus
assert_fail_closed "freedom-laws rejects invalid format" "invalid_format" freedom-laws --format=xml
assert_fail_closed "freedom-discover rejects invalid workload" "invalid_workload" freedom-discover --workload=bogus
assert_fail_closed "freedom-discover rejects unknown flag" "unknown_flag" freedom-discover --bogus
assert_fail_closed "freedom-adapt rejects invalid target" "invalid_target" freedom-adapt --target=cuda
assert_fail_closed "freedom-adapt rejects rows=0" "invalid_rows" freedom-adapt --rows=0
assert_fail_closed "freedom-adapt rejects negative rows" "invalid_rows" freedom-adapt --rows=-5
assert_fail_closed "freedom-adapt rejects non-numeric rows" "invalid_rows" freedom-adapt --rows=abc
assert_fail_closed "freedom-adapt emits structured JSONL error on unknown flag" '"kind":"freedom_cli_error"' freedom-adapt --bogus --format=jsonl

echo "════ v2-freedom-cli: $PASS passed, $FAIL failed ════"
[[ "$FAIL" -eq 0 ]]
