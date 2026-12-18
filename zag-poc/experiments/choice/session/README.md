# Foreground builds across edits

Run `znc batch before.zag after.zag` on Linux x86-64. Pass 1 to 32 regular
.zag root files, each at most 64 KiB. Use trusted projects, since imports and
frontend allocations are additional and live until the process exits. The
command accepts no extra flags or external libraries. It writes a new executable
beside each input with the suffix `.batch`. Existing files and symlinks are
refused. A failed build stops the sequence. Earlier successes remain on disk.

Each input gets fresh parsing, type and effect checks, analysis and verified IR.
The command skips daemon startup, advisory publishing and the on-disk machine
cache. Eligible edition 2026 scalar programs reuse function instructions in
memory. Other supported inputs take ordinary fresh lowering and clear the
session. Single-file commands retain their existing behavior.

## Reuse rule

The ordered function names, signatures, effects, schema, transform version
and division trap allocation must agree. The direct x86 scalar emitter has no
source maps. It can reuse instructions when source offsets move, retaining the
current verified module and origins for the next edit. Module identity and
origin completeness and exactness must still agree. All operations, attributes,
types, bindings, operands, effects and nested blocks are compared. Generated
temporary numbers may shift by one constant across the entire function,
including every definition and every use. Ambiguous parameter spellings
require exact identity. Proof and diagnostic comparisons remain unchanged.

On a hit the emitter translates only labels in the old function's local range
to the current range. Entry, call and shared trap targets stay fixed.
Register assignment, optimization, encoding and ELF layout run again.
No instruction stream is loaded from disk.

## Verification

Run `ZNC=/absolute/path/to/znc bash tests/run_batch.sh` and
`ZNC=/absolute/path/to/znc bash experiments/choice/session/run.sh` from zag-poc.
The first exercises the CLI and the second compares the emitter with fresh
lowering. Both check final executables. The driver reports reused and lowered
function counts. These measure work in one phase, not elapsed time.

The script checks every input with the normal compiler, including the wide
integer case that must decline session reuse. For each accepted input the
driver compares every instruction field and data byte to full lowering.
The shell then compares the complete executable with a fresh CLI build and
executes it against an independent exit code.

The sequence covers branches, a shiftable divisor, introducing and removing
a shared division trap, a renamed callee, rejection and recovery. In a chain
of 101 functions the test changes one implementation, then redirects a call.
Each edit must lower exactly one function and reuse the other 100. This
measures work avoided in one phase. End-to-end latency still includes all
the other compiler phases and the test deliberately runs both paths.
