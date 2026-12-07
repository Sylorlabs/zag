# Bound the final i32 vector load

The scalar x86-64 reduction reads four bytes at each eight-byte element
stride. The SIMD version reads the whole stride. Keeping the last logical
element scalar prevents the vector loop from reading beyond its value.
For a positive signed bound `n`, the number of vector elements is
`(n - 1) & -lanes`. The scalar loop resumes at that index and computes the
remaining elements in their original order. The sign bit from `n` is ORed
into the wrapping decrement before alignment. This keeps the vector limit
negative for nonpositive bounds, including `INT_MIN`.

The focused compiler emitted the existing equivalence fixture at four
widths and all four passed. It also passed 192 tests with the final valid
dword at the end of a read-only mapped page, at 48 lengths including zero,
negative lengths, `INT_MIN`, exact vector multiples and partial vectors.
The ordinary #39 CLI had passed on complete padded slots but generated a
guard-page fault at each SIMD width when a full vector included a truncated
last physical slot. The scalar #39 binaries completed on the same inputs.
The boundary probe deliberately used raw-pointer access to exercise the
difference in physical load widths. It does not change the padded layout
used in the tracked performance fixtures.

## Intel Xeon Platinum 8573C results

Separate cache-fit and 32 MiB campaigns used 35 randomized paired samples
per executable, CPU 7, the same padded data, and exact internal checksums.
Cache-fit used 2,049 elements and 131,072 reductions. The larger case used
4,194,307 elements and 36 reductions. The compiler-generated candidate
and the unroll-only control both used focused Zag drivers. This candidate
has not yet passed the ordinary-CLI or self-hosting qualification.

| AVX-512 build | Cache-fit median, P10–P90 (ms) | 32 MiB median, P10–P90 (ms) |
| --- | ---: | ---: |
| Unroll only | 11.551, 10.628–12.465 | 51.591, 48.745–56.595 |
| Final element scalar | 11.666, 10.844–14.922 | 51.265, 48.756–54.467 |

The paired cache-fit speed ratio of the scalar-final candidate to unroll
only was 0.996×, with a 95% bootstrap interval of 0.899–1.025×. The
candidate also led the four matched language controls in this specific
Intel campaign. The smallest advantage was against Rust, at 1.483×
cache-fit (1.395–1.540×) and 1.041× at 32 MiB (1.021–1.075×).
At 32 MiB the candidate did not separate from the verified #39 ordinary
CLI (1.008× paired, 0.992–1.035×). These results measure two input sizes
on one host with the same padded memory layout.
