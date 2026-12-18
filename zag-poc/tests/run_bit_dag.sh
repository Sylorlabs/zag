#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
compiler=${ZNC:-"$PWD/znc"}
ZAG_NO_ZAGD=1 "$compiler" tests/bit_dag_oracle.zag --no-analyze --no-zagd --no-foreground-cache -o "$work/oracle"
"$work/oracle"
echo 'PASS bit DAG: 256 partial specifications, 9 instruction pairs, certificate tampering and flag barriers'
