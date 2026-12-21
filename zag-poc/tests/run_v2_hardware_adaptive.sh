#!/usr/bin/env bash
# Wave 5D: Hardware-Adaptive Portable Freedom-Space Capsule (ZFS1) &
# Deterministic Target Specializer verification runner.
#
# Scope note:
#   Compiles and executes the pure-Zag deterministic capsule-verification and
#   target-specialization engine. Does not execute physical GPU kernels or
#   claim live GPU hardware benchmark results.
set -euo pipefail

cd "$(dirname "$0")/.."

ZNC=${ZNC:-}
case "$(uname -s):$(uname -m)" in
  Darwin:arm64) target=macos-arm64; ZNC=${ZNC:-"$PWD/znc-macos-arm64"} ;;
  Linux:x86_64|Linux:amd64) target=x86-64; ZNC=${ZNC:-"$PWD/znc"} ;;
  *) echo "v2 hardware-adaptive test: unsupported host $(uname -s):$(uname -m)" >&2; exit 2 ;;
esac

case "$ZNC" in
  /*) ;;
  *) ZNC="$PWD/${ZNC#./}" ;;
esac

if [ ! -x "$ZNC" ]; then
  echo "v2 hardware-adaptive test: missing compiler executable: $ZNC" >&2
  exit 2
fi

tmp=$(mktemp -d "${TMPDIR:-/tmp}/zag-v2-hw-adapt.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

build_args=(--no-zagd --no-analyze --no-foreground-cache)
if [ "$target" = "macos-arm64" ]; then
  build_args+=(--target macos-arm64)
fi

if ! "$ZNC" tests/freedom_adapt_test.zag "${build_args[@]}" -o "$tmp/freedom_adapt_test" >"$tmp/build.log" 2>&1; then
  echo "XX v2 hardware-adaptive: compilation failed" >&2
  cat "$tmp/build.log" >&2
  exit 1
fi

if [ ! -x "$tmp/freedom_adapt_test" ]; then
  echo "XX v2 hardware-adaptive: compiler produced no executable" >&2
  exit 1
fi

"$tmp/freedom_adapt_test" | tee "$tmp/run.log"

if ! grep -q '^v2-hardware-adaptive checks=22 fail=0$' "$tmp/run.log"; then
  echo "XX v2 hardware-adaptive: unexpected summary line" >&2
  exit 1
fi

# Verify emitted JSONL report blocks are valid JSONL if python3 is present
if command -v python3 >/dev/null 2>&1; then
  python3 - "$tmp/run.log" <<'PYEOF'
import json, sys
lines = open(sys.argv[1], encoding="utf-8").read().splitlines()
in_block = False
parsed = 0
for line in lines:
    if line.startswith("BEGIN_JSONL_SAMPLE_"):
        in_block = True
        continue
    if line.startswith("END_JSONL_SAMPLE_"):
        in_block = False
        continue
    if in_block:
        obj = json.loads(line)
        assert "kind" in obj, f"missing kind in {line}"
        parsed += 1
assert parsed >= 10, f"expected >= 10 JSONL lines, got {parsed}"
print(f"  ok  jsonl-schema-validation ({parsed} lines parsed as valid JSONL)")
PYEOF
fi

echo "PASS v2-hardware-adaptive (deterministic capsule & target specialization verified; no physical GPU execution claimed)"
