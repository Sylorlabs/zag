#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

compiler=${ZNC:-./znc}
tmp=$(mktemp -d "${TMPDIR:-/tmp}/zag-unseen-s17.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

flags=(--no-zagd --no-analyze --no-foreground-cache)

run_suite() {
    local src=$1
    local name=$2
    local expected=$3
    echo "==> building $src"
    "$compiler" "$src" -o "$tmp/$name" "${flags[@]}" >"$tmp/$name.build.log" 2>&1 || {
        cat "$tmp/$name.build.log" >&2
        exit 1
    }
    echo "==> running $name"
    "$tmp/$name" | tee "$tmp/$name.run.log"
    grep -q "^${expected}$" "$tmp/$name.run.log" || {
        echo "FAIL: expected summary line '${expected}' not found for ${name}" >&2
        exit 1
    }
}

run_suite "tests/unseen_telemetry_fusion.zag" "unseen_telemetry_fusion" "unseen-telemetry-fusion checks=7 fail=0"
run_suite "tests/unseen_packet_filter.zag"    "unseen_packet_filter"    "unseen-packet-filter checks=8 fail=0"
run_suite "tests/unseen_stencil_adapt.zag"    "unseen_stencil_adapt"    "unseen-stencil-adapt checks=12 fail=0"
run_suite "tests/unseen_workloads_proof.zag"  "unseen_workloads_proof"  "section17-unseen-workloads checks=11 fail=0"

echo "PASS: Section 17 unseen-workload acceptance suite (all 3 unseen domains + unified proof bundle verified)"
