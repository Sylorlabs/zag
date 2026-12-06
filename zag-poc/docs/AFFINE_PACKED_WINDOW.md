# Packed affine windows

The radix-8 variant stores each multiplier and addend as an unsigned
32-bit word. Both coefficients are residues modulo at most `2^31`, so an
x86 zero-extending 32-bit load recovers the coefficient exactly. An
unsigned 32-bit trip count needs at most eleven octal digits. Eight pairs
per row at eight bytes per pair give 704 read-only bytes per dynamic site.

The existing signed trip-count guard bounds the table index. On each
iteration the index is the low three trip-count bits and the row advances
once after consuming that digit. The eleventh row is the last possible
access. The compiler records the exact bound and emits the current state
only after applying all the digits. This path preserves the induction
variable and the original zero-trip state.

The checked native bridge passed the affine live-counter and full signed
range fixtures. The refused-source executable matched the ordinary one
byte for byte. The independent geometric-sum oracle also covered this
layout.

## Runtime and size

The 200,000-call comparison repeated the mixed runtime recurrence with
seed `441334`, base trips `8192`, and result `10943007`. There were 30
shuffled measurements per implementation on CPU 5 of the AMD EPYC 9V74.
The C controls use the same pair widths and table indexing as each Zag
window variant, with GCC 14.2.0 at `-O3 -march=native`.

| Implementation | Median (ms) | Min (ms) | Max (ms) | Executable bytes |
| --- | ---: | ---: | ---: | ---: |
| Zag binary powers | 4.691 | 4.588 | 4.941 | 8,617 |
| Zag radix-16 windows | 2.487 | 2.421 | 2.756 | 10,665 |
| Zag packed radix-8 windows | 2.762 | 2.672 | 2.936 | 9,321 |
| GCC C binary powers | 3.517 | 3.424 | 3.867 | 15,960 |
| GCC C radix-16 windows | 2.232 | 2.182 | 2.535 | 15,992 |
| GCC C packed radix-8 windows | 2.507 | 2.446 | 2.803 | 15,992 |

The packed Zag executable uses 1,344 fewer bytes than its radix-16
counterpart. It takes about 11% longer on this workload. Both window
variants reduce runtime on a repeatedly called recurrence while increasing
the binary per admitted runtime site. Binary powers give smaller images
for infrequently called sites. The direct static-trip expression uses
neither table.

## Target build time

Three focused compiler builds produced and executed the same ELF fixtures.
The timing includes process startup, parsing, effect analysis, checked
ZIR construction, native lowering, and writing each complete ELF. It uses
30 shuffled runs for each variant and workload. The single-site workload
is the repeated-runtime fixture. The 64-site workload chains 64 distinct
functions, each performing a runtime-trip affine recurrence with multiplier
`2*j+1`, addend `j+17`, and mask `16777215`. All 64 functions execute at
runtime and the final witness is `3384721`.

| Runtime sites | Zag lowering | Median build (ms) | Min (ms) | Max (ms) | Executable bytes |
| ---: | --- | ---: | ---: | ---: | ---: |
| 1 | Binary powers | 8.170 | 7.801 | 24.413 | 8,617 |
| 1 | Radix-16 windows | 8.502 | 7.886 | 24.736 | 10,665 |
| 1 | Packed radix-8 windows | 8.239 | 7.967 | 24.357 | 9,321 |
| 64 | Binary powers | 116.718 | 109.562 | 179.682 | 49,153 |
| 64 | Radix-16 windows | 122.539 | 112.485 | 220.751 | 180,225 |
| 64 | Packed radix-8 windows | 124.354 | 111.703 | 187.628 | 94,209 |

The build-time distributions overlap. The size difference scales directly
with the number of tables and is easier to resolve than the timing
difference.
