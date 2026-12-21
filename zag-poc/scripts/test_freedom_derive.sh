#!/usr/bin/env bash
# scripts/test_freedom_derive.sh — Wave 8B Constructive Derivation Test Gate.
#
# Verifies:
#   1. Pure-Zag / zero-hardcoded-rule provenance hygiene on selfhost/freedom_derive.zag.
#   2. Native compilation and execution of tests/freedom_derive_test.zag via znc.
#   3. Zero supplied rewrite rules and 100% universal algebraic certification output.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

ENGINE_FILE="${ROOT_DIR}/selfhost/freedom_derive.zag"
TEST_FILE="${ROOT_DIR}/tests/freedom_derive_test.zag"
DOC_FILE="${ROOT_DIR}/docs/MATHEMATICS_OF_FREEDOM_CONSTRUCTIVE.md"

echo "[wave8b] Checking required Wave 8B files..."
for f in "${ENGINE_FILE}" "${TEST_FILE}" "${DOC_FILE}"; do
    if [ ! -f "${f}" ]; then
        echo "FAIL: missing expected file: ${f}" >&2
        exit 1
    fi
done

echo "[wave8b] Checking pure-Zag & zero-hardcoded-rule hygiene..."
if ! grep -q 'supplied_rewrite_rules = 0' "${ENGINE_FILE}"; then
    echo "FAIL: ProvenanceLedger zero-rule invariant missing in ${ENGINE_FILE}" >&2
    exit 1
fi
if grep -qE 'fn[[:space:]]+rule_table|handcoded_rules|x \* 2 ->|x \* 3 ->' "${ENGINE_FILE}"; then
    echo "FAIL: detected forbidden hardcoded rewrite rule table in ${ENGINE_FILE}" >&2
    exit 1
fi

# Locate native znc compiler binary
ZNC_BIN="${ZNC:-}"
if [ -z "${ZNC_BIN}" ]; then
    for cand in "${ROOT_DIR}/build/znc" "${ROOT_DIR}/znc" "${ROOT_DIR}/selfhost/native/znc"; do
        if [ -x "${cand}" ]; then
            ZNC_BIN="${cand}"
            break
        fi
    done
fi
if [ -z "${ZNC_BIN}" ] && command -v znc >/dev/null 2>&1; then
    ZNC_BIN="$(command -v znc)"
fi

if [ -z "${ZNC_BIN}" ] || [ ! -x "${ZNC_BIN}" ]; then
    echo "FAIL: znc compiler binary not found (set ZNC=/path/to/znc or build znc first)" >&2
    exit 1
fi

TMP_DIR="$(mktemp -d)"
cleanup() {
    rm -rf "${TMP_DIR}"
}
trap cleanup EXIT

OUT_BIN="${TMP_DIR}/freedom_derive_test"

echo "[wave8b] Compiling ${TEST_FILE} with ${ZNC_BIN}..."
"${ZNC_BIN}" "${TEST_FILE}" -o "${OUT_BIN}"

echo "[wave8b] Executing ${OUT_BIN}..."
RUN_OUT="$("${OUT_BIN}")"
echo "${RUN_OUT}"

if ! printf '%s\n' "${RUN_OUT}" | grep -q 'wave8b freedom_derive_test passed: supplied_rules=0 supplied_primitives=9'; then
    echo "FAIL: unexpected test output from ${OUT_BIN}" >&2
    exit 1
fi

echo "[wave8b] PASS: all Wave 8B constructive derivation checks succeeded."
