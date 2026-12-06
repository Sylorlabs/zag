# Zag native performance research

## Starting point

The first benchmark uses the existing 50-million-step, masked i32 recurrence in
`cases/loop_chain.zag`. The December 6 comparison ran standalone executables
on one logical CPU of an AMD EPYC 9V74 Linux x86-64 VM. It used 35 samples per
executable, with interleaved order and two warm-ups. Every run returned 0,
wrote `14333703\n` to stdout, and left stderr empty. The clock included process
startup.

| Compiler and build | Median | Middle 50% |
| --- | ---: | ---: |
| Tracked Zag seed at `0a20ca5`, `--cpu native` | 292.35 ms | 288.29–302.74 ms |
| GCC 14.2 C, `-O3 -march=native` | 45.29 ms | 44.27–46.20 ms |
| G++ 14.2 C++, `-O3 -march=native` | 44.78 ms | 42.81–46.32 ms |
| Goose `307aa5150a95`, default C toolchain | 45.23 ms | 44.64–46.02 ms |
| Goose `307aa5150a95`, standalone GCC `-O3 -march=native` | 45.36 ms | 44.66–46.84 ms |
| Rust 1.100.1, `-C opt-level=3 -C target-cpu=native` | 4.97 ms | 4.22–5.20 ms |
| Rust 1.100.1, also `-C overflow-checks=yes` | 4.88 ms | 4.15–5.11 ms |

The GCC and G++ executables were byte-identical. The Rust variants were also
byte-identical. Rust's LLVM 23.1.5 builds a new affine update for 25 original
steps and executes that update 2 million times. GCC's normal native build
retains the original 50 million updates. The tracked Zag seed uses repeated
sign-extension sequences and stack slots for both hot scalars. It materializes
the comparison as a boolean and then tests that value for the branch.

Compare compiler changes with a compiler rebuilt from the corresponding
source revision. The tracked seed is a deployment baseline. It predates
some features in the tree and cannot serve as the only compiler baseline.

The runtime-input fixture takes the initial state and iteration count as
arguments. Its matched references agreed with an independent iterative oracle
on 49 input pairs and rejected 12 malformed input sets. In a separate
35-sample campaign on the same VM during compiler builds, the 50-million-step
input took 672.78 ms in the tracked Zag seed, 101.92 ms in GCC C, 103.16 ms in
G++ C++, 101.37 ms in default Goose, 108.07 ms in GCC-native Goose, and
24.32 ms in default Rust. Rust with overflow checks took 168.47 ms for
the runtime-input loop. Default Rust fused eight updates per iteration
there, while the checked build used the original update. Compare times
within each campaign because the VM load differed.

An independent Clang-based C build using Zig 0.17.1's `zig cc -O3 -march=native`
also fused eight updates in the fixed-trip loop and moved the mask out of
the hot loop. This confirms that the amount of work depends on both the
toolchain and the input model.

## Rebuilt CLI results

The first integrated compiler generation rebuilt from Zag source compiled
and ran these fixtures through the ordinary `znc` CLI. Times are medians
of interleaved 31- or 35-run trials. The two compile rows use fresh output
paths and disable the foreground cache.

| Workload | Baseline | Integrated compiler |
| --- | ---: | ---: |
| Fixed scalar recurrence against the tracked seed | 287.38 ms | 100.77 ms |
| Runtime-input recurrence with affine off and on | 104.62 ms | 1.48 ms |
| Signed quotient and remainder against the tracked seed | 382.57 ms | 171.37 ms |
| Small compile and link against the rebuilt width-only compiler | 114.54 ms | 5.84 ms |
| 512-declaration compile and link against the rebuilt width-only compiler | 740.97 ms | 597.14 ms |

The signed-division CLI run also measured Clang C at 156.64 ms, Goose with
GCC at 157.07 ms, and checked Rust at 157.71 ms. On the scalar recurrence,
Clang C took 9.02 ms and Rust 4.91 ms. The affine run reported one
transformed loop and preserved the seed on the zero-trip control.

In a separate 35-run compile-and-link campaign on the runtime-input
recurrence, integrated Zag took 22.25 ms, GCC C 42.09 ms, G++ C++ 54.07 ms,
Clang C 20.86 ms, Clang C++ 26.55 ms, Rust 106.29 ms, and Goose 94.08 ms.
The campaign used a warm file cache, prebuilt Goose runtime, and fresh
executables with the same checked output.

The integrated first generation passed the affine refusal gate, 26
semantic cases, seven no-artifact diagnostic cases, foreground cache
integration, and profile integration. The full byte-identical self-host
bootstrap continues separately.

## Native backend results

Each runtime row used the same source within Zag, an exact output witness,
and a separate comparison campaign. The Zag candidates were built through a
focused driver around the repository parser, native lowerer, register
allocator, optimizer, and ELF writer. Full compiler-driver and self-host
qualification are tracked in the draft PR.

| Workload | Tracked Zag seed or same backend with pass off | Changed Zag backend | Other same-workload runs |
| --- | ---: | ---: | --- |
| Fixed-trip recurrence, scalar width and mask instruction changes | 284.51 ms | 98.80 ms | C 43.83 ms, C++ 44.17 ms, Goose 44.21 ms, Rust 5.04 ms |
| Runtime-input recurrence, opt-in affine recognition | 283.30 ms | 1.46 ms | C 43.88 ms, C++ 43.82 ms, Goose 44.03–44.26 ms, Rust 10.83 ms |
| Signed division and remainder by constants | 379.0 ms | 169.0 ms | C 180.0 ms, C++ 179.0 ms, Rust 184.0 ms, checked Rust 158.0 ms, Goose 156.0–160.0 ms |

The scalar campaign used 35 interleaved runs on CPU 0 and compared the
tracked seed with the focused backend. It still executed all 50 million
steps. Disassembly showed the dedicated dword extensions and the immediate
mask. The kernel remains behind the optimized references.

The affine campaign used 35 interleaved runs on CPU 1, with the exact same
ordinary source and compiler harness for both Zag modes. The pass replaced
one runtime-input loop using affine composition and preserved the state and
counter when the input requested zero trips. The optimized process wall time
was startup dominated. Child CPU medians were 282.78 ms with the pass off and
0.16 ms with it on. Hand-written fast-forward controls in all five languages
took 1.30–1.94 ms wall time. The experiment shows the effect of automatically
recognizing the fast-forward algorithm on this loop family.
The [repeated-call comparison](AFFINE_REPEATED.md) reduces the weight of
process startup. Across 200,000 calls, automatically recognized Zag took
4.72 ms, handwritten GCC C took 3.52 ms, and handwritten Clang C took
5.37 ms for the same fast-forward algorithm.

The division row uses 30 alternating pairs per comparison on CPU 2. The
candidate timings ranged from 169.0 to 174.5 ms across those pairs. The
compiler replaced two hot-loop signed divides with exact shift and arithmetic
sequences. A machine-code differential checked 943,760 quotient and remainder
results over the positive power-of-two divisors for i32 and i64. The test
exercised ZIR direct and AST bridge paths, runtime values, and integer limits.
The zero-divisor trap also matched. The exact commands are in the
[benchmark protocol](README.md).
An interleaved Clang 22.1.8 cross-check used the same original sources
and `-O3 -march=native`. For signed division, Zag took 171.21 ms, Clang C
158.32 ms, Clang C++ 158.26 ms, and Goose with Clang 157.40 ms. For the
fixed-trip scalar recurrence, Zag took 99.88 ms, Clang C 8.84 ms, Clang C++
8.93 ms, Goose with Clang 24.68 ms, and Rust 5.03 ms.

## Cold compiler experiments

Indexing declarations by name changed the isolated arity and duplicate
checks from repeated scans to map lookups. Across 31 alternating runs on
2,048 generated declarations, those passes took 144 ms before and 14 ms after.
The diagnostic output matched byte for byte. This measures the two passes.

The compiler-image hash alone took 135 ms on the tracked 8.3 MB executable.
It now runs when the machine-code cache or an explicit profile report needs
that identity. When both need it they share the same digest. Two exact
reciprocal-multiplication alternatives to the hash ran slower. The existing
hash algorithm preserves cache compatibility.

## Experiments

**Scalar instruction selection.** Use `movsxd` and a 32-bit register
move for canonical signed and unsigned 32-bit words. Look separately at
stack traffic before claiming any instruction-selection gain. PR #37 is
prior Zag work on both problems and includes broader ABI and runtime changes.
The dword forms in [draft PR #38](https://github.com/Sylorlabs/zag/pull/38)
were verified on low and extended registers.
Independent 64-bit bit-vector checks found no counterexample to either
replacement.

**Dword range facts.** For `0 ≤ mask ≤ 2^31−1`, the full-word result of
`x & mask` is already a valid signed and unsigned dword. With flag-free
width changes the same identity can remove an adjacent extension on either
side of the mask. The rule must retain extensions where another instruction
can observe a full word or a branch can enter between the instructions.

**Affine loop composition.** If a loop's only effect beyond its induction
variable is `x = (a*x+b) mod 2^k`, represent one update by `(a,b)`.
Composition is `(a,b) ∘ (c,d) = (a*c,a*d+b) mod 2^k`. Exponentiation by
squaring can replace N updates with logarithmic work. For compiler use, prove
the state and bounds types, exact trip count, non-observability of intermediate
state, and the final induction value. Verify zero trips and refuse unknown
effects, aliases, post-increment shapes, and overflow-dependent loop guards.
Measure both the original source and a variant with runtime seed and trip
count. The benefit comes from recognizing when the algebra applies.

**Checked-memory and SIMD throughput.** Use distinct rows for densely packed
and word-stride data. The current native layout uses word slots for several
narrow scalars. A time comparison with packed C, C++, Rust, or Goose can then
measure a valid end-to-end layout difference, but it cannot isolate SIMD.
First prove that the selected backend emitted the expected vector
instructions and passed the same checks. Use input-dependent sizes and
exercise scalar tails, maximum trip counts, and refused cases.

**Bounds and alias information.** Goose already proves bounds via a
flow-sensitive difference-constraint graph. LLVM already performs loop
versioning using runtime alias checks. A Zag experiment can test whether
type, range, and effect facts jointly justify removing checks and enabling
SIMD with fewer runtime guards. Set up separate held-out rows with overlapping
buffers, partial overlap, empty slices, and calls that can change memory.
Keep the fallback when facts are unavailable. A fast path must preserve the
order of any observable traps or stores in the original.

**Validated specialization.** Investigate a small optimizer for hot,
side-effect-free integer regions. Try exact rewrites over finite-width
integers, rank candidates by target latency and throughput, and independently
check their equivalence before selection. Count candidate search and
verification in cold builds. This approach can serve base Zag first, then
the fragments of Zag Script whose types and effects make native lowering
legal. Alive2 is prior art for bounded translation validation.

**Loop rotation.** A separate candidate reduced an ordinary while loop to
one conditional backward branch. The control-flow checks preserved zero
trips, continue, break, and effectful conditions. The fixed i32 benchmark
remained at 141 ms with the candidate's width and register changes held
constant. A second i64 dependency chain moved from 210.0 ms to 211.5 ms
across 30 pairs. The measurements leave loop rotation outside this draft.

Sources: [Goose compiler implementation](https://aardappel.github.io/goose/docs/implementation.html),
[LLVM vectorization](https://llvm.org/docs/Vectorizers.html),
[Alive2](https://doi.org/10.1145/3453483.3454030),
[Zag PR #37](https://github.com/Sylorlabs/zag/pull/37).

## Further experiments

The signed-expression candidate defers dword normalization to the next
observable typed boundary. On two separate focused-driver loops this
reduced fixed recurrence time from 100.25 to 86.80 ms and signed arithmetic
tree time from 188.57 to 128.86 ms. The unsigned outputs match the baseline
byte for byte. [Signed-expression branch](https://github.com/Sylorlabs/zag/tree/d5dabe2b12c7bf3b7706744e75a714cb3cf8ad4f)

Precomputing affine powers avoids per-call squaring. On 200,000 calls,
radix-16 took 2.49 ms and radix-8 took 2.76 ms against a 4.69 ms binary-power
baseline. The respective per-site data costs were 2,048 and 704 bytes.
Handwritten GCC with the same tables took 2.23 and 2.51 ms. This is a
speed-versus-size choice for proven hot sites. [Packed affine lab](https://github.com/Sylorlabs/zag/blob/84a834d8271883a6d7557010f261cd7adbb0a1b0/zag-poc/docs/AFFINE_PACKED_WINDOW.md)

Modular squaring gives a nonlinear case. An even input reaches zero as
the number of factors of two doubles under each square. An odd input
reaches one once the power contains enough factors of two for the unit
group modulo the mask. The checked compiler prototype preserved zero trips
and the final counter, including the full signed i32 endpoint range.
On one million calls with the same shortcut, Zag took 10.89 ms and
handwritten GCC took 2.17 ms. [Modular squaring lab](https://github.com/Sylorlabs/zag/blob/6e17c0b33dc501f2be4a9b6ea514464061f15137/zag-poc/benchmarks/MODULAR_SQUARE_REPEATED.md)

For the wider recurrence `x = a*x^p mod 2^k`, each iteration rescales the
exponent of the incoming state and adds one to the exponent of the
coefficient. For odd inputs and coefficients, both exponents can be
composed modulo the exponent of the unit group. This reuses affine
composition without dividing the geometric sum. If either value is even,
track the growing exponent of two until the state reaches zero. A separate
model matched 265,632 signed and mixed-parity cases. In a hand-coded
runtime cubing probe, Zag fell from 257.52 ms to 2.04 ms when using this
algorithm and matched the C oracle. Handwritten C with the same algorithm
took 2.20 ms, with overlapping timings.

The verified SIMD reduction now keeps its carries in registers. On the
32 MiB matched-stride input, tuned Rust reduced the same modulo-2^32
checksum to 28.21 ms by summing whole 64-bit words with four independent
accumulators. Zag took 32.14 ms in that campaign. The dense-layout
references read half as many input bytes. A next storage experiment is
to pack private, nonescaping i32 arrays and carry the proven stride through
the allocator, scalar accesses, and vector lowering. [SIMD draft](https://github.com/Sylorlabs/zag/pull/39)

## Evidence for wider claims

Run the same workloads with the same input, numeric behavior, and output
checks. Measure independent axes for scalar arithmetic, branches, checked
slice loops, memory layout, calling and allocation, cold and warm compilation,
startup, peak RSS, and binary size. Record compiler versions, source revisions,
target flags, raw samples, and which compiler path ran. Treat whole-program
results, proof-gated kernel results, and synthetic microbenchmarks as separate
measurements.
