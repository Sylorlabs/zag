#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

STATIC_ONLY=0
if [ "${1:-}" = "--static-only" ]; then
    STATIC_ONLY=1
fi

SYNTH_FILE="selfhost/freedom_spec_synth.zag"
TEST_FILE="tests/freedom_spec_synth_test.zag"

# 1. Verify required Wave 8D pure-Zag files exist
test -f "$SYNTH_FILE"
test -f "$TEST_FILE"

# 2. Constructive synthesis guard: ZERO hardcoded Adler-32 (5552) or Fletcher-32 (360)
#    chunk limits inside the synthesizer or trusted proof kernel.
if grep -Eq '\b(5552|360)\b' "$SYNTH_FILE"; then
    echo "ERROR: hardcoded chunk bound (5552 or 360) detected in $SYNTH_FILE" >&2
    exit 1
fi

# 3. Trusted Proof Kernel compactness audit (between BEGIN/END markers)
kernel_lines=$(awk '
    /=== BEGIN TRUSTED PROOF KERNEL ===/ { in_k = 1; next }
    /=== END TRUSTED PROOF KERNEL ===/   { in_k = 0; next }
    in_k && $0 !~ /^[[:space:]]*$/ && $0 !~ /^[[:space:]]*\/\// { c++ }
    END { print c + 0 }
' "$SYNTH_FILE")
echo "Trusted proof kernel non-empty code lines: $kernel_lines"
if [ "$kernel_lines" -lt 80 ] || [ "$kernel_lines" -gt 180 ]; then
    echo "ERROR: trusted proof kernel size ($kernel_lines lines) outside expected compact range [80, 180]" >&2
    exit 1
fi

# 4. Verify all 9 proof rules are implemented in the kernel
for rule in PR_REFL PR_SYMM PR_TRANS PR_CONG PR_MOD_DEFER PR_AFFINE_FOLD_SPLIT PR_MONOID_ASSOC PR_LAYOUT_BIJECTION PR_MAY_TOLERANCE; do
    if ! grep -q "$rule" "$SYNTH_FILE"; then
        echo "ERROR: missing proof rule $rule in $SYNTH_FILE" >&2
        exit 1
    fi
done

if [ "$STATIC_ONLY" -eq 1 ]; then
    echo "freedom_spec_synth static guardrails: PASS"
    exit 0
fi

# 5. Compile and execute the pure-Zag Wave 8D test binary
compiler="${ZNC:-./znc}"
if [ ! -x "$compiler" ]; then
    echo "ERROR: Zag compiler not executable at $compiler (set ZNC=/path/to/znc or pass --static-only)" >&2
    exit 1
fi

tmp=$(mktemp -d /tmp/zag-freedom-spec-synth.XXXXXX)
trap 'rm -rf "$tmp"' EXIT

"$compiler" "$TEST_FILE" -o "$tmp/freedom_spec_synth_test" \
    --no-zagd --no-analyze --no-foreground-cache >/dev/null
"$tmp/freedom_spec_synth_test" | tee "$tmp/run.log"
grep -q 'ALL WAVE 8D TESTS PASSED' "$tmp/run.log"

echo "freedom_spec_synth: PASS (pure Zag compile + universal proof kernel + multi-impl + held-out)"
