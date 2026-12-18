# Compiler diagnostics for agents

Set `ZAG_DIAGNOSTICS=jsonl` when invoking `znc` to render structured
parser and effect-check diagnostics as one JSON object per line on stderr.

```sh
ZAG_NO_ZAGD=1 ZAG_DIAGNOSTICS=jsonl znc main.zag -o main
```

Each record contains `schema_version` (1), `severity`, `code`, `message`,
`file`, `line`, `column`, `length`, `note` and `hint`. Positions are
one-based byte positions. A missing file is an empty string and a missing
position can be zero. Messages and notes may contain escaped newlines.

The default renderer remains unchanged. This mode covers diagnostics emitted
through `diag_print`. Other compiler messages, including command-line,
linker and backend errors, may still be plain text on stdout or stderr. Check
the process exit status and retain both streams. Parse JSON objects from
stderr and preserve other lines for the operator. Do not assume an empty
record list means a successful build.

## Edit and test workload

From the repository root, run

```sh
python3 tools/agent-experience/edit_workload.py --compiler ./znc
```

Requires Python 3, a Linux x86-64 Zag compiler with batch support and g++.
The workload changes the station-name limit from 100 to 80 to 64 bytes, then
restores it. It builds the application using separate foreground invocations,
a foreground batch and an equivalent C++ implementation. Every output is
checked against an independent Python oracle on generated rows, empty input
and boundary cases. Zag batch binaries must match fresh binaries byte for
byte. Temporary outputs are removed after the run.

Reported times cover compilation of the four snapshots, including process
startup, and exclude execution, oracle checks and fixture generation.
The first round is a warmup. Subsequent rounds rotate mode order and report
median, minimum and maximum. C++ uses `g++ -O3`, while Zag uses its default
optimization settings. Results apply to this workload and host. The batch
may take the fresh-lowering fallback for unsupported programs, so timings
alone do not establish instruction reuse.
