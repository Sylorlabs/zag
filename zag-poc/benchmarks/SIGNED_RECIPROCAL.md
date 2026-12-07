# Signed division by seven

The runtime-input recurrence in `cases/reciprocal_i32.*` divides the state
interpreted as a signed dword by seven, truncating toward zero. It then applies
a multiply and add modulo 2^32. The seed `4000000000` and trip count
`50000000` produce exactly `1248149994\n` on stdout, empty stderr, and status
zero. The Zag sources exercise an explicitly sign-extended dividend and an
ordinary local that takes the native range check.

## Build and run

Run from `zag-poc/` on Linux x86-64. Set `ZNC` to the compiler rebuilt from
the reciprocal experiment source and, optionally, `ZNC_BASELINE` to a
compiler rebuilt from the [integrated baseline](https://github.com/Sylorlabs/zag/tree/04f68eb937d4a50235ed49e03248ab22ac79fb73).

```sh
dir=$(mktemp -d)
src="$PWD/benchmarks/cases/reciprocal_i32"
"${ZNC:-./znc}" "$src.zag" -o "$dir/zag" --cpu native \
  --no-zagd --no-analyze --no-foreground-cache
"${ZNC:-./znc}" "${src}_guarded.zag" -o "$dir/zag-guarded" --cpu native \
  --no-zagd --no-analyze --no-foreground-cache
gcc -O3 -march=native "$src.c" -o "$dir/gcc-c"
g++ -x c++ -O3 -march=native "$src.c" -o "$dir/gcc-cpp"
zig cc -O3 -march=native "$src.c" -o "$dir/clang-c"
zig c++ -x c++ -O3 -march=native "$src.c" -o "$dir/clang-cpp"
gcc -O3 -march=native -DVARIANT=1 "$src.c" -o "$dir/gcc-reciprocal"
rustc -C opt-level=3 -C target-cpu=native "$src.rs" -o "$dir/rust"
goose "$src.goose" -o "$dir/goose.c" -O2 --standalone
gcc -O3 -march=native "$dir/goose.c" -lm -pthread -ldl -o "$dir/goose-gcc"
printf '1248149994\n' >"$dir/expected"
for exe in zag zag-guarded gcc-c gcc-cpp clang-c clang-cpp gcc-reciprocal rust goose-gcc; do
  "$dir/$exe" 4000000000 50000000 >"$dir/stdout" 2>"$dir/stderr" || exit 1
  cmp "$dir/expected" "$dir/stdout" && test ! -s "$dir/stderr" || exit 1
done
for ref in gcc-c gcc-cpp clang-c clang-cpp gcc-reciprocal rust goose-gcc; do
  taskset -c "${BENCH_CPU:-2}" env RUNS=30 benchmarks/run_pair.sh /dev/null \
    "$dir/zag" "$dir/$ref" "$dir/zag-vs-$ref.csv" 4000000000 50000000
done
if [ -n "${ZNC_BASELINE:-}" ]; then
  "$ZNC_BASELINE" "$src.zag" -o "$dir/original" --cpu native \
    --no-zagd --no-analyze --no-foreground-cache
  "$ZNC_BASELINE" "${src}_guarded.zag" -o "$dir/original-guarded" --cpu native \
    --no-zagd --no-analyze --no-foreground-cache
  taskset -c "${BENCH_CPU:-2}" env RUNS=30 benchmarks/run_pair.sh /dev/null \
    "$dir/zag" "$dir/original" "$dir/zag-vs-original.csv" 4000000000 50000000
  taskset -c "${BENCH_CPU:-2}" env RUNS=30 benchmarks/run_pair.sh /dev/null \
    "$dir/zag-guarded" "$dir/original-guarded" "$dir/guarded-vs-original.csv" \
    4000000000 50000000
fi
```

## Measured results

The initial measurement used a focused verified frontend-to-ELF harness,
with the same native backend and a control that disabled the reciprocal
rewrite. The host was an AMD EPYC 9V74 VM on Linux 6.18.64, pinned to CPU 2.
The reference toolchains were GCC and G++ 14.2.0, Clang 22.1.8 through Zig
0.17.1, Rust 1.100.1, and Goose 307aa51 with runtime 46b48908f1de.

| Executable | Median elapsed |
| --- | ---: |
| Zag, canonical dividend | 156.95 ms |
| Zag, canonical dividend, original IDIV | 250.20 ms |
| Zag, guarded local | 171.62 ms |
| Zag, guarded local, original IDIV | 263.34 ms |
| GCC C | 171.56 ms |
| Clang C | 184.36 ms |
| Rust | 192.77 ms |
| Goose, generated C with GCC `-O3 -march=native` | 172.26 ms |
| GCC C, explicit reciprocal | 143.30 ms |

The main campaign used 30 interleaved runs per executable. The separate
30-run C++ campaign gave 156.55 ms for canonical Zag, 173.19 ms for GCC C++,
and 186.23 ms for Clang C++. Thirty paired builds of the correctness corpus
gave 170.77 ms with the rewrite and 170.82 ms with the control.

On the measurement host, `/tmp/zag-reciprocal/` contains the raw runs
(`runtime.csv` and `cpp.csv`), executable hashes and run metadata
(`runtime.json` and `cpp.json`), and paired compiler timings
(`compile.txt`). These measurements cover the native x86-64 AST bridge
and the two source shapes above. Full bootstrap qualification is a
separate gate.

## Correctness

For a positive nonpower divisor `d`, choose `p = 2^s` and
`m = ceil(p/d)` with `e = m*d - p > 0` and `2^31*e < p`.
For a nonzero signed-dword magnitude `n`, `m*n/p` exceeds `n/d`
by less than `1/d`, so its floor stays on the same quotient. For a
negative dividend the arithmetic shift gives minus the positive ceiling.
Adding one then gives the quotient truncated toward zero. Zero needs no
correction, and `m < 2^32` keeps the signed product in 64 bits.

The guarded path uses the original full-word division when the emitted
value falls outside signed 32-bit range. Tests covered 1,288,704 native
comparisons per mode across 128 nonpower divisors, plus side effects and
legacy wider frame words. The canonical machine-code leaf contained the
exact product and shifts in place of IDIV.
