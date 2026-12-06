# Repeated modular squaring benchmark

Four implementations read a runtime seed, base trip count, and outer round
count. Each outer iteration derives the input to a new squaring chain from
the current state and round. Its result is mixed back into the state. The
inner loop squares the state and keeps the low 24 bits. The C and Rust
references use explicit unsigned wrapping arithmetic. Goose performs the
square in a signed i64 before masking down, which represents the exact
product on this input domain.

The benchmark has a handwritten C control that uses the same mathematical
guard as the compiler experiment. Once a positive trip count reaches 22 on
a 24-bit state, each even input has reached 0 and each odd input has reached
1. The compiler infers that condition from the ordinary Zag loop.

## Reproduction

Build the Zag lab compiler before enabling its experimental option. Run
these commands from `zag-poc/`.

```sh
dir=$(mktemp -d)
src=benchmarks/cases/modular_square_repeated
./znc "$src.zag" -o "$dir/zag-scalar" --cpu native \
  --no-zagd --no-analyze --no-foreground-cache
./znc "$src.zag" -o "$dir/zag-inferred" --cpu native \
  --no-zagd --no-analyze --experimental-affine-loops
gcc -O3 -march=native "$src.c" -o "$dir/gcc-c"
g++ -x c++ -O3 -march=native "$src.c" -o "$dir/gcc-cpp"
zig cc -O3 -march=native "$src.c" -o "$dir/clang-c"
gcc -DSKIP=1 -O3 -march=native "$src.c" -o "$dir/gcc-handwritten"
rustc -C opt-level=3 -C target-cpu=native "$src.rs" -o "$dir/rust"
goose -O2 --standalone -o "$dir/goose.c" "$src.goose"
gcc -O3 -march=native "$dir/goose.c" -lm -pthread -ldl -o "$dir/goose"
```

Use the same high-resolution timing procedure as the
[repeated affine recurrence](AFFINE_REPEATED.md). Set the executable list
to the names compiled above, and use arguments `441334 4096 10000` with
witness `5213670`. For the heavier matched-algorithm run, compare
`zag-inferred` and `gcc-handwritten` with arguments `441334 4096 1000000`
and witness `1207734`. The first input encountered exactly 5,000 odd seeds
and 5,000 even seeds. The second encountered 500,000 of each parity.

## Results

Each row is 30 shuffled process measurements pinned to CPU 5 on an AMD
EPYC 9V74 under Linux 6.18.64. Tools were GCC 14.2.0, Clang 22.1.8 via Zig
0.17.1, Rust 1.100.1 with LLVM 23.1.5, and Goose 307aa51 with GCC as the
downstream compiler. The Zag samples used the verified ZIR lab bridge
and the ordinary x86 machine pipeline.

| Implementation, 10,000 calls | Median (ms) | Min (ms) | Max (ms) |
| --- | ---: | ---: | ---: |
| Zag scalar | 154.157 | 149.403 | 169.385 |
| GCC C | 48.165 | 47.042 | 68.164 |
| GCC C++ | 48.446 | 47.057 | 53.511 |
| Goose with GCC | 48.421 | 47.328 | 63.943 |
| Clang C | 36.500 | 35.365 | 54.809 |
| Rust | 36.808 | 35.770 | 42.800 |
| Zag, inferred parity reduction | 0.505 | 0.344 | 1.386 |
| GCC C, handwritten parity reduction | 0.946 | 0.750 | 5.204 |

| Matched algorithm, 1,000,000 calls | Median (ms) | Min (ms) | Max (ms) |
| --- | ---: | ---: | ---: |
| Zag, inferred parity reduction | 10.887 | 10.743 | 11.476 |
| GCC C, handwritten parity reduction | 2.165 | 2.036 | 2.378 |

Both Zag ELF executables are 8,617 bytes. The optimization has no table
size cost. Startup dominates a meaningful share of the two shortest
10,000-call runs. The heavier workload isolates more of the machine-code
cost after both implementations use the same algorithm. Forty further
runtime inputs matched all eight implementations and an independent
modular-exponentiation oracle, including zero and short trip counts.
