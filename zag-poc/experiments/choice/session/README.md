# Foreground reuse across edits

Run `ZNC=/absolute/path/to/znc bash experiments/choice/session/run.sh` from
zag-poc on Linux x86-64. This experiment compiles a Zag program that hosts
the direct scalar backend. It runs a finite sequence of source snapshots in
one process. There is no daemon, on-disk instruction cache or CLI default
change. Ordinary separate invocations of znc still use the whole-blob cache.

## Reuse rule

The unit is one function's unassembled x86 instruction sequence. A fresh
verified ZIR module is required on every edit. All of the following must match.

* The module schema and transform version, ordered declaration list, names,
  effects, returns and complete parameter records must agree. This binds the
  numeric labels and signatures used for calls.
* The division trap label and the next local label at function entry must agree.
  A change in branch structure can shift the numbering for later functions.
* The entire function must compare equal under the compiler's structural
  comparison, including all nested operations, operands, origins and attributes.
  No hash can approve reuse.

On a hit the emitter copies the prior instruction range and advances the label
counter to its recorded end. No machine address survives the edit. Startup,
trap data, register assignment, optimization, encoding and ELF layout run
again. An unsupported module clears the session. Only the untransformed
direct scalar path is eligible.

The hosting compiler must keep the previous verified module immutable and
alive until the next lowering completes, and borrow the resulting instruction
stream read-only. The session discards the previous instruction and region
arrays at each transition. The replay harness keeps front-end allocations
alive for the bounded run (at most 32 inputs, 64 KiB per input). It is a
differential test for trusted fixtures and does not expose a project compiler.

## Evidence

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
