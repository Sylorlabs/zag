# Native x86-64 integer reductions

The existing vector pipeline generated wrong AVX-512 results on this host.
Both benchmark sizes failed their checksum. The aligned-bound fix alone
still failed the first full eight-element check. A separate generated
machine-code fixture summed the words 1 through 8 to 0. With the corrected
encoder and fold it returned 36.

Three changes address the evaluated path.

- The vectorizer rounds the signed bound down once and tests the induction
  variable against that bound. The earlier per-iteration addition could wrap at
  `INT_MAX`. The analysis leaves products, loops with an additional store,
  increment-before-load loops, and loops with a conditional nonzero start
  scalar. Before the change the pass accepted all four counterexamples.
- The EVEX register-extension bits, memory addressing, and chunk extraction
  operand order now match the ISA. AVX-512 folding restores the original
  pair sums before subsequent chunk extractions overwrite the scratch vector.
- Declared x86-64-v1 and v2 reductions use legacy SSE2 instructions. Their
  earlier 128-bit instruction stream used VEX, which requires AVX.

The expanded fixture returned 0 in scalar, SSE2, AVX2, and AVX-512 modes through
the focused self-hosted driver on the test host. The independent GNU assembler
byte witnesses for SSE2 and AVX-512 matched. These were focused native lowering
checks. A complete CLI fixed-point bootstrap was still pending.

## Measurements

Linux x86-64, AMD EPYC 9V74, taskset CPU 3, GCC 14.2.0
(`-O3 -march=native`). Two untimed warm-ups preceded 30 interleaved,
end-to-end executable runs. Each run had to exit successfully. The inputs
were deterministic random 32-bit values, and every executable checked the
same modulo-2^32 sum. The 8-byte version placed a nonzero padding word
between adjacent values. All native Zag rows use that layout.

| Implementation | 2,049 values × 131,072 | 4,194,307 values × 36 |
| --- | ---: | ---: |
| Before, scalar | 784.5 ms | 440.5 ms |
| Before, 128-bit VEX | 413.7 ms | 223.2 ms |
| Before, AVX2 | 226.1 ms | 129.1 ms |
| Before, AVX-512 | Incorrect result | Incorrect result |
| Fixed, scalar | 788.5 ms | 447.3 ms |
| Fixed, SSE2 | 463.2 ms | 261.0 ms |
| Fixed, AVX2 | 227.6 ms | 129.6 ms |
| Fixed, AVX-512 | 228.7 ms | 130.4 ms |
| GCC, matched 8-byte stride | 11.5 ms | 36.0 ms |
| GCC, matched stride with 512-bit preference | 11.3 ms | 39.4 ms |
| GCC, dense 4-byte stride | 6.3 ms | 12.5 ms |

The SSE2 compatibility fix costs about 12% for the smaller workload and 17%
for the larger workload against the original AVX-capable 128-bit build on
this host. AVX2 timings stayed within 1% after the change. In the larger
workload the fixed AVX-512 build took 3.6 times as long as matched-layout GCC
and 10.5 times as long as dense C. The generated vector loop still
loads and stores its carries on the stack. The dense layout also halves the
bytes read per element.

## Reproduction

Use a Linux x86-64 host with AVX2 and AVX-512, Bash, Python 3, and GCC.
Run from the candidate tree's `zag-poc` directory. The focused driver runs
the checkout's ZIR verifier, vectorizer, direct native lowerer, machine-width
selection, register allocators, optimizers, and ELF encoder. Its mode argument
chooses a lane width directly. The complete CLI chooses the corresponding
widths with `--cpu=x86-64-v1`, `--cpu=x86-64-v3`, and
`--cpu=x86-64-v4`.

```sh
work=$(mktemp -d)
git worktree add --detach "$work/before" 0a20ca523a58f5137b8382c481ce239ac7df6dec
cp benchmarks/cases/vector_reduction_driver.zag \
  "$work/before/zag-poc/benchmarks/cases/"

./znc benchmarks/cases/vector_reduction_driver.zag -o "$work/fixed" \
  --no-zagd --no-analyze --no-foreground-cache
(
  cd "$work/before/zag-poc"
  ./znc benchmarks/cases/vector_reduction_driver.zag -o "$work/original" \
    --no-zagd --no-analyze --no-foreground-cache
)

for mode in scalar sse2 avx2 avx512; do
  "$work/fixed" tests/vectorize_equiv.zag "$work/equivalence-$mode" "$mode"
  "$work/equivalence-$mode" || exit "$?"
done

taskset -c 3 python3 benchmarks/run_vector_reduction.py \
  "$work/original" "$work/fixed" "$work/results" --runs 30
```

Select an available CPU if CPU 3 is outside the host's affinity mask.
The benchmark attaches the generated input to the reserved read-only ELF
data segment because the measured ZIR-direct path does not admit the
allocation and I/O operations needed to load the input at runtime. The
script records the compiler report, preflight exit status, exact command,
executable hash, raw wall times, percentiles, and affinity for each campaign.
