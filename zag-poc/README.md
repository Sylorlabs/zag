# Zag compiler (`zag-poc`)

The supported compiler is `znc`. It writes static Linux ELF binaries,
WebAssembly (`--target wasm`), or GPU MLIR frontend output (`--target gpu-*`).
Its scoped Apple Silicon development path can write signed PIE Mach-O
executables, edition-2027 bounded C-ABI objects/static archives (including
scalar/f32/f64, flat/nested 64-bit-leaf structs, and a flat small
integer/bool/pointer struct adapter), native dylibs,
custom dynamically linked executables, and bounded ARM64 Mach-O `.o`/`.a`
static inputs with `--target macos-arm64`. This does not imply Linux parity,
arbitrary foreign-object linking, or a general macOS release contract.
GPU MLIR output is not a GPU executable or dispatch runtime.
GPU MLIR is not physical GPU execution. No `cc`, no `as`, no `ld`,
no libc, no Zig, no LLVM is used by these compiler paths.

Platform, package, ownership, concurrency, ABI, and memory-safety claims are
scoped by the authoritative [support contract](docs/SUPPORT.md). Zag v2 remains
a fail-closed development edition even when an individual v2 slice passes.

## Zag Script

Zag Script is Zag's built-in low-friction profile. It provides concise safe
defaults for short programs and experiments while preserving a direct path into
explicit native Zag through inspection and hardening. Here, “safe defaults”
means bounded, documented, and fail-closed defaults for the implemented
profile; it is not a claim of general ownership, borrowing, or memory safety.

```sh
./znc script examples/script_hello.zag --run
./znc explain examples/script_hello.zag
./znc harden examples/script_harden.zag
./znc check examples/script_hello.zag --strict
```

See [the Zag Script guide](docs/ZAGSCRIPT_GUIDE.md), [its exact semantics and
safety boundary](docs/ZAGSCRIPT_SEMANTICS.md), and [the `zagd`
guide](docs/ZAGD_GUIDE.md). A `.zag` file containing `script;` selects the same
compiler profile as `znc script`; Zag Script is not a second compiler or type
system.

```sh
./znc examples/numeric.zag -o numeric --run
```

Rebuild the compiler from source:

```sh
./bootstrap.sh
bash tests/run_native_authority.sh
```

`bootstrap.sh` performs three sequential self-host generations, requires a
byte-identical stage-2/stage-3 fixpoint, and by default uses a swap-disabled
low-priority user cgroup when available. An operator can explicitly allow a
bounded compiler-cgroup swap allowance; that is not a no-swap certification.
Its workstation limit preserves 2 GiB
of currently available memory and never exceeds 60% of physical RAM. See
[the self-host memory policy](docs/SELFHOST_MEMORY_POLICY.md) for explicit
limits, the opt-out boundary, and the separate measured regression gate.

More detail lives in [INSTALL.md](INSTALL.md) and [BOOTSTRAP.md](BOOTSTRAP.md). The frozen language boundary is in [docs/V1_LANGUAGE_SPEC.md](docs/V1_LANGUAGE_SPEC.md).

## Everyday commands

```sh
./znc version
./znc init
./znc fmt --in-place source.zag
./znc source.zag -o program --run
./znc source.zag -o program --debug
./znc --emit-closure source.zag -o dependency-closure.manifest
make test
```

`--emit-closure` emits the actual transitive source/import graph, resource and
manifest snapshots, SHA-256 identities, and declared compiler pins. `znc
emit-closure source.zag` is the equivalent subcommand spelling; the supported
compiler binary is `znc`, not the retired `zagc`. Manifest toolchain requirements
are enforced during compilation, including requirements discovered through
relative imports. Inspection alone does not enforce the recorded pins.

Opt-in native build receipts, content-addressed artifacts, provenance, and
native callback replay are documented in [Native evidence](docs/NATIVE_EVIDENCE.md).
That guide states the supported slice and remaining sandbox/instrumentation
gaps; it is not an all-target parity claim.

`--debug` is the only supported native debug-output request; it appends the
current bounded DWARF metadata.  `-g`, parameterized/alternate debug spellings,
strip controls, and assembly/IR-output requests are rejected rather than
silently writing an ordinary executable.

## Foreground builds for agents

Use a current compiler built from this branch on Linux x86-64. Older seed
binaries may lack these commands. For a sequence of edits, keep each version
in a separate source file and run

```sh
./znc batch first.zag second.zag
./first.zag.batch
./second.zag.batch
```

Each input gets fresh semantic checks. Eligible scalar functions reuse
instructions in memory across adjacent inputs. A `fresh` line indicates a
full lowering. The compiler exits after the batch. It neither starts a daemon
nor saves the instruction stream for the next invocation. Supply up to 32
regular root files of at most 64 KiB each. Choose new output paths on each
run. If input three fails, outputs one and two may already exist.
[Batch details and checks](experiments/choice/session/README.md) cover the
limits and the effect of a change to the call graph.

For ordinary builds that must stay in the foreground, set `ZAG_NO_ZAGD=1`
for the shell or pass `--no-zagd` to a single invocation.

```sh
ZAG_NO_ZAGD=1 ./znc source.zag -o program
./znc source.zag --no-zagd -o program
```

The setting skips automatic daemon startup. Project policy is still validated.
Unset it to restore normal automatic startup. The value `0` also leaves
automatic startup enabled. Run `bash tests/run_foreground_session.sh` to check
the behavior with a recording daemon. 

## Let the compiler choose a bitwise circuit

Use `?` only where either output is acceptable. A pattern lists one result
per input combination, starting at row zero. The row number is
`x + 2*y + 4*z + 8*w` for input bits x, y, z and w. The same rule runs
independently at each of the 32 bit positions. For three inputs, omit w.

```sh
./znc synthesize-logic '01??01??'
./znc synthesize-logic4 '0110100110010110'
```

These commands print a pure function for inspection. To integrate the
four-input parity rule directly, save the following as `parity.zag`.

```zag
fn main() i32 {
    let bits:i32=logic_complete4_i32("0110100110010110",1,2,4,8);
    if(bits!=15){return 1;}
    return 0;
}
```

```sh
./znc parity.zag --complete-logic -o parity
./parity
```

Both regular Zag and Script accept the marker with the explicit flag.
Use `logic_complete_i32(pattern,x,y,z)` for three inputs. Arguments keep
ordinary evaluation semantics even if the completed circuit ignores an input.
Keep the pattern literal. A question mark grants freedom only on that row.
An all-question-mark pattern permits a constant.

The cost is the number of two-input AND, OR and XOR gates. Inputs, zero and
all-ones are free. Reusing a prior gate is free. Three-input synthesis covers
all tables exactly. Four-input synthesis proves gate minima through four gates.
For larger solutions, it tries splitting on each input, solves both halves
and selects between them with `lo ^ (selector & (lo ^ hi))`. It checks the
required rows and retains the smallest of those candidates. This cost model
does not predict CPU latency. See [implementation choices](docs/IMPLEMENTATION_CHOICE.md).

## Pure-Zag driver foundation

New driver work starts from the single typed [`std:driver` contract](docs/DRIVER_CONTRACT.md): affine opaque handles, target-aware layouts, typed MMIO, atomics and effects, DMA ownership, interrupts, the generic emulator, and thin Linux adapters. The initial boundary is Linux 6.1/6.6 LTS on x86-64, ARM64, and i686. Run the claim-producing gate with:

```sh
make test-driver-foundation
```

The checked-in [support matrix](docs/DRIVER_SUPPORT_MATRIX.md) is deliberately
fail-closed. Emulator, source-backend, and standalone ET_REL proofs are useful
regressions, but they do not claim a loadable kernel module or physical-device
support; those require the exact Kbuild and six-row QEMU evidence described in
the contract.

## Static Analyzer

`znc` runs a built-in static analyzer on every compile. Findings are warnings
on stderr (never affect the output binary) unless `--analyze-strict` upgrades
them to errors.

**Lint families:**
- **L0xxx** — resource leaks (memory, file, socket, GPU)
- **E0xxx** — efficiency issues (multiply by 0/1, strength reduction)
- **B0xxx** — bloat (dead code, redundant patterns, duplication)
- **A0xxx** — agent-bugs (off-by-one, ignored returns, wrong operators)

**Key flags:**
- `--analyze-pedantic` — enable tier-2 lints (B0102, B0111, B0112, B0114, B0115, A0110, A0112)
- `--analyze-bloat=off` — disable B0xxx lints
- `--analyze-agent=off` — disable A0xxx lints
- `--analyze-complexity=N` — set function complexity threshold (default 15)
- `--analyze-strict` — treat warnings as errors
- `--no-analyze` — silence all analyzer warnings

**Suppression:** `// znc:allow CODE` on a line, or `// znc:allow-file CODE`
for file-wide suppression.

```sh
./znc examples/lint_bloat.zag -o /tmp/lint_bloat      # see B0xxx warnings
./znc examples/lint_agent.zag -o /tmp/lint_agent      # see A0xxx warnings
bash tests/run_native_lint.sh                          # lint test gate
```

## LSP

Build the language server:

```sh
./znc selfhost/lsp/zag-lsp.zag -o zag-lsp
```

The VS Code client is in `../editors/vscode/`.

## Examples worth running first

```sh
./znc examples/audio_render.zag -o audio_render --run
./znc examples/audio_render_bad.zag -o /tmp/bad        # fails with E0002 capability diagnostics
./znc examples/embedded_sensor.zag -o embedded_sensor --run
```

Larger programs under `programs/` are documented in [programs/GAPS.md](programs/GAPS.md).

## Tests

Release gates (these must pass before a release):

```sh
make test                              # host-scoped release gates
bash tests/run_zagscript_release_gate.sh # Zag Script Linux x86-64 first release
bash tests/run_zagscript_master_gate.sh  # expensive sequential local evidence gate
bash tests/run_i686_release_gate.sh      # authoritative bounded Linux/i686 gate
bash tests/run_programs.sh             # programs/*.zag integration gate only
bash tests/run_native_authority.sh
bash tests/run_semantics.sh
bash tests/run_diag.sh
bash tests/run_native.sh
```

`make test` always runs the platform-neutral conformance suites and the native
release evidence available on the current host. On Apple Silicon that includes
the Mach-O fixed point, Darwin runtime, dyld/Metal, ARM64 object/dylib and custom-linking, tooling,
diagnostic, and program gates. Linux-only ELF, qemu, DRM, and hot-reload rows
remain explicit targets and are not misreported as macOS failures.

The Zag Script gate fails if any required focused or existing release suite
fails. It does not certify the separate i686 milestone, the broader Zag v2
roadmap, or physical GPU execution. `run_i686_release_gate.sh` is the single
authority for the documented bounded Linux/i686 target: mandatory evidence
uses the compiler's own ELF32 emitter, archive writer, and linker with host
`ld`, `ar`, `cc`, `readelf`, and `objdump` disabled, then executes natively or
through `qemu-i386`. The master gate additionally rebuilds to a fixpoint, runs
the remaining distinct v1 compatibility authority (including existing ARM
compatibility gates), then runs that i686 authority, exercises the default no-swap or explicitly recorded
bounded-swap memory gate, and records 30-run benchmarks. It still does not
promote the documented i686 subset to complete language/public-C-ABI,
dynamic/TLS, or external-distribution parity, or turn unsupported v2/GPU work
into a release claim.

The master gate is intentionally manual and workstation-only. Hosted CI and
`release.sh` do not launch its cgroup/earlyoom memory proof or 30-run benchmark
phase; a release operator records that local evidence separately.

Zag v2 is an active, fail-closed development track rather than a production
release. Its matrix and executable gate are in
[docs/V2_FINAL_VERIFICATION.md](docs/V2_FINAL_VERIFICATION.md) and
`tests/run_v2_release_gate.sh`; required unsupported rows deliberately keep
that gate failing until their implementation and execution evidence exist. The
release gate is intentionally fail-closed while required capability rows
remain unsupported; it is not a C replacement or a production-v2 claim yet.
The release audit recorded for [PR #72](https://github.com/Sylorlabs/zag/pull/72)
reported 49 passes and 10 failures. The pinned seed exceeded the strict
bootstrap memory cap, and nine required categories remain unsupported.
[PR #73](https://github.com/Sylorlabs/zag/pull/73) records a passing focused
foreground-session test. A full release-gate run on that revision is still
needed. See the generated matrix for the current gate inventory.
The passing slices include
checked native word and byte volatile transactions, fixed unsafe i64 atomic
load/store/exchange/compare-exchange/fetch-add/sub/and/or/xor operations, bounded target-native raw wait/wake building blocks, guarded direct-worker spawn/join slices on Linux x86-64 and Apple Silicon, scalar plus bounded `f64` `@cabi` dynamic imports, five compiler-owned scalar CPU intrinsics on native x86-64 and Apple Silicon, bounded SSE2 four-lane integer
add/subtract/and/or/xor operations,
and bounded native memory sanitizer coverage with checked 16-byte trailing
red zones for small ordinary allocations on native x86-64 and Apple Silicon;
both physically verified paths also poison quarantined small payloads with
`0xA5`. Apple Silicon dedicated sanitizer allocations above 512 KiB also use
a physically verified trailing 16 KiB `PROT_NONE` guard page and poison their
exact logical payload with `0xA5` immediately before unmap. Checked execution also quarantines
retired small blocks and rejects ordinary allocator address reuse, preventing
raw stale aliases from reviving as successor objects within its bounded
provenance table. General atomics/concurrency,
pointer/allocator lifetime, full C ABI, portable SIMD/checked inline assembly,
and physical GPU execution remain explicitly fail-closed; unsupported
native object, static, and shared-object requests also fail closed rather than
silently producing the wrong artifact. The
atomic slice has compiler-reserved `AtomicI64` storage with unsafe receiver-only
operations, plus legacy raw i64 pointer transactions, a separate raw i32 futex
word boundary, and a bounded unsafe join-only worker slice on Linux x86-64 and
Apple Silicon; it is not a
general memory-order or threading model. The current passing count requires
an authoritative post-bootstrap release-gate run.
Its current checked native x86-64 allocator slice is
[`SystemAllocator`](docs/V2_ALLOCATOR_GUIDE.md): fallible allocate, zeroed
allocate, resize, and deallocate use capacity/alignment/generation-validated
handles. `Allocation` is compiler-opaque and affine: insertion into a local
aggregate moves the capability, the original binding becomes unavailable,
aggregate copies cannot duplicate it, and consuming an aggregate field
invalidates every alias to the same identity. A successful aggregate-field
`resize` applies the same transition and mints one live replacement. A
non-extern `@consumes @returns_owner` helper may make the same transfer only
when every terminal path returns its one exact `Allocation` parameter; the
annotation cannot authorize a fresh or ambiguous owner. Bounded retained
`fixed_buffer_allocator(...)` and `arena_allocator(...)` regions implement
checked byte access, generation-invalidating reset, and explicit `deinit`;
they do not establish a general allocator or heap-graph lifetime model. Legacy
`@memoryFence` emits `mfence` but is unsafe and is not a typed memory-order API.
This is not a raw-pointer memory-safety guarantee or a v2 release claim.

Native cross-target and self-hosting gates:

```sh
bash tests/run_native.sh
bash tests/run_native_arm64.sh
bash tests/run_arm64_selfhost.sh
# Native Apple Silicon macOS development gate (all rows must pass):
ZNC=./znc-macos-arm64 bash tests/run_macos_arm64_release.sh
```

Compiler-owned binary resources use `#embed("relative/path")` and evaluate to
`[]u8`. Exact bytes, including NUL and non-UTF-8 data, are supported by the
x86-64 and ARM64 executable backends. Paths are source-relative and are part of
the foreground cache identity; malformed, absolute, missing, and oversized
resources fail closed. See [the resource embedding contract](docs/RESOURCE_EMBEDDING.md)
and run `make test-resource-embed` for the focused conformance gate.

## Retired C-emitting compiler

The old `zagc` C-emitting compiler, its runtime, generated C files, and its
oracle suites are intentionally absent from this tree. They must not be
restored as a fallback. Use Git history if you need to study them:

```sh
git log --all -- zag-poc/selfhost/zagc.zag zag-poc/selfhost/codegen.zag
git show <commit>:zag-poc/selfhost/codegen.zag
```

The supported compiler is self-hosted `./znc`; x86-64 and ARM64 machine code,
Linux ELF, WASM, GPU MLIR frontend output, and the scoped signed macOS Mach-O
executable slice are emitted by Zag sources without Python, C, or Zig. The
Mach-O slice has the explicit unsupported modes in `docs/SUPPORT.md`; GPU MLIR
is not physical GPU execution.

Compiler speed, what was measured to improve it, and the measured
*non*-improvements worth not re-attempting are in
[`docs/PERFORMANCE.md`](docs/PERFORMANCE.md).

