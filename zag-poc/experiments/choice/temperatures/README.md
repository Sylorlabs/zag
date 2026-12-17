# Temperature aggregation

Run `bash run.sh [path-to-znc]` to compile, generate 250,000 rows, compare three runs with an independently written awk oracle and check edge and malformed inputs. The default compiler is the local rebuilt compiler. The source uses Zag's native runtime builtins and needs no project imports. The runner uses Bash, awk, sort, cmp and GNU date.

Run the compiled program with one input file argument. Each line is `station;temperature`, with an optional final newline. Names are 1–100 bytes, excluding ASCII control bytes, DEL and semicolon. UTF-8 names are supported as byte sequences. Temperatures have an optional minus, one to three integer digits, a dot and exactly one fractional digit. CRLF and leading plus signs are rejected. Empty input produces no output.

Output is one byte-sorted line per station in `station;min;mean;max` format, with one decimal digit. Mean is rounded to the nearest tenth, ties toward positive infinity. Samples are accumulated as integer tenths. The signed remainder adjusts the truncated quotient for rounding, including negative values.

The program reads the entire file into memory, with a 64,000,000-byte input limit checked after reading. It accepts at most 1,000,000 rows and 4,096 distinct stations. The maximum absolute sum is 9,999,000,000 tenths, so sums and mean arithmetic use signed 64-bit values. The runner also tests 250,001 repetitions each of +999.9 and -999.9 at separate stations to catch 32-bit accumulation overflow.

This is a bounded 1BRC-style exercise. It does not process a billion rows, stream input, use parallel workers or claim benchmark comparability with the original challenge. The hash table uses linear probing and a maximum 50% load. Sorting merges runs in at most 12 passes. One 122-byte scratch buffer accommodates the longest output row without per-field heap allocations. Because the hash operands are nonnegative and the table has 8192 slots, masking with 8191 is equivalent to taking the remainder. Timings include program startup, file reading, aggregation and output, and exclude compilation, data generation and oracle work. Results depend on the host and filesystem.

The native read-file runtime reports open failures but its read loop treats a read error like EOF. Use regular local files for this benchmark. Only Linux x86-64 execution was checked.
