# Ordinary CLI edit experiment

Run `bash run_edits.sh` from this directory. An optional first argument selects a compiler binary. Set `FUNCTIONS` (1–200, default 100) and `ROUNDS` (default 6) to change the workload. The default binary is `../../znc`.

The Bash harness generates independent i32 functions called by main in a temporary directory. Each round checks and builds the base source, rebuilds it unchanged, changes one function's constant, checks and builds that edit, checks and builds an invalid missing-name edit, and restores the valid edited source. It verifies executable exit codes after every successful build and checks that both invalid commands fail with a diagnostic mentioning the missing name. Temporary files are removed on exit.

Both modes disable the background daemon and advisory profile metadata. The fresh mode additionally passes `--no-foreground-cache`. Each round starts with the local cache removed. Check and build timings include process startup, compiler work and output capture. Generation, cache cleanup and executable verification are outside the timed commands. Cache reports are enabled on builds.

## Observed results

Linux x86-64 compiler from run 49404926221, 100 functions, six rounds with alternating order. Median elapsed milliseconds, rounded down per invocation before taking the median.

| Operation | Default cache | Fresh lowering |
| --- | ---: | ---: |
| Initial check | 173.5 | 177.5 |
| Initial build | 348.5 | 205 |
| Unchanged build | 357 | 199 |
| Edited check | 167 | 163.5 |
| Edited build | 355 | 204.5 |
| Invalid check | 23 | 22 |
| Invalid build | 22 | 22.5 |
| Restored check | 164.5 | 172.5 |
| Restored build | 342.5 | 212 |

Default-cache builds reported a miss for the initial and edited sources, and a validated hit with zero lowering calls for the unchanged and restored builds. Fresh builds reported one lowering call. The base executable exited 100 and the edited and restored executables exited 101 in every round.

## Limits

This is a small generated, single-file workload. Mode order alternates across rounds. System load and same-mode sequencing within each round may influence timings. The cache-hit path was slower in these runs despite skipping lowering. These wall times do not isolate lowering, validation, cache storage or other compiler phases. The initial check precedes the initial build, and operating-system caches are not cleared. Results do not establish performance for larger projects or daemon-driven builds.

The six unchanged cache times were 365, 349, 308, 301, 374 and 373 ms. The paired fresh times were 199, 209, 191, 212, 199 and 180 ms. All twelve cache-enabled unchanged and restored builds reported HIT, with zero lowering calls. The harness removes the output before the failed build and rejects any newly created executable. Each source uses the same filename. Next isolate compiler-image hashing, token re-lexing, semantic identity, payload validation and file operations before changing cache policy. Do not skip validation to win this benchmark.
