#!/usr/bin/env bash
# Runner control-flow regressions only (integrated from PR #85). Mock
# timings/witnesses are never reports of real compiler performance. All fixture
# output is isolated and removed.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
RUNNER="$ROOT/benchmarks/rattle-head-to-head/run_equivalent_head_to_head.sh"
D=$(mktemp -d)
trap 'rm -rf "$D"' EXIT
mkdir -p "$D/bin" "$D/rattle" "$D/source"
cat > "$D/bin/compiler" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
if [ "$1" = --version ]; then echo "fixture compiler"; exit 0; fi
wl=""
for a in "$@"; do
  case "$a" in *.zag|*.cpp) wl=$(basename "$a"); wl=${wl%.*};; esac
done
test -n "$wl"
out=""
cold=0
for a in "$@"; do [ "$a" != --no-foreground-cache ] || cold=1; done
while [ "$#" -gt 0 ]; do
  if [ "$1" = -o ]; then out="$2"; shift; fi
  shift
done
if [[ $(basename "$0") = znc && $cold = 0 && $FAIL_WARM = 1 ]]; then
  test -x "$out"
  echo "intentional warm failure with retained output" >&2
  exit 7
fi
{
  printf '#!/usr/bin/env bash\n'
  printf 'wl=%q\n' "$wl"
  cat <<'WITNESS'
case "$wl:$1" in
adler32_roundtrip:--verify|ray_tracer:--verify)
  echo "WORKLOAD=$wl MODE=verify OBLIGATIONS=4/4 VERIFIED=1";;
adler32_roundtrip:--bench)
  echo "WORKLOAD=adler32_roundtrip CHECKSUM=2040763344 BYTES=65536 VERIFIED=1";;
ray_tracer:--bench)
  echo "WORKLOAD=ray_tracer HITS=3395 CHECKSUM=150732844647733 RAYS=16384 VERIFIED=1";;
equiv_verify:*)
  echo "WORKLOAD=equiv_verify OBLIGATIONS=6/6 VERIFIED=1 DIGEST=31920043327567";;
*) exit 9;;
esac
WITNESS
} > "$out"
chmod +x "$out"
MOCK
cp "$D/bin/compiler" "$D/bin/znc"
cp "$D/bin/compiler" "$D/bin/g++"
chmod +x "$D/bin/znc" "$D/bin/g++"
printf '#!/bin/sh\nexit 0\n' > "$D/rattle/rattle"
chmod +x "$D/rattle/rattle"
export PATH="$D/bin:$PATH"
export ZAG_AUTO_BUILD_RATTLE=0
export FAIL_WARM=1
run() {
  local name="$1"; shift
  bash "$RUNNER" --znc "$D/bin/znc" --rattle-bin-dir "$D/rattle" \
    --rattle-source-dir "$D/source" --runs 1 --adler-iters 1 --ray-frames 1 \
    --verify-iters 1 --out "$D/$name.md" "$@"
}
if run failed; then echo "failed warm compile was accepted" >&2; exit 1; fi
awk -F '\t' '$2 ~ /^zag_/ {n++; if ($3 != "FAILED_WARM_COMPILE" || $5 != "N/A" || $8 != "N/A" || $10 != "N/A") bad=1} END {exit !(n==6 && !bad)}' "$D/failed.tsv"
test -s "$D/failed.tsv.adler32_roundtrip.zag_no_freedom.warm.stderr"
! grep -q 'ELF Byte Diff' "$D/failed.md"
export FAIL_WARM=0
run smoke
grep -q 'NO COMPLETE HEAD-TO-HEAD COMPARISON' "$D/smoke.md"
awk -F '\t' '$2=="rattle_source_build" && $3 ~ /^UNMEASURED/ {n++} END {exit !(n==3)}' "$D/smoke.tsv"
if run comparison --require-comparison; then echo "missing Rattle workloads accepted" >&2; exit 1; fi
test -s "$D/comparison.tsv"
grep -q 'NO COMPLETE HEAD-TO-HEAD COMPARISON' "$D/comparison.md"
for wl in adler32_roundtrip ray_tracer equiv_verify; do
  "$D/bin/g++" "$wl.cpp" -o "$D/rattle/${wl}_rattle"
done
run matched --require-comparison
grep -q "MATCHED RUNTIME ROWS COMPLETE" "$D/matched.md"
awk -F '\t' '$2=="rattle_source_build" && $3=="MEASURED" {n++} END {exit !(n==3)}' "$D/matched.tsv"
echo "PASS: failed warm compile and absent Rattle rows rejected; smoke explicit; matched fixture complete."
