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

## Experiments

**Scalar instruction selection.** Use `movsxd` and a 32-bit register
move for canonical signed and unsigned 32-bit words. Look separately at
stack traffic before claiming any instruction-selection gain. PR #37 is
prior Zag work on both problems and includes broader ABI and runtime changes.
The dword forms in draft PR #38 were verified on low and extended registers.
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

Sources: [Goose compiler implementation](https://aardappel.github.io/goose/docs/implementation.html),
[LLVM vectorization](https://llvm.org/docs/Vectorizers.html),
[Alive2](https://doi.org/10.1145/3453483.3454030),
[Zag PR #37](https://github.com/Sylorlabs/zag/pull/37).

## Evidence for wider claims

Run the same workloads with the same input, numeric behavior, and output
checks. Measure independent axes for scalar arithmetic, branches, checked
slice loops, memory layout, calling and allocation, cold and warm compilation,
startup, peak RSS, and binary size. Record compiler versions, source revisions,
target flags, raw samples, and which compiler path ran. Treat whole-program
results, proof-gated kernel results, and synthetic microbenchmarks as separate
measurements.
