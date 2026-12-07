# Signed reciprocal division qualification

The native x86-64 emitter recognizes signed `i32` division by non-power-of-two
integer literals. In the proven canonical negative case, the arithmetic sign
mask is the negative of the positive-divisor correction bit. Subtract the
scaled product from that mask, removing a dependent `neg`. Treatment of the
guarded negative path and positive division is unchanged by this last step.
The guarded path keeps ordinary full-word division for a legacy input that
is not the sign extension of its low dword.

## Arithmetic and integration evidence

The two versions of the production emitter, tested with the repository's
x86-64 encoder, each passed 2,035,772 quotient checks across 476 signed
divisors. The guarded instructions matched byte for byte for every tested
divisor, and the positive recurrence's emitted loop matched as well.

The separate source-to-ELF driver used verified Zag IR and the production
lowerer, register allocator, optimizer and encoder. It agreed with the
[verified PR #38 CLI](https://github.com/Sylorlabs/zag/pull/38) in 61 comparisons
of stdout, stderr and exit status. These include normal and checked
lowering, `i32` and `i64` extrema, remainder behavior, a divide-by-zero
panic, wide legacy frame values and single evaluation of the dividend.
This driver does not exercise the complete ordinary CLI.

## Focused emitter timing

The standalone emitter replay uses a thin C host only for argument parsing
and printing the result from the emitted kernel. The matched language
references compile the same signed divide and unsigned wrapping update
from source. The hand-specialized C control explicitly writes the
reciprocal calculation. Each executable printed `2908288378` with a
newline and exited successfully with empty stderr at seed `4000000000`
and trip count `50000000`. Thirty additional input pairs passed before
timing.

Intel Xeon Platinum 8573C, Linux x86-64, logical CPU 4. Forty randomized
interleaved samples after two warmups. GCC and G++ 14.2.0, Rust 1.100.1,
Goose 307aa51 with runtime 46b48908f1de and GCC `-O3 -march=native`.

| Executable | Median (ms) | P10–P90 (ms) |
| --- | ---: | ---: |
| Canonical Zag emitter, shorter sequence | 193.605 | 189.407–234.802 |
| Canonical Zag emitter, previous reciprocal sequence | 213.526 | 207.178–222.792 |
| Guarded Zag emitter | 212.039 | 208.407–226.581 |
| GCC C | 231.772 | 226.480–246.433 |
| GCC C++ | 230.230 | 227.219–241.910 |
| Rust | 261.259 | 255.093–283.889 |
| Goose AOT | 213.062 | 207.473–227.062 |
| Hand-specialized C reciprocal | 193.821 | 188.226–205.952 |
| Ordinary PR #38 Zag CLI | 456.259 | 449.601–480.553 |

The result for handwritten reciprocal C is effectively tied with the
shorter Zag emitter. The ordinary PR #38 binary is the unchanged reference
compiler's output. The source-based Zag comparison and the ordinary CLI
bootstrap are separate gates.
