# Multi-file CLI edit correctness

Run `./run.sh [compiler]`. The default compiler is the local rebuilt compiler. The script writes a temporary three-file project and removes it on exit. It uses normal check/build commands with background planning and profile metadata disabled. Fresh lowering adds `--no-foreground-cache`.

The sequence covers base, unchanged rebuild, imported function body change, incompatible imported signature, renamed imported field, transitive IO breaking a pure constraint, correction by removing that constraint, and restoration of the original sources. Each state runs both modes. The harness checks exit status, expected diagnostics, full diagnostic equality between modes, absence of a newly produced executable on failure, cache labels and lowering counts on success, and actual executable exit status and stdout.

Run output reports both modes. Times are elapsed wall milliseconds including process startup and output capture. Modes run in fixed order and the workload is tiny. These timings are observations and do not establish general performance. Cache and fresh builds share a temporary working directory, with fresh lowering explicitly disabled from using the foreground cache. The harness deletes the previous executable before each mode, so it tests creation of a new artifact on failure. It does not test preservation of an existing output file.
