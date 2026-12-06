# Precomputed affine windows

A runtime trip count fits in at most eight hexadecimal digits. For each
digit position `j` and digit value `d`, the compiler precomputes the
coefficients of `F^(d * 16^j)`. The runtime reads the entry for each digit
and applies it to the state. Powers of the same map commute, so processing
digits from low to high gives `F^n` for the exact original trip count. The
range guard, zero-trip behavior, and final counter write follow the binary
powers implementation. Each runtime site adds 2,048 bytes of read-only
coefficients. Static-trip sites still use the direct affine expression.

The verified-ZIR bridge passed the existing dynamic, static, extreme-count,
and refusal fixtures. An independent geometric-sum oracle agreed on 64,000
cases across every mask width from 0 to 31. Reducing the per-position row
stride by half made 26,303 of those cases fail.

## Measured workload

The repeated-runtime fixture used 200,000 dependent calls with seed
`441334` and base trip count `8192`. Every executable returned the same
`10943007` stdout witness and empty stderr. There were 30 shuffled runs per
implementation pinned to CPU 5 on an AMD EPYC 9V74. The C window control
used GCC 14.2.0 with `-O3 -march=native` and read the same layout of
64-bit multiplier/addend pairs.

| Implementation | Median (ms) | 25th percentile (ms) | 75th percentile (ms) |
| --- | ---: | ---: | ---: |
| Zag, inferred binary powers | 4.761 | 4.643 | 4.845 |
| Zag, inferred radix-16 windows | 2.582 | 2.484 | 2.803 |
| GCC C, handwritten binary powers | 3.556 | 3.478 | 3.742 |
| GCC C, handwritten radix-16 windows | 2.284 | 2.220 | 2.436 |
| GCC C, handwritten radix-16 windows with inlining disabled | 2.234 | 2.197 | 2.408 |

The Zag executable grew from 8,617 to 10,665 bytes. Its read/execute ELF
segment shrank by 11 bytes and its read-only data segment grew by 2,048 bytes.
Worst observed elapsed times exceeded 12 ms in several rows. The quartiles
show the typical separation despite those outliers.
