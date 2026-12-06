# Zag Script benchmark protocol

Run `RUNS=30 benchmarks/run_zagscript.sh` from a clean checkout. Results are
written beneath `benchmarks/results/`, which is intentionally not source
evidence and should not be committed without review.

The recorder rejects fewer than 30 runs. It captures compiler commit/version,
input hash, kernel, machine, CPU model/count, physical memory, exact commands,
and the generic/native stdout, stderr, and exit-status equivalence witness.
It measures cold and immediately repeated foreground compilation, process
startup, binary size, generic/native output equivalence, daemon resident memory,
idle CPU ticks, cache size, generic/native runtime, and
stable-file-change-to-snapshot latency. It writes raw CSV plus a summary
containing sample count, minimum, median,
maximum, mean, and population standard deviation. Never publish one run as a performance claim. Compare
implementations only after checking equal stdout, stderr and exit status for
the benchmark input.

Compiler peak RSS uses Linux `/usr/bin/time`'s maximum-resident-set-size witness
when available. `allocation_count` and `peak_live_allocation` come from
allocation-free native runtime observers. They count successful logical
allocation events and peak simultaneously-live payload capacity across the
native allocator, Zag Script arena suballocations, and supported raw allocation
builtins. They exclude allocator metadata, reserved-but-unused arena capacity,
RSS, and explicit raw `mmap` syscalls; those are separate resource facts, not
silently encoded as zero. `compile_cold` explicitly bypasses the foreground cache.
`compile_warm` requires a machine-readable cache-hit witness saying that
checksum-validated machine code and data were reused and code generation was
skipped. `stable_change_to_plan` requires both a changed content identity and
`planner_state=complete`; it is sampled once per stable edit. Missing rows mean
“not measured”, never zero cost. Idle CPU and RSS use 30 unchanged
100-ms observation windows so their distributions obey the same minimum sample
rule; a zero tick delta is an observed kernel counter value, not an estimate.
`cache_size` is likewise sampled after each of the 30 stable snapshots and
included in the dispersion summary, so cache growth cannot be hidden behind a
single final-size number.

`stable_change_to_plan` is the end-to-end incremental-reanalysis witness: it
starts at the final stable write and ends only after the daemon publishes the
new content identity with a complete plan. It therefore includes the configured
stability window, complete-file read/hash, invalidation, semantic recheck, and
plan publication. The recorder does not claim a separately isolated parser-only
or semantic-only latency.

## Isolated executable comparisons

`run_pair.sh` compares two already-built programs as separate processes. It
never links them together and does not use a C ABI, shared library, or foreign
function call. For a C comparison, build the reference separately and pass its
standalone executable; that keeps C outside Zag's compiler, runtime, and measured
program.

```sh
RUNS=30 benchmarks/run_pair.sh /dev/null zag-program reference-program \
  benchmarks/results/workload.csv
```

The input file is sent unchanged to both programs on stdin. The runner performs
an untimed warm-up, alternates which executable runs first, requires both to
exit successfully, and checks stdout and stderr equality on every pair. It
records the input and executable hashes, host details, raw per-run times in
seconds, and summary statistics beside the results file. Timing uses Bash's
elapsed-time display, so precision depends on the platform. Keep each workload
well over 10 ms; the timer includes process startup and captured output. Results
are published only after the full campaign succeeds; a mismatch or failed run
does not leave a partial CSV that could be mistaken for a valid result.

The first paired kernel is `cases/loop_chain.zag` and its standalone C reference
`cases/loop_chain.c`. It runs a 50-million-step, dependent 24-bit recurrence
using 32-bit integers, with no memory access; this focuses on scalar arithmetic
and loop control rather than memory layout or SIMD. The state is masked to
16,777,215 and the largest multiply-add intermediate is 553,648,112, safely
within the signed 32-bit range. Both programs check the fixed expected value
`14333703`, print it on success, and exit nonzero on any other result.

From `zag-poc/`, build the pair separately. For Linux x86-64:

```sh
./znc benchmarks/cases/loop_chain.zag -o /tmp/zag-loop --cpu native \
  --no-zagd --no-analyze --no-foreground-cache
cc -O3 -march=native benchmarks/cases/loop_chain.c -o /tmp/c-loop
RUNS=30 benchmarks/run_pair.sh /dev/null /tmp/zag-loop /tmp/c-loop \
  benchmarks/results/loop_chain.csv
```

On Apple Silicon, add `--target macos-arm64` to the Zag build and use the
host's supported optimized options for its C compiler. Keep the actual compiler
versions, build commands, and flags with the result. The runner includes
process startup and captured output, so this workload's long loop is intended
to dominate those costs. This single kernel is a starting point for measurement,
not evidence that Zag is faster across programs or workloads.

The same recurrence is available in Goose and Rust. All versions use the
same seed, trip count, multiplier, addend, mask, expected output, and success
status. The reference can also be compiled in C++ mode. Run the following
commands from `zag-poc/` on Linux.

```sh
gcc -O3 -march=native benchmarks/cases/loop_chain.c -o /tmp/c-loop
g++ -x c++ -O3 -march=native benchmarks/cases/loop_chain.c -o /tmp/cpp-loop
rustc -C opt-level=3 -C target-cpu=native benchmarks/cases/loop_chain.rs \
  -o /tmp/rust-loop
rustc -C opt-level=3 -C target-cpu=native -C overflow-checks=yes \
  benchmarks/cases/loop_chain.rs -o /tmp/rust-checked-loop
goose build benchmarks/cases/loop_chain.goose -O2 --cc "$(command -v gcc)" \
  -o /tmp/goose-loop
goose -O2 --standalone -o /tmp/goose-loop.c benchmarks/cases/loop_chain.goose
gcc -O3 -march=native /tmp/goose-loop.c -lm -pthread -ldl -o /tmp/goose-native-loop
```

Record both `goose version` and the downstream GCC version. The tested
`goose build` release path used GCC `-O2`. The standalone C command separately
tests Goose with the same GCC optimization and target flags as the C reference.
Record `rustc --version --verbose` with both Rust rows. The Rust reference has
been observed to fuse multiple recurrence steps per machine-code iteration,
which can bring it below the Bash timer's recommended workload duration.
Use a higher-resolution timer that checks stdout, stderr, and exit status on
every run, or increase the trip count in every source and recompute the witness
before comparing the executables.

### Runtime inputs and startup calibration

The `cases/loop_chain_args.*` programs take two arguments, the seed and the
trip count. Each uses one to ten ASCII digits. The seed ranges from 0 to
16,777,215 and the trip count ranges from 0 to 2,147,483,647. All
implementations print the final state and a newline. Invalid arguments exit
with status 2 and no output.
Passing arguments instead of building them into the sources keeps the seed
and loop bound unknown at compile time.

Use the same build flags from the fixed-trip case with the new source
filenames. The Zag kernel is in a separate function that takes the validated
seed and trip count as signed 32-bit values. The intermediate arithmetic
stays in range across valid seeds, so the C, C++, Goose, Rust, and Zag
versions use the same arithmetic on this domain.

```sh
./znc benchmarks/cases/loop_chain_args.zag -o /tmp/zag-loop-args --cpu native \
  --no-zagd --no-analyze --no-foreground-cache
gcc -O3 -march=native benchmarks/cases/loop_chain_args.c -o /tmp/c-loop-args
RUNS=30 benchmarks/run_pair.sh /dev/null /tmp/zag-loop-args /tmp/c-loop-args \
  benchmarks/results/loop_chain_args.csv 1234567 500000000
```

The pair runner forwards trailing arguments to both executables and records
the arguments and warm-up output hashes in its metadata. It compares the
output hashes and successful exit status on each timed pair.

Include a zero-trip run with the same seed and binaries to measure the cost
of process startup, argument parsing, and printing. Use a high-resolution
timer for that run or when a compiler can finish the work within Bash's
display precision. Report zero-trip and nonzero-trip medians separately.
If they are close, the wall-clock result mainly measures the process and
does not resolve the work inside the recurrence.

### Signed division and remainder

`cases/division_chain.*` runs 50 million dependent signed `i64` iterations.
The mask and subtraction put the dividend in the range
[-549,755,813,888, 549,755,813,887]. The recurrence and its initial value bound
the multiply-add magnitude below 2^55, so the work fits in a signed 64-bit
integer. All programs print `-36862968210` and exit successfully. Quotients
truncate toward zero and the remainder has the dividend's sign when nonzero.
The Goose version uses `rem` for that signed remainder behavior.

From `zag-poc/`, point `ZNC` at a compiler rebuilt with `bootstrap.sh` and use
an installed Goose toolchain. Build each program separately.

```sh
bench_dir=$(mktemp -d)
src="$PWD/benchmarks/cases"
"${ZNC:-./znc}" "$src/division_chain.zag" -o "$bench_dir/zag" --cpu native \
  --no-zagd --no-analyze --no-foreground-cache
gcc -O3 -march=native "$src/division_chain.c" -o "$bench_dir/c"
g++ -x c++ -O3 -march=native "$src/division_chain.c" -o "$bench_dir/cpp"
rustc -C opt-level=3 -C target-cpu=native "$src/division_chain.rs" -o "$bench_dir/rust"
rustc -C opt-level=3 -C target-cpu=native -C overflow-checks=yes \
  "$src/division_chain.rs" -o "$bench_dir/rust-checked"
goose build "$src/division_chain.goose" --cc "$(command -v gcc)" -O2 -v -o "$bench_dir/goose"
goose "$src/division_chain.goose" -o "$bench_dir/goose.c" -O2 --standalone
gcc -O3 -march=native "$bench_dir/goose.c" -lm -pthread -ldl -o "$bench_dir/goose-native"
for reference in c cpp rust rust-checked goose goose-native; do
  taskset -c "${BENCH_CPU:-2}" env RUNS=30 bash benchmarks/run_pair.sh /dev/null \
    "$bench_dir/zag" "$bench_dir/$reference" "$bench_dir/zag-vs-$reference.csv"
done
if [ -n "${ZNC_BASELINE:-}" ]; then
  "$ZNC_BASELINE" "$src/division_chain.zag" -o "$bench_dir/original-zag" \
    --cpu native --no-zagd --no-analyze --no-foreground-cache
  taskset -c "${BENCH_CPU:-2}" env RUNS=30 bash benchmarks/run_pair.sh /dev/null \
    "$bench_dir/zag" "$bench_dir/original-zag" "$bench_dir/zag-vs-original.csv"
fi
```

The initial experiment ran on an AMD EPYC 9V74 VM with Linux 6.18.64, pinned
to CPU 2, using GCC and G++ 14.2.0, Rust 1.100.1, and Goose 307aa51 with
runtime 46b48908f1de. The original Zag binary was built with the
`0a20ca5` committed seed. An in-process Zag build used the updated AST lowering,
register allocator, and machine optimizer from `8cfee37`. Disassembly showed
that two hot-loop `idiv` instructions had been replaced by shifts and arithmetic.
The experiment exercised this backend and one workload on one host. The
complete self-host compiler and other architectures were outside this run.

| Reference executable | Patched Zag median | Reference median |
| --- | ---: | ---: |
| Original Zag | 169.0 ms | 379.0 ms |
| C, GCC `-O3 -march=native` | 171.5 ms | 180.0 ms |
| C++, G++ `-O3 -march=native` | 171.0 ms | 179.0 ms |
| Rust, optimized | 174.0 ms | 184.0 ms |
| Rust, optimized with overflow checks | 174.5 ms | 158.0 ms |
| Goose, GCC `-O2` | 171.0 ms | 160.0 ms |
| Goose, generated C with GCC `-O3 -march=native` | 170.0 ms | 156.0 ms |

Each row uses 30 alternating pairs with equal stdout, stderr, and exit status
on every run. The timings include startup and printing the checksum.

The [signed reciprocal experiment](SIGNED_RECIPROCAL.md) measures division by
seven on a runtime-input signed dword recurrence against C, C++, Rust, and Goose.
