# Rattle vs. Zag: Architectural Teardown & Engineering Roadmap

**Status & Provenance (Wave 8A)**
- **Rattle baseline inspected**: `anthropics/rattle` commit `3237c1496bb7566637d2bacf51c67d8c984d4e56` (December 17, 2026 research preview).
- **Zag baseline inspected**: `Sylorlabs/zag` branch `codex/foreground-session` commit `819411b714304e3ef3fc937c38eb47e726387f64` (Waves 1–8).
- **Evidence discipline**: All Rattle performance figures quoted in this document are explicitly labeled as **upstream preliminary claims** from Rattle's own READMEs (`rattle/examples/zlib/benchmark/README.md`, `rattle/examples/ray_tracer/README.md`), **not** measurements performed by Sylorlabs. Local Zag numbers referenced from `zag-poc/benchmarks/NATIVE_PERFORMANCE.md` and PR `#81` are labeled as prior repository records. Head-to-head numbers on identical hardware are produced only when `.github/workflows/rattle-head-to-head.yml` or `zag-poc/benchmarks/rattle-head-to-head/run_head_to_head.sh` executes on Linux x86-64 CI/workstations.

---

## 1. Executive Summary

Anthropic's **Rattle** and Sylorlabs' **Zag** attack the same structural crisis in systems software—writing high-performance native code that humans and AI agents can trust—from opposite ends of the design spectrum:

| Axis | Rattle (`3237c149`, Dec 17 2026) | Zag (`819411b7`, Waves 1–8) |
|---|---|---|
| **Primary thesis** | End-to-end formal verification from MIR down to x86-64 ELF bytes via a dependently-typed cubical proof assistant (**AnTT**) and a formal x86-64 + Linux 6.18 machine model. | Pure self-hosted systems + script language combining **compiler-proven effects** (`@realtime`, `@noalloc`, `@pure`, `@kernel`) with **Freedom-Space constructive synthesis** (`F(S,C,H)`) and zero external toolchain dependencies. |
| **Compiler stack** | Self-hosted Rattle compiler statically linked with **AnTT** (Rust) + musl; orchestrated by **Bazel**. | 100% pure Zag (`znc.zag` → `ncodegen`/`acodegen` → `x86`/`aarch64` → `elf`/`macho`); **zero** C, C++, LLVM, Rust, Bazel, Python, or libc in compiler or runtime (enforced by `check_pure_zag_tree.sh` and poisoned-`PATH` `run_native_authority.sh`). |
| **Bootstrap weight** | 6-stage bootstrap (Cargo → AnTT → Stage 1 AnTT-hosted compiler → Stages 2–5 fixpoint). Upstream docs state **4–6 hours on 12 cores, 32 GiB RAM**, ~45 min incremental compiler rebuild. | 3-generation byte-identical fixpoint (`bootstrap.sh`) enforced under a **1 GiB RAM cap** (`ZAG_BOOTSTRAP_MEMORY_MAX_BYTES=1073741824` in `run_v2_release_gate.sh`). |
| **Targets** | **x86-64 Linux (AVX2+ / x86-64-v3) only**, no glibc. | Linux x86-64 (static/dynamic ELF, kernel `ET_REL`), Linux ARM64 (native fixpoint), Apple Silicon macOS (signed PIE Mach-O), first-class `gpu-metal`, Vulkan/OpenGL/OpenCL compute (SPIR-V/GLSL), WASM emission. |
| **Backend optimization** | 3-tier verified codegen (`baseline`, `quick` + fuel-bounded `quick-specialize`, `O3` via `Mid`/`Low` IR with GVN, loop versioning/vectorization, SLP `mates`, validated regalloc). | Single-binary native pipeline (`parse` → `sema` → `typed` → `zir` → `vectorize` → `ncodegen`/`acodegen` → `vecwidth`/`vregalloc` → `regalloc` → `optimize` → `peephole`) + algebraic/logic synthesis (`affine_loop`, `recurrence_cycle`, `logic_complete`) + `znc batch` foreground session reuse. |
| **Verification model** | Machine-checked `IsCompiledFrom` refinement theorem (MIR → x86-64 bytes on formal model) + `requires`/`ensures` + `#[total]` + verified inline AVX-512 `asm fn`; **10,465+ backend `.antt` proof files**. | Static 10-bit effect lattice (`V2_EFFECT_MODEL.md`), `@total` SMT discharge (`smt.zag`), fail-closed ZIR/vector equivalence checks, precomputed offline proof-carrying catalogs (`logic_complete.zag`), differential/fuzz/sanitizer gates; **no MIR→machine-byte refinement theorem yet**. |
| **Notable blind spots** | Trusted, unverified frontend (known silent miscompilations); unverified `rattle` executable; theorem vacuously permits **stack overflow abort at any call**; no unified surface effect system; weak on fresh 4 KiB buffers (0.13×–0.21× vs `libdeflate`, upstream claim). | No formal machine-code refinement theorem; 8-byte word-stride layout for narrow arrays (`[]i32`) hurts memory-bound throughput; narrow SIMD/inline-asm coverage; 9 v2 release-gate categories still explicitly marked `UNSUPPORTED`. |

**Bottom line**: Today, Rattle is far ahead of Zag on **end-to-end backend formal verification**, **general-purpose scalar/loop O3 codegen maturity**, and **verified AVX-512 inline assembly**. Zag is far ahead of Rattle on **toolchain independence & bootstrap ergonomics (32× lower RAM, zero Rust/Bazel)**, **multi-architecture & GPU reach**, **compiler-enforced surface effect systems (`@realtime`/`@noalloc`/`@kernel`)**, and **programmer/agent ergonomics without manual cubical proof engineering**.

---

## 2. Backend Architecture Comparison

### 2.1 Rattle's 3-Tier Verified Backend (`rattle/compiler/backend/`)

Rattle separates compilation speed from peak throughput by maintaining **three distinct verified x86-64 code generators** that all conform to a single calling convention (`codegen/baseline/refinement/specs/Convention.antt`):

1. **Tier 0 — `baseline` (`codegen/baseline/`)**:
   - Single-pass MIR → x86-64 emitter that keeps every local in the stack frame.
   - Compiles generic functions once using Swift-style runtime layout descriptor tables (`abi/tables/`).
   - Serves as the mandatory **fallback** whenever `quick` or `O3` declines a function (e.g., `with_witness`, unsupported vector shapes, >2 MiB frames, or table overflow) and emits all thunks and statics.
2. **Tier 1 — `quick` + `quick-specialize` (`passes/quick-specialize/`, `codegen/quick/`)**:
   - Built to hit Rattle's fast-iteration target (upstream goal: 10× faster debug builds than `rustc` and `<100 ms` incremental edit-to-binary).
   - `quick-specialize` performs a fuel-bounded (`N × (size + 64)` + free first copies up to `N²/4`) single walk over decoded flat instructions, monomorphizing hot generics, inlining small callees, and routing `Option`/`Result` returns straight to caller `match` arms.
   - `codegen/quick` runs 7 proved linear-ish passes: **Read → Promote → Recall/Decide → Thread → Sweep → Allocate → Emit**. It handles up to 128-byte vectors (fast 16-byte integer lane path + scalar fallback), conditional moves, binary-search/jump-table switches, and simple stack-slot reuse.
   - Trade-off acknowledged in upstream README: speed falls off a cliff when a caller exhausts fuel and drops into shared generic code, or when arguments nest >120 deep; a pathological unexecuted specialization tree can still consume ~1 s and 900 MiB.
3. **Tier 2 — `O3` (`passes/optimize/`, `codegen/optimizing/`)**:
   - Whole-program (or per-crate) wave-scheduled parallel MIR optimizer: `specialize`, `resolve`, `separate`, `inline`, `propagate`, `sweep`, `pick`, `promote` (SROA), `split`, `control`, `devirtualize`, plus dedicated passes for `prune`, `statics`, `atomics`, and `recursion`.
   - Function-local backend lowers MIR → **Mid** → **Low** → x86-64 bytes (`x86-64-v3`):
     - `simplify`: staged SSA GVN with integer ranges (`walk`), loop shaping/peeling/rotation/versioning/unswitching, bounds-check elimination, partial load redundancy (`motion/carried`), superword vectorization (`sink/packs` + `mates`), store merging, and code sinking.
     - `vector`: proved single-block loop vectorizer (`<=128` instrs, `<=12` memory ranges, `<=8` reductions) emitting runtime alias and bit-width guards with scalar tail fallback.
     - `select_base` + `x86/select` + `x86/double` (joining pairs of 128-bit vector ops into 256-bit AVX2), untrusted register allocator `alloc` verified post-hoc by `check_alloc`, tail merging (`tails`/`share`), and block layout (`order`).
   - **Resource cost**: Each worker thread maps **7 GiB of virtual address space** in lazy zeroed pages (`worker/src/zeroed.rt`) backing tables for up to 500,000 blocks and 2,000,000 instructions. Note that contrary to casual summaries, Rattle's own `rattle-*` benchmark builds in `examples/zlib/benchmark/README.md` do **not** currently use PGO ("Our builds have no profile, and only `rattle-assembly` is for a particular processor")—Rattle's harness actually applies PGO to the competing C/C++/Rust/Lean baselines, making its warm O3 throughput even more impressive, while also showing room for future PGO in both Rattle and Zag.

### 2.2 Zag's Self-Hosted ZIR + Freedom-Space Backend (`zag-poc/selfhost/`)

Zag takes a unified, low-footprint, multi-target architecture:

- **Single self-contained binary (`znc`)**: Parses, type-checks (`typed.zag`), effect-checks (`sema.zag`), optionally runs `@total` SMT checks (`smt.zag`) and leak/efficiency analysis (`analyze.zag`), lowers into versioned **ZIR** (`zir.zag`), runs auto-vectorization (`vectorize.zag`) and algebraic/constructive passes (`affine_loop.zag`, `recurrence_cycle.zag`, `logic_complete.zag`), lowers to target ISA (`ncodegen.zag` for x86-64, `acodegen.zag` for ARM64, `i386_codegen.zag` for i686, `spirv.zag`/`msl.zag`/`glsl.zag`/`cuda_ptx.zag` for GPUs, `wasm.zag` for WASM), allocates vector and scalar registers (`vecwidth.zag`, `vregalloc.zag`, `regalloc.zag`), runs `optimize.zag` and `peephole.zag`, encodes raw machine bytes (`x86.zag`, `aarch64.zag`), and writes signed/static/dynamic executables or relocatable objects directly (`elf.zag`, `macho_arm64.zag`, `driver_elf.zag`).
- **Freedom-Space constructive synthesis (`docs/IMPLEMENTATION_CHOICE.md`)**: Instead of only hand-authoring hundreds of local IR rewrite rules, Zag models permitted computations `F(S,C,H)` constrained by caller-observable behavior:
  - *Exact Boolean synthesis*: Offline-precomputed catalog of 6,561 canonical 3-input observation queries (`logic_complete.zag`) with replayable observation certificates.
  - *Algebraic recurrence synthesis*: Proved affine and modular-power loop composition (`affine_loop.zag`, `recurrence_cycle.zag`) that automatically replaces `O(N)` runtime-input recurrences with `O(log N)` fast-forwarding (e.g., `NATIVE_PERFORMANCE.md` records a 50M-step runtime-input recurrence dropping from 104.62 ms to 1.48 ms wall time / 0.16 ms child CPU, beating GCC `-O3` 43.88 ms and LLVM/Rust 10.83 ms).
- **Foreground incremental session (`znc batch`, `edit_session.zag`, `foreground_cache.zag`)**: Keeps function instruction streams in memory across edits without a mandatory resident optimizer daemon, reusing unchanged verified functions when signatures, effects, and schemas match and shifting local labels deterministically.
- **Architectural weaknesses in Zag's current backend**:
  1. `ncodegen.zag` (~810 KiB) and `acodegen.zag` (~552 KiB) still carry legacy AST-direct paths alongside ZIR-direct lowering; not all programs take the ZIR + vectorize fast path.
  2. **Word-stride array layout**: Narrow scalar arrays (`[]i32`, `*i32`, `*f32`) currently occupy 8-byte slots in native codegen (`programs/sort_bench.zag`, `benchmarks/NATIVE_PERFORMANCE.md`), doubling cache footprint and halving SIMD lane density compared to packed 4-byte layouts in C++/Rust/Rattle.
  3. **Missing mid-level SSA optimization stack**: Zag lacks Rattle O3's general SSA GVN with range tracking, LICM/partial load redundancy elimination, loop rotation/unswitching, SROA/struct-field splitting, and general auto-vectorization over arbitrary 1-block float/byte loops.

---

## 3. Proof & Safety Architecture Comparison

### 3.1 Rattle's AnTT Cubical Proof Architecture

Rattle's verification story is built on **CompCert-style compiler refinement** + **Iris/RustBelt/RefinedRust-style separation logic** mechanized in **AnTT** (Cartesian cubical type theory with higher inductive types):

- **What it proves**:
  - For every verified function, `requires`/`ensures` contracts over MIR, memory safety of both safe and `unsafe` blocks (zero UB on any input or thread schedule), panic-freedom, termination (`#[total]`), and deadlock-freedom (`total_if`).
  - For the compiler backend, `IsCompiledFrom` (`compiler/backend/refinement/README.md`) proves that every fair execution of the emitted x86-64 ELF bytes on the formal x86-64-v3 + Linux 6.18 model refines a fair execution of the MIR.
  - Even hand-written inline AVX-512 assembly (`asm fn` with explicit `machine_code [...]` + Rattle fallback body) is verified against the same AnTT specification (`routines_are_tame`, `IsBuiltWithRoutines`).
- **The hidden cost and real holes (from `rattle/docs/THREAT_MODEL.md`)**:
  1. **Massive manual proof volume**: Our read-only repository tree inspection of `rattle/compiler/backend/` alone shows **1,979 `.antt` files** under `passes/` and **6,667+ `.antt` files** under `codegen/` (truncated at API tree limits; ~10,465 backend `.antt` files across `compiler/backend/`), dwarfing the `.rt` compiler implementation by roughly 4:1–5:1.
  2. **`twin` duplication tax**: Because AnTT contracts cannot call Rattle functions directly, specifications must duplicate executable Rattle logic as AnTT `twin` definitions (e.g., `format/specs/Zlib.antt` duplicating `format/src/zlib.rt`) and prove equivalence between them.
  3. **Trusted, buggy frontend**: Surface Rattle has no formal semantics. The frontend lowering surface source to MIR is **unverified** and documented as having dozens of bugs found in audits, including silent miscompilations (e.g., resolving the wrong method) that still pass verification because the proof targets the wrong MIR.
  4. **Stack-overflow vacuity**: `IsCompiledFrom` permits the executable to abort with a stack overflow at *any* call, and table exhaustion at generic dispatch. As Rattle's own threat model bluntly states: *"a program that overflows its stack immediately satisfies any contract, so you still need to run it to know that it makes progress."*
  5. **Unverified compiler binary & AnTT kernel**: The `rattle` binary statically links Rust-written AnTT (whose kernel and elaborator have *"no person [who] has read the kernel line by line"*) plus musl, and is built without checking proofs during bootstrap. Known soundness holes include stale AnTT caches and implicit-inference-dependent custom axioms.
  6. **No surface effect system or resource bounds**: Rattle's root `README.md` lists unified effects, abort-freedom for stack/heap overflows, constant-time/side-channel proofs, and FFI composition as **unsolved open questions**.

### 3.2 Zag's Effect System + Constructive Proof-Carrying Architecture

Zag deliberately avoids asking ordinary programmers (or agents writing application code) to maintain 10,000+ lines of dependent-type proof scripts:

- **10-bit surface effect lattice (`docs/V2_EFFECT_MODEL.md`)**: Inferred monotonically to a fixed point across the typed call graph (`Alloc`, `Panic`, `IO`, `Lock`, `Raises`, `Unsafe`, `Atomic`, `FFI`, `Device`, `GPUHost`). Exclusions (`@noalloc`, `@realtime`, `@pure`, `@kernel`) are compiler-enforced across direct calls, reassigned function-valued locals, concrete methods, generic callbacks, and aggregate effect rows—failing closed on unqualified indirect dispatch.
- **Targeted proof-carrying synthesis**: Instead of manually proving every pass for all programs, Zag focuses on deterministic, replayable certificates for specific synthesis/optimization domains (Boolean observation masks, exact affine/modular recurrence guards, checked `@total` SMT discharge, and bounded ZIR vector equivalence checks).
- **Explicit honesty about TCB**: Zag's `V2_SUPPORT_MATRIX.generated.md` is generated directly from fail-closed gate scripts (`run_v2_release_gate.sh`) and refuses to mark v2 supported while 9 core categories (memory provenance, general lifetimes/allocators, MMIO certification, concurrency/fences, general C ABI, full SIMD/asm, Linux native DRM submission, complete sanitizers, verification map) remain incomplete.
- **What Zag does NOT yet prove**: Zag has **no machine-checked refinement theorem** connecting ZIR to emitted x86-64/ARM64 ELF/Mach-O bytes, no formal processor model, no separation-logic verification of `unsafe` pointer manipulation, and no verified inline assembly. A codegen bug in `ncodegen.zag` or `x86.zag` is caught only by differential testing, fuzzing, and the 3-generation bootstrap fixpoint—not by a kernel-checked mathematical proof.

---

## 4. Brutally Honest Scorecard: Where Rattle Beats Zag Today

We must not sugarcoat where Rattle is objectively superior as of December 2026:

1. **End-to-end MIR → machine-byte formal verification**: Rattle proves that its entire optimizing backend (`passes/optimize`, `Mid`, `Low`, `simplify`, `vector`, `x86/select`, `check_alloc`, `emit`) preserves MIR semantics down to exact x86-64 instruction bytes on a formal x86-64-v3 + Linux 6.18 model. Zag has nothing comparable yet.
2. **Verified inline AVX-512 & AVX2 assembly (`asm fn`)**: Rattle lets systems authors write hand-tuned AVX-512 (`vpermb`, `vpmullq`, `vpaddq`, `vmovdqu64`) and AVX2/FMA BVH traversal kernels *and prove them equivalent to high-level specs*. Zag's v2 gate currently marks broad SIMD and inline assembly `REQUIRED FAILURE: UNSUPPORTED` (only 5 scalar intrinsics + bounded SSE2/NEON `i32x4` add/sub/bitwise exist).
3. **General-purpose O3 backend maturity**: Rattle's `Mid`/`Low` SSA optimizer has full GVN with integer range propagation, loop rotation/versioning/unswitching, bounds-check elimination, SROA (`promote`/`split`), SLP vectorization (`mates`), and a verified loop vectorizer (`vector`). On general scalar, parsing, and memory-bound loops (like PR `#81`'s 1M-row station aggregation where Zag trailed C++ by 2.07×–3.06×), Rattle's O3 backend is designed to be competitive with LLVM O3, whereas Zag's `ncodegen` still leaves substantial scalar/memory performance on the table.
4. **Mature verified flagship workloads**: Rattle ships two genuinely impressive end-to-end verified systems:
   - *Verified `zlib`*: Upstream preliminary claims on AMD Zen 5 report **1.69×–2.10×** faster Level-6 compression and **1.51×–1.56×** faster decompression than PGO-built `libdeflate` on held-out warm files (and 4.6×–5.8× over `lean-zip-pgo`).
   - *Verified BVH path tracer*: Proved from Kajiya's rendering equation over exact reals (`SpecConverges`) down to IEEE-754 SIMD + threads; upstream preliminary claims report **0.9×–1.0×** of Intel Embree 4.4 render time on 5M–11.4M-shape scenes.
5. **Verified unsafe memory safety & concurrency**: Using Iris/RustBelt-style separation logic + Polonius-inspired borrow checking, Rattle proves data-race freedom and UB freedom *even inside `unsafe` blocks* (e.g., multi-threaded BVH partitioning). Zag's edition-2027 ownership/borrow/provenance model is still incomplete.

---

## 5. Where Zag Beats — or Can Beat — Rattle

1. **Zero-dependency self-hosted bootstrap & 32× smaller memory footprint**:
   - Rattle requires Rust (`rustup` + musl target), Cargo, Bazel/Bazelisk, gcc, network access, **32 GiB RAM, and 4–6 hours on 12 cores** to bootstrap (45 min to rebuild after a compiler edit).
   - Zag bootstraps from a single static native seed with **zero external compilers, assemblers, linkers, libc, Rust, or Bazel**, enforcing a **1 GiB RAM ceiling** (`ZAG_BOOTSTRAP_MEMORY_MAX_BYTES=1073741824`) and converging to a 3-generation byte-identical fixpoint in minutes on standard 2–4 core CI runners.
2. **Multi-architecture & heterogeneous GPU reach**:
   - Rattle is strictly locked to **x86-64 Linux (AVX2+, no glibc)**; cross-target verification is an open research question in Rattle's README.
   - Zag natively compiles and self-hosts on **Linux x86-64** and **Linux ARM64**, builds signed PIE Mach-O binaries + first-class **`gpu-metal`** on **Apple Silicon macOS**, and emits **SPIR-V / GLSL / PTX / WASM** plus Linux kernel driver `ET_REL` objects from the same binary.
3. **Fresh small-buffer & cold-process latency (Rattle's documented Achilles' heel)**:
   - In Rattle's own `examples/zlib/benchmark/README.md` (upstream preliminary claims), on **fresh 4 KiB inputs**, Rattle collapses to **0.13×–0.21×** of `libdeflate` at Level 6, **0.23×–0.36×** on decoding, and **0.12×–0.30×** vs ISA-L at Level 1—losing to every unverified codec because of per-call state allocation and startup/page-touch overhead.
   - Zag's static syscall-direct binaries, tiny footprint, `@noalloc` / fixed-buffer / arena primitives, and zero libc/allocator startup tax are structurally positioned to crush small-buffer and fresh-process workloads once word-stride and scalar codegen overhead are closed.
4. **First-class surface effect system (`@realtime`, `@noalloc`, `@pure`, `@kernel`)**:
   - Rattle lacks a unified surface effect system and cannot prevent heap allocation or stack overflow in hard real-time audio/DSP/embedded/GPU contexts.
   - Zag already enforces its 10-bit effect lattice statically across direct, indirect, generic, and GPU-kernel boundaries, directly ruling out `Alloc`, `IO`, and `Lock` in `@realtime` and host effects in `@kernel`.
5. **Automatic Freedom-Space discovery vs. manual AnTT proof burden**:
   - Rattle's proofs are *post-hoc verification* of human/AI-written implementations (requiring ~10,465 backend `.antt` files + `twin` duplication). Even with strong LLMs, maintaining cubical proofs for every algorithmic rewrite is an enormous drag on velocity.
   - Zag's constructive synthesis discovers asymptotically superior implementations automatically from concise high-level code (already demonstrated by automatic `O(N) → O(log N)` affine/modular recurrence recognition beating GCC `-O3` and LLVM `-O3` on runtime-input loops, and exact 3-input Boolean observation synthesis), while keeping ordinary syntax accessible to Python/systems engineers without learning dependent type theory.
6. **Foreground compile latency without 7 GiB/thread worker tables**:
   - Rattle's O3 backend reserves 7 GiB of virtual address space per worker thread and repeats whole-program specialization on edits; Zag's `znc` cold small-file compile-and-link was already measured at ~5.8–22.3 ms in `NATIVE_PERFORMANCE.md` (faster than GCC/G++/rustc), with `znc batch` adding deterministic in-memory function reuse across edits.

---

## 6. Concrete Engineering Roadmap: Beating Rattle on Every Axis

To close every gap where Rattle leads while widening Zag's structural advantages, Zag should execute five focused engineering waves:

### Axis 1 — Close the Scalar & Memory-Bound Throughput Gap (Target: match/beat `g++/clang++ -O3 -march=native` and Rattle `O3`)
1. **Packed native array & slice layouts (`[]i32`, `[]f32`, `[]u16`)**: Eliminate the 8-byte word-stride legacy layout in `ncodegen.zag` and `acodegen.zag` for dense primitive slices and local arrays. Immediate 2× cache-bandwidth and SIMD-lane-density win on `station_agg_bench`, `stencil_2d_bench`, and `ray_sphere_bench`.
2. **Complete ZIR-direct SSA middle-end (`zir.zag`, `optimize.zag`)**:
   - Promote all workloads out of legacy AST-direct codegen onto a unified SSA ZIR pipeline.
   - Implement **GVN with integer range analysis** (eliminating redundant bounds/zero/overflow checks and sign-extensions inside hot loops), **LICM & loop-carried load promotion**, **SROA / struct-field splitting** (critical for `Vec3`/ray packets), and **linear-scan/graph-coloring SSA register allocation** with loop-depth spill weights.
3. **General single-block loop auto-vectorizer (`vectorize.zag`, `vecwidth.zag`)**:
   - Extend beyond reduction-only loops to cover general affine-indexed `f64`/`f32`/`i32`/`u8` loops (stencil sweeps, ray-sphere packet tests, Adler-32 chunk accumulation) with runtime alias guards + AVX2/AVX-512 (x86-64) and NEON/SVE (ARM64) lowering.

### Axis 2 — Beat Rattle on Fresh Small-Buffer & Real-Time Workloads (4 KiB–32 KiB)
1. **Zero-allocation `@noalloc` / `@realtime` codec & kernel idioms**: Keep scratch/hash/window tables stack- or caller-arena-owned (zero `mmap`/allocator syscalls per call) and verify with Zag's existing `@noalloc` effect checker—directly targeting the 0.13×–0.21× fresh-4 KiB hole in Rattle's zlib design.
2. **Sub-10 ms incremental edit-to-binary across multi-file projects**: Extend `znc batch` / `edit_session.zag` so register-allocated and encoded machine-code chunks (not only pre-regalloc instruction lists) are reused per function with minimal ELF patch-up, beating Rattle's `<100 ms` incremental target by an order of magnitude without a 32 GiB toolchain.

### Axis 3 — Close the Formal Soundness Gap Without a 10,000-File Proof Tax
1. **Translation validation for ZIR optimization passes (CompCert/Alive2-style, self-hosted)**:
   - Follow Rattle's best architectural insight—*"searches aren't trusted; a small proved checker validates the result"*—without adopting manual cubical proofs for every optimization.
   - Add a small, auditable, deterministic **ZIR equivalence & allocation validator** (`zir_check.zag`) that independently verifies `regalloc`, `optimize`, `vectorize`, and Freedom-Space rewrites per function before emission, emitting compact proof receipts (`build_evidence.zag`).
2. **Machine-checked ISA encoder differential & formal semantics bridge**:
   - Cross-validate `x86.zag` and `aarch64.zag` byte encodings against an independent executable ISA oracle in CI for every emitted opcode family, and close the frontend-to-ZIR trust gap by making ZIR carry exact origin/type/effect proofs (addressing Rattle's own unverified-frontend weakness).
3. **Static stack-bound certification for `@realtime` functions**:
   - Solve the problem Rattle explicitly leaves open: compute exact worst-case static call-graph frame bounds for acyclic `@realtime`/`@noalloc` call graphs so a verified real-time binary is provably immune to the stack-overflow escape hatch in Rattle's `IsCompiledFrom`.

### Axis 4 — Verified Portable SIMD & Target-Checked Intrinsics (Instead of x86-Only `asm fn`)
1. **First-class portable vector types (`f32x8`, `f64x4`, `i32x8`, `u8x32`)** lowering cleanly to AVX2/AVX-512 on x86-64, NEON on ARM64, and SPIR-V/MSL on GPUs, plus target-feature-gated intrinsics checked by the effect/capability system.
2. **Bounded equivalence certificates for hand-tuned kernels**: Allow optional target-specialized kernel implementations paired with a pure Zag reference body and bounded/SMT equivalence check—delivering Rattle `asm fn`'s safety guarantee across **both** x86-64 and ARM64/GPU without writing 500-line `.antt` proofs per kernel.

### Axis 5 — Continuous Honest Benchmarking & Held-Out Verification
1. Run `zag-poc/benchmarks/rattle-head-to-head/run_head_to_head.sh` via `.github/workflows/rattle-head-to-head.yml` on every major backend wave against `g++`/`clang++ -O3 -march=native`, Rust, Zig, and (when supplied) Rattle binaries.
2. Enforce Rattle's fairness rules—warm vs. fresh processes, independent checksum verification, median-of-medians + geometric mean, no silent drops—plus Zag's stricter compile-time, edit-to-binary, peak-RSS, and binary-size tracking, publishing every loss openly until Zag wins across all axes.
