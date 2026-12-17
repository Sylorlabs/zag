# Temperature aggregation

Run `bash run.sh [path-to-znc]` to compile, generate 250,000 rows, compare three runs with an independently written awk oracle and check edge and malformed inputs. The default compiler is the local rebuilt compiler. The source uses Zag's native runtime builtins and needs no project imports. The runner uses Bash, awk, sort, cmp and GNU date.

Run the compiled program with one input file argument. Each line is `station;temperature`, with an optional final newline. Names are 1–100 bytes, excluding ASCII control bytes, DEL and semicolon. UTF-8 names are supported as byte sequences. Temperatures have an optional minus, one to three integer digits, a dot and exactly one fractional digit. CRLF and leading plus signs are rejected. Empty input produces no output.

Output is one byte-sorted line per station in `station;min;mean;max` format, with one decimal digit. Mean is rounded to the nearest tenth, ties toward positive infinity. Samples are accumulated as integer tenths. The signed remainder adjusts the truncated quotient for rounding, including negative values.

The program reads the entire file into memory, with a 64,000,000-byte input limit checked after reading. It accepts at most 1,000,000 rows and 4,096 distinct stations. The maximum absolute sum is 9,999,000,000 tenths, so sums and mean arithmetic use signed 64-bit values. The runner also tests 250,001 repetitions each of +999.9 and -999.9 at separate stations to catch 32-bit accumulation overflow.

This is a bounded 1BRC-style exercise. It does not process a billion rows, stream input, use parallel workers or claim benchmark comparability with the original challenge. The hash table uses linear probing and a maximum 50% load. Sorting merges runs in at most 12 passes. One 122-byte scratch buffer accommodates the longest output row without per-field heap allocations. Because the hash operands are nonnegative and the table has 8192 slots, masking with 8191 is equivalent to taking the remainder. Timings include program startup, file reading, aggregation and output, and exclude compilation, data generation and oracle work. Results depend on the host and filesystem.

The native read-file runtime reports open and read errors instead of interpreting a partial read as EOF. This benchmark remains intended for regular local files. The comparison was executed on Linux x86-64.

## Independent language comparison

Run `ZNC=/absolute/path/to/rebuilt/znc bash run_comparison.sh`.
Optional tools: g++ (C++17), Python 3 and Node.js. The separate programs are
benchmark references only; none is linked into Zag, used to synthesize Zag
source, or required when developing an ordinary Zag application.

The runner builds the native Zag executable and C++ `-O3` executable once,
then validates every implementation against the independent awk result.
Each language must also pass identical empty, rounding, overflow, maximum-name,
maximum-station and malformed-input witnesses. Timing includes process startup,
file reading, all aggregation, sorting and output. Each four-language round
rotates execution order; two initial rounds are excluded and ten timed rounds
remain. It compares the generated 250,000-row input and a 1,000,000-row input
made by repeating that data four times. These are reproducible bounded
workloads, not claims about general language superiority or a billion-row test.
The references use different, idiomatic data structures, so this measures the
programs as implemented, not a controlled compiler-only experiment.

### December 17, 2026 local execution

A compiler rebuilt from the #62 draft source was tested on Linux x86-64.
GCC 14.2.0, Python 3.12.16 and Node.js 24.24.0 were used. All four programs
agreed byte-for-byte with awk for both datasets and passed the same edge
and invalid-input witnesses. Ten interleaved timings per program:

| Implementation | 250,000 rows median | 1,000,000 rows median |
|---|---:|---:|
| Zag | 100.548 ms | 275.175 ms |
| C++ | 16.952 ms | 98.161 ms |
| Python | 423.180 ms | 1066.579 ms |
| Node.js | 168.727 ms | 328.245 ms |

Other compiler builds were active on this host, so contention was visible
in the raw ranges. These results establish a reproducible correctness and
performance comparison, not a stable cross-machine ranking. C++ was faster
on this workload; Zag was faster than these Python and Node.js references.
Go, Zig and Rust toolchains were not available for this run.
