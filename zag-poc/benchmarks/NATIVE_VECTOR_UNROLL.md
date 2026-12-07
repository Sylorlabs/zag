# Four-way native vector reductions

The AVX2 and AVX-512 integer sum now use four independent vector registers
for each full group of four vectors. The loop uses memory-operand
`vpaddq`. The original scalar tail follows a single-vector cleanup loop
for zero through three complete vectors. The scalar and SSE2 paths use their
previous instruction streams.

Let `L` be the number of i32 values in one vector, `E` the existing
signed full-vector limit, and `G = E & -(4*L)`. For a nonnegative limit,
`G <= E` and all four windows in a group fit below `G`. The cleanup loop
covers `[G, E)` in complete vectors. The existing signed checks cause a
negative or zero bound to skip all reads. Each lane addition wraps modulo
2^64. Taking its low 32 bits commutes with addition, so the final fold
produces the source's modulo-2^32 sum even when the upper words contain
padding.

## Measured

AMD EPYC 9V74, Linux x86-64, logical CPU 3. Each executable checked its
sum on every run. These are medians of 35 randomized, interleaved timings
after two warm-up rounds. All rows use the same values and 8-byte layout.
The register-carry compiler from `3126445` is the baseline.

| Executable | 16 KiB | 32 MiB |
| --- | ---: | ---: |
| Register-carry AVX2 | 21.38 ms | 31.58 ms |
| Four-accumulator AVX2 | 11.50 ms | 32.10 ms |
| Register-carry AVX-512 | 17.61 ms | 32.93 ms |
| Four-accumulator AVX-512 | 12.00 ms | 33.91 ms |
| Matched GCC 14.2 | 11.56 ms | 28.63 ms |
| Matched Goose AOT via GCC | 11.62 ms | 29.29 ms |
| Matched Rust LLVM word sum, AVX2 | 11.76 ms | 28.35 ms |

The new loop won all 35 cache-fit comparisons against the corresponding
register-carry width. The matched GCC, Goose, Rust, and new AVX2 timing
ranges overlapped there. The 32 MiB comparison showed no measured
speedup. Both new widths had a paired median of 0.991 times the baseline
throughput, with overlapping 10th–90th-percentile intervals.

The assembly investigation also linked the kernels into one runner using
one shared file mapping. There the fastest four-accumulator kernels
took 9.93 ms for AVX2 at 16 KiB and 23.21 ms for AVX-512 at 32 MiB.
Separate executables showed no corresponding large-input gain. The native
results above use end-to-end standalone executables.

## Reproduce

Use the focused driver and command sequence in
[NATIVE_VECTOR_RESULTS.md](NATIVE_VECTOR_RESULTS.md). Set the baseline
worktree to `31264454359e77606cd2879c95d1690e87c045c5`, build the
candidate driver from this branch, and run the benchmark script with
`--runs 35`. That reproduces the baseline, candidate, and GCC rows;
Goose and Rust use independently compiled word-stride kernels from the
cross-toolchain experiment.

The focused driver passed scalar, SSE2, AVX2 and AVX-512 equivalents,
including the two-loop signed-initial-value cases. The measured scalar and
SSE2 outputs matched the baseline binaries byte for byte. The GNU
assembler oracle covers the fused VEX and EVEX encodings, including high
registers, compressed displacements, and an uncompressible displacement.
The assembly probe exercised lengths 1 through 259 at all eight byte
alignments next to a guard page, plus zero and negative trip counts.
A full CLI fixed-point bootstrap was outside this experiment.
