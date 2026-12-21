# Wave 12 — Section 8: Source Migration & Authorized Binary Recovery (4 Conversion Levels)

## 1. Executive Summary & Design Principles

This document specifies and reports verified end-to-end results for Zag's **Pure-Zag Source Migration Engine** and **Authorized Binary Recovery Prototype** (`selfhost/zag_migrate.zag`, `tests/zag_migrate_test.zag`, `tests/run_wave12_migration.sh`).

Four non-negotiable engineering principles govern the design:

1. **Four User-Selectable Conversion Levels (`L1`..`L4`):** Programmers choose the exact point on the fidelity-vs-modernization spectrum—from raw, structure-preserving recovery (`MIG_L1_RAW`) to specification-driven adaptive reconstruction (`MIG_L4_ADAPTIVE`).
2. **Zero Silent Drops (Fail-Closed Preservation):** Unsupported source constructs (`eval()`, `exec()`, dynamic `__import__()`, `async`/`await`, DOM/browser APIs, external third-party libraries, `malloc`/`dlopen`/FFI, inline `asm`/`goto`) and unknown machine opcodes (`ud2`, unrecognized x86-64 encodings) are **never** silently deleted. Every unsupported construct emits an explicit `// UNRESOLVED_MIGRATION:` (or `// UNCERTAIN:`) marker with exact source line / byte offset and reason code, records an entry in `MigrationReport.unresolved`, refuses false `@pure` or `VERIFIED_COMPLETE` claims, and lowers `confidence_bps` honestly.
3. **Privacy-Safe Dependency Discovery:** Static dependency scanning (`mig_discover_dependencies`) classifies `APP_LOGIC`, `EXTERNAL_LIB`, `OS_DRIVER`, `BROWSER_RUNTIME`, and `ASSET_CONFIG` while strictly refusing and redacting credential/secret/private-file references (`.env`, `.ssh`, `id_rsa`, `id_ed25519`, `password`, `secret`, `api_key`, `credential`, `/home/`, `/Users/`).
4. **Pure-Zag Self-Hosting Discipline:** The entire migration and binary-recovery engine is implemented in pure Zag (edition-2026) using flat value structs in `ArrayList[T]`, paired `make`/`free`, explicit types on every `let`, and zero `.py`/`.c`/`.cpp`/`.rs`/`.js`/`.h` source files inside `zag-poc/`.

---

## 2. The Four User-Selectable Conversion Levels

| Level | Constant | Primary Goal | Emitted Zag Characteristics | Effect / Spec Guarantees |
| :--- | :--- | :--- | :--- | :--- |
| **Level 1** | `MIG_L1_RAW` | Raw Recovery | Preserves original statement order and control flow verbatim (`// RAW_STMT [line N]`); flags dynamic type inference and uncertain constructs with explicit `// UNCERTAIN:` markers. For binaries, emits an exact x86-64 GPR/flags/stack register state machine. | Exact machine/statement semantics preserved; no effect-contract claims; confidence reflects uncertainty count. |
| **Level 2** | `MIG_L2_STRUCTURED` | Structured Recovery | Recovers clean functions, explicit Zag types (`i64`, `*i64`, `i32`), structured `while` loops from Python `for range` and C/JS `for`, clean `if`/`else`, and paired `_zag_malloc`/`_zag_free` lifecycle cleanup. For binaries, eliminates frame boilerplate (`push/pop rbp`, `sub rsp`) and lifts to named register variables with zero heap allocation when register-allocated. | Behavioral parity with clean Zag module structure; preserves all `// UNRESOLVED_MIGRATION:` / `// UNCERTAIN:` markers. |
| **Level 3** | `MIG_L3_IDIOMATIC` | Idiomatic Migration | Produces maintainable native Zag: normalizes `camelCase` identifiers (e.g., JS/TS `computeFoldStep` -> `compute_fold_step`) consistently across declarations, parameters, locals, and call sites; attaches `@pure @noalloc` on statically proven pure scalar functions and `@noalloc` on proven zero-allocation buffer kernels. | Static effect proof (`has_io == 0 && has_alloc == 0 && has_unresolved == 0` plus transitive callee check). Never attaches `@pure` to functions with unresolved constructs or I/O. |
| **Level 4** | `MIG_L4_ADAPTIVE` | Adaptive Reconstruction | Recovers intended program specification (`// @spec function`, `status`, `effect_contract`, `complexity_class`, `freedom_space`) and emits workload-specialization dispatch hooks (`fn <name>_adaptive(workload_hint: i32, ...)`) routing low-latency scalar vs. throughput-specialized lanes while preserving exact observable semantics. | Emits `VERIFIED_COMPLETE` and adaptive dispatch hooks **only** for fully resolved functions; marks functions with unresolved constructs `PARTIAL_UNRESOLVED` and refuses hook synthesis. |

### Honest Confidence Scoring (`confidence_bps`, `0..10000`)

- Base score: `10000` (100.00%).
- Source migration: penalizes `-2200` bps per `unresolved` construct (and caps strictly at `<= 7800` whenever `unresolved_count > 0`) and `-250` bps per `L1` `UNCERTAIN` marker; floors at `500` when partial functions were migrated, or `0` when zero functions/statements succeeded.
- ELF64 binary recovery: penalizes `-2000` bps per `unknown` / `syscall` / unresolved `call` opcode (capped `<= 7500` whenever `unknown_opcodes > 0`).

---

## 3. Multi-Language Migration Roadmap

### Implemented & Verified in Wave 12 (`selfhost/zag_migrate.zag`)

- **Python (`LANG_PYTHON`):** Indentation-driven block parser, `def` (with optional type hints), arithmetic (`+ - * // %`), bitwise ops (`& | ^ << >>`), `if`/`elif`/`else`, `while`, `for i in range(n | a,b | a,b,step)`, local array literals (`[...]`) and indexing (`arr[i]`), compound assignments, `print(...)`, `if __name__ == "__main__":` flattening, and unsupported detection (`eval`, `exec`, `__import__`, `async`/`await`, `try`/`except`, `with`, `class`, `yield`, external `import`).
- **C (`LANG_C`):** Brace-block parser, `#include` handling, integer/pointer types (`int`, `long`, `long long`, `int64_t`, `uint64_t`, `size_t`, `T*`, `T[]`), array initializers (`{...}`), `if`/`else if`/`else`, `while`, affine `for`, `++`/`--`, compound assignments, `printf("%lld\n", ...)` and labeled `printf("k=%lld\n", ...)`, and unsupported detection (`malloc`/`calloc`/`realloc`/`free`, `dlopen`/`dlsym`, `asm`/`__asm__`, `goto`, non-standard headers).
- **JavaScript / TypeScript (`LANG_JS_TS`):** Brace-block parser, `function` with optional TypeScript type annotations (`: number`, `: number[]`, `: void`), `let`/`const`/`var`, `===`/`!==`, `Math.imul`/`Math.trunc`/`Math.floor`, `if`/`else`, `while`, `for`, array literals & indexing, `console.log(...)`, L3 `camelCase` -> `snake_case` normalization, and unsupported detection (`eval`, `async`/`await`, `Promise`, `document.*`/`window.*`/`fetch`, `require`/`import`).

### Staged Roadmap for Additional Languages

| Target Language | Primary Frontend & Semantic Lowering Work | Zag Target Mapping | Hard Boundaries Flagged as `UNRESOLVED_MIGRATION` |
| :--- | :--- | :--- | :--- |
| **C++ (C++11..23)** | Templates, RAII destructors, `std::vector`/`std::span`, namespaces, operator overloading, `constexpr`. | Value structs + generics `[T]`, `defer` for deterministic RAII cleanup, `ArrayList[T]`, `@noalloc`/`@pure` contracts. | Exceptions (`try`/`catch`/`throw`), multiple virtual inheritance, RTTI (`dynamic_cast`), raw placement-new, SFINAE/TMP metaprograms. |
| **Rust** | Borrow checker annotations, `enum` tagged unions + `match`, `Option`/`Result`, iterators, slices `&[T]`. | Zag `union` + `switch`, `@owned`/`@borrows`/`@borrows_mut`/`@consumes` resource contracts, error unions, `@pure`/`@noalloc`. | `unsafe` raw pointer aliasing, procedural macros, `async`/Tokio executors, trait objects (`dyn Trait` vtables) until v2 interface parity. |
| **Java** | Class hierarchy, bytecode/source AST, primitive vs boxed types, `ArrayList`/`HashMap`, `try-with-resources`. | Flat value structs + `ArrayList[T]`/`HashMap`, deterministic `defer` resource release, explicit error returns. | Reflection (`java.lang.reflect`), dynamic class loading, JNI native bindings, arbitrary GC cycles without bounded ownership. |
| **Swift** | Value `struct` vs reference `class`, optionals, ARC ownership, protocols, `guard`/`defer`. | Zag structs, optionals, `@resource` deterministic ownership (replacing ARC refcount traffic), `defer`. | Objective-C runtime dispatch (`@objc`), Cocoa/AppKit/UIKit platform frameworks, Swift concurrency actors (`async`/`await`). |

---

## 4. Static + Isolated-Sandbox Dependency Discovery

### Static Discovery (Implemented: `mig_discover_dependencies`)

Every source migration automatically runs static dependency scanning over imports, `#include`s, string literals, and API tokens, partitioning discovered references into five explicit boundary classes:

1. **`APP_LOGIC`:** Relative local modules (`./...`, `../...`, quoted local headers) eligible for direct source-to-Zag migration.
2. **`EXTERNAL_LIB`:** Third-party packages, system headers, and shared libraries (`lodash`, `numpy`, `.so`/`.dylib`/`.dll`) requiring either Zag stdlib substitution or `@cabi` FFI shims.
3. **`OS_DRIVER`:** Kernel, device, and hardware driver interfaces (`/dev/dri/...`, `ioctl`, `mmap`, `dlopen`, `<linux/...>`, `vulkan`, `libcuda`, `subprocess`) mapped to Zag's `std/driver*` / `std/os_*` boundaries.
4. **`BROWSER_RUNTIME`:** Browser-hosted DOM, storage, animation, and network APIs (`document.*`, `window.*`, `localStorage`, `requestAnimationFrame`, `fetch`, `WebGL`).
5. **`ASSET_CONFIG`:** Non-code runtime assets and public configuration keys (`.json`, `.toml`, `.yaml`, `.conf`, `.css`, `.woff2`, `.ttf`, `.svg`, `.png`, non-secret env var names).

### Strict Privacy & Credential Non-Collection Gate

`mig_is_private_or_secret` filters every candidate dependency before recording. Any path or identifier referencing `.env`, `.ssh`, `id_rsa`, `id_ed25519`, `shadow`, `passwd`, `secret`, `password`, `api_key`, `apikey`, `private_key`, `credential`, `auth_token`, `aws_access`, `bearer`, `/home/`, or `/Users/` is **refused**, incremented in `skipped_private_refs`, and never stored in `MigDepManifest.deps` or emitted logs.

### Isolated-Sandbox Dynamic Discovery (Next-Stage Design)

Static analysis cannot observe dynamically constructed `dlopen()` paths, lazy asset bundles, or plugin directories. For opt-in dynamic discovery on authorized workspaces:

- Run the target application strictly inside an **unprivileged, network-disabled, read-only rootfs sandbox** (Linux user/mount/net namespaces + seccomp-bpf trace of `openat`/`statx`).
- Mount **only** the project workspace and synthetic fixture inputs—never the developer's `$HOME`, `~/.ssh`, keyrings, or real `.env` files.
- Intersect observed runtime file opens with the same `mig_is_private_or_secret` deny-list and emit a reproducible `MigDepManifest` diff highlighting dynamically loaded libraries (`EXTERNAL_LIB`/`OS_DRIVER`) vs. static assets (`ASSET_CONFIG`).

---

## 5. Browser-App Preservation vs. Native Zag Reconstruction

Browser applications combine pure application logic with an enormous browser runtime (HTML parser, CSS cascade/flexbox/grid layout engine, font shaping, compositor animations, accessibility trees, and Web APIs). Migrating a browser app blindly destroys accessibility and layout fidelity. Zag enforces an explicit boundary decision per subsystem:

| Subsystem | Default Strategy: **Retain Browser Runtime** | Opt-In Strategy: **Native Zag Reconstruction** |
| :--- | :--- | :--- |
| **Compute, Parsing, State Reducers, Protocol Codecs** | **Migrate to Zag immediately (L2 -> L3 -> L4)**, compiled to WASM or native companion service via IPC/FFI. | Native Zag directly (`@pure @noalloc @realtime`). |
| **DOM Tree & CSS Layout (Flex/Grid/Cascade/Text Shaping)** | **Retain browser/webview runtime**; mark `document.*` / CSS bindings as `BROWSER_RUNTIME` + `UNRESOLVED_MIGRATION` rather than faking layout. | Only for bounded, explicitly specified native UI surfaces with deterministic layout constraints and golden visual regression tests. |
| **Accessibility (ARIA, Focus Order, Screen Readers)** | **Retain browser accessibility tree** (Chromium/WebKit AXTree -> AT-SPI/UIA/VoiceOver) until native OS accessibility bridge parity is verified. | Requires explicit native platform AX adapters (Linux AT-SPI2, macOS NSAccessibility, Windows UIA) verified with screen-reader conformance suites; never silently drop ARIA attributes. |
| **Animations & Compositing (`requestAnimationFrame`, CSS Transitions)** | **Retain browser compositor** for DOM/CSS animations; keep frame timing decoupled from Zag business logic. | Native GPU/Vulkan/Metal frame loop (`std/vulkan_runtime.zag`, `std/metal_loader.zag`) for data-vis, audio/video editors, or CAD viewports. |
| **Client State & Persistence (`localStorage`, IndexedDB, `fetch`)** | Keep thin JS/TS adapter layer bridging browser storage/network to pure Zag state-transition kernels. | Replace with `std/database_kv.zag`, `std/sqlite_kv.zag`, and `std/http1.zag` / `std/websocket.zag` when moving fully off-browser. |

---

## 6. Incremental Module-by-Module Migration Path

Large codebases cannot safely perform "big-bang" rewrites. Zag's 4-level migrator supports a deterministic strangler-fig workflow:

1. **Discover & Partition:** Run `mig_discover_dependencies` across the repository to separate pure `APP_LOGIC` leaf modules (zero `BROWSER_RUNTIME`/`OS_DRIVER` dependencies) from platform-coupled shells.
2. **Lift Leaf Modules at L1/L2:** Migrate one leaf module at `MIG_L1_RAW` or `MIG_L2_STRUCTURED`. Any `// UNRESOLVED_MIGRATION:` markers immediately pinpoint exact lines requiring either a thin `@cabi` shim or manual review.
3. **Establish Bit-Exact Differential Parity:** Compile the migrated Zag module (`--emit-obj` with `@cabi_export` or standalone CLI driver) and run differential parity tests against the legacy Python/C/JS implementation on identical inputs (the exact methodology demonstrated in `tests/run_wave12_migration.sh`).
4. **Promote to L3 Idiomatic & L4 Adaptive:** Once L2 parity is 100% bit-exact and `unresolved == 0`, promote to `MIG_L3_IDIOMATIC` (enforcing `@pure @noalloc` effect contracts and idiomatic naming) and `MIG_L4_ADAPTIVE` (exposing `@spec` contracts and workload-specialization hooks to Zag's Freedom-Space optimizer).
5. **Retire Legacy Bridges Gradually:** Expand outward from leaf compute kernels to I/O services (`std/http1_service.zag`, `std/linux_fs.zag`, `std/database_kv.zag`) while maintaining green CI parity gates at every commit.

---

## 7. Authorized ELF64 / x86-64 Binary Recovery Architecture

The binary recovery prototype inside `selfhost/zag_migrate.zag` is strictly scoped to **authorized, first-party legacy binaries** where original source code is unavailable or being cross-checked.

### Pipeline Stages
1. **ELF64 Validation & Metadata Extraction (`bin_parse_elf64`, `bin_find_symbol`):**
   - Verifies `\x7fELF` magic, `EI_CLASS == 2` (64-bit), `EI_DATA == 1` (little-endian), `e_machine == 62` (`EM_X86_64`).
   - Parses Program Headers (counting executable `PT_LOAD` segments with `PF_X`) and Section Headers (resolving `.shstrtab` -> `.text` offset/size/vaddr, and `.symtab` + `.strtab` -> exact function symbol file offset and byte size).
2. **x86-64 Instruction Decoder (`bin_decode_x86_64`):**
   - Full REX (`0x40..0x4f`) + ModRM + SIB (scale 1/2/4/8) + `disp8`/`disp32` + `imm8`/`imm32`/`imm64` decoding.
   - Decodes `endbr64`, `nop` (1/2/multi-byte), `push`/`pop`, `leave`, `ret`, `syscall`, `call`, `mov` (reg-reg, reg-imm, `[rbp+disp]` loads/stores), `lea` (base + index*scale + disp), `add`/`sub`/`imul`/`xor`/`and`/`or`/`shl`/`shr`/`sar`/`neg`, `cmp`/`test`, `cmovcc`, `jmp` (rel8/rel32), and `jcc` (rel8/rel32).
   - Every unrecognized opcode byte emits `X86_UNKNOWN` with exact byte hex and code offset (never silently skipped).
3. **Control-Flow Basic Block Construction (`bin_build_blocks`):**
   - Computes leaders from entry, all branch targets, and post-terminator fallthrough instructions into flat `ArrayList[X86Block]`.
4. **Lifting to Level 1 Raw Zag & Level 2 Structured Zag:**
   - **Level 1 (`bin_emit_l1_raw`):** Emits an exact x86-64 register-file + 1 KiB stack + condition-flag (`zf`/`sf`/`of`/`cf`) state machine following SysV AMD64 ABI (`rdi=arg0`, `rsi=arg1`, return in `rax`), with register/flag liveness pruning so zero unused variables are emitted.
   - **Level 2 (`bin_emit_l2_structured`):** Strips frame prologue/epilogue (`push/pop rbp`, `mov rbp, rsp`, `sub rsp`), scans referenced registers and flags (`bin_scan_usage`), and emits a zero-allocation `@pure @noalloc` Zag function using clean named variables (`v_rax`, `v_rdx`, `v_rdi`, `v_rsi`, etc.) for register-allocated code (e.g., `g++ -O1`/`-O2`), falling back transparently to frame-slot preservation when `-O0` `[rbp - disp]` memory accesses are present.

### Current Prototype Boundaries (Explicitly Documented)
- Scoped to little-endian Linux ELF64 x86-64 integer/bitwise/control-flow kernels.
- Floating-point/SIMD (`SSE`/`AVX`), indirect jumps (`jmp *%rax` / jump tables), dynamic PLT calls, and stripped binaries without `.symtab` are not lifted silently; `call`, `syscall`, and unrecognized opcodes emit `// UNCERTAIN:` markers and lower `confidence_bps`.

---

## 8. Exact Verified End-to-End Parity Results

All results below were measured live on `Linux 4.19.0-gvisor x86_64` (`g++ 14.2.0`, `Python 3.12.16`, `node`, `bash 5.2.37`) by compiling `selfhost/zag_migrate.zag`, `tests/zag_migrate_test.zag`, and all 14 emitted `.zag` outputs with strict `-std=c++20 -O2 -Wall -Wextra -Werror` (zero warnings) and executing `tests/run_wave12_migration.sh`:

### Summary Gate (`tests/run_wave12_migration.sh`)
- **Pure-Zag Self-Test Suite (`tests/zag_migrate_test.zag`):** `pass=16 fail=0`
- **End-to-End Harness (`tests/run_wave12_migration.sh`):** `16 passed, 0 failed` (`bash -n` clean)

### Cross-Execution Source Migration Parity Table

| Source Language | Native Reference | Golden Output | Level | Funcs / Stmts | Unresolved | Uncertain | `@pure` / `@noalloc` | Adaptive Hooks | Confidence | Parity |
| :--- | :--- | :--- | :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **Python** | `python3` | `14850`, `44663` | `L1_RAW` | 3 / 19 | 0 | 6 | 0 / 0 | 0 | `8500` bps | **100% BIT-EXACT** |
| **Python** | `python3` | `14850`, `44663` | `L2_STRUCTURED` | 3 / 19 | 0 | 0 | 0 / 0 | 0 | `10000` bps | **100% BIT-EXACT** |
| **Python** | `python3` | `14850`, `44663` | `L3_IDIOMATIC` | 3 / 19 | 0 | 0 | 1 / 2 | 0 | `10000` bps | **100% BIT-EXACT** |
| **Python** | `python3` | `14850`, `44663` | `L4_ADAPTIVE` | 3 / 19 | 0 | 0 | 1 / 2 | 2 | `10000` bps | **100% BIT-EXACT** |
| **C** | `g++ -O2` | `out1=88429`, `out2=309427` | `L1_RAW` | 3 / 19 | 0 | 0 | 0 / 0 | 0 | `10000` bps | **100% BIT-EXACT** |
| **C** | `g++ -O2` | `out1=88429`, `out2=309427` | `L2_STRUCTURED` | 3 / 19 | 0 | 0 | 0 / 0 | 0 | `10000` bps | **100% BIT-EXACT** |
| **C** | `g++ -O2` | `out1=88429`, `out2=309427` | `L3_IDIOMATIC` | 3 / 19 | 0 | 0 | 1 / 2 | 0 | `10000` bps | **100% BIT-EXACT** |
| **C** | `g++ -O2` | `out1=88429`, `out2=309427` | `L4_ADAPTIVE` | 3 / 19 | 0 | 0 | 1 / 2 | 2 | `10000` bps | **100% BIT-EXACT** |
| **JS / TS** | `node` | `8440` | `L1_RAW` | 3 / 12 | 0 | 2 | 0 / 0 | 0 | `9500` bps | **100% BIT-EXACT** |
| **JS / TS** | `node` | `8440` | `L2_STRUCTURED` | 3 / 12 | 0 | 0 | 0 / 0 | 0 | `10000` bps | **100% BIT-EXACT** |
| **JS / TS** | `node` | `8440` | `L3_IDIOMATIC` | 3 / 12 | 0 | 0 | 1 / 2 | 0 | `10000` bps | **100% BIT-EXACT** |
| **JS / TS** | `node` | `8440` | `L4_ADAPTIVE` | 3 / 12 | 0 | 0 | 1 / 2 | 2 | `10000` bps | **100% BIT-EXACT** |

### Negative Unsupported-Construct Preservation & Dependency Discovery Results

- **Negative JS Fixture (`neg_deps.js` at `L3_IDIOMATIC`):** `funcs=2`, `stmts=13`, `unresolved=5`, `pure_fns=0`, `noalloc_fns=0`, `confidence_bps=500` — every unsupported construct (`import`, `document.querySelector`, `eval`, etc.) preserved with `// UNRESOLVED_MIGRATION:` + exact line number; zero silent drops.
- **Self-Test Negative Fixtures:** Python (`import numpy`, `async def`, `eval`, `__import__` -> `unresolved >= 4`, `confidence_bps < 7800`, `pure_fns == 0`); C (`#include <dlfcn.h>`, `malloc`, `dlopen` -> `unresolved >= 3`, `confidence_bps < 7800`); JS L4 (`document.querySelector`, `eval` -> `unresolved >= 2`, `adaptive_hooks == 0`, `PARTIAL_UNRESOLVED`).
- **Dependency Manifest (`neg_deps.js`):** `total=7` (`app_logic=1`, `external_lib=1`, `os_driver=1`, `browser_runtime=1`, `asset_config=3`) and **`skipped_private_refs=3`** (refusing `/home/dev/.ssh/id_rsa`, `.env`, and `process.env.API_KEY_SECRET` with zero leaks into the manifest).

### Authorized Real ELF64 / x86-64 Binary Recovery Parity Table

Tested on real GCC-14 compiled ELF64 binaries (`recovered_kernel(a, b)` evaluated across 5 test vectors `(3,4)`, `(10,5)`, `(25,11)`, `(-7,19)`, `(100,42)` -> golden output `35 52 109 18 427`):

| Binary Build | ELF Valid / Machine | `.text` Offset / Size | Symbol Size | Decoded Insns / Blocks | Unknown Opcodes | Recovery Level | Confidence | Output Parity |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **`g++ -O1` ELF64** | `1` / `62` (`EM_X86_64`) | `4176` / `461` B | `56` B | `17` insns / `6` blocks | `0` | `L1_RAW` | `10000` bps | **100% BIT-EXACT** (`35 52 109 18 427`) |
| **`g++ -O1` ELF64** | `1` / `62` (`EM_X86_64`) | `4176` / `461` B | `56` B | `17` insns / `6` blocks | `0` | `L2_STRUCTURED` (`@pure @noalloc`) | `10000` bps | **100% BIT-EXACT** (`35 52 109 18 427`) |
| **`g++ -O0` ELF64** | `1` / `62` (`EM_X86_64`) | `4176` / `575` B | `139` B | `40` insns / `7` blocks | `0` | `L1_RAW` | `10000` bps | **100% BIT-EXACT** (`35 52 109 18 427`) |
| **`g++ -O0` ELF64** | `1` / `62` (`EM_X86_64`) | `4176` / `575` B | `139` B | `40` insns / `7` blocks | `0` | `L2_STRUCTURED` (frame-slot) | `10000` bps | **100% BIT-EXACT** (`35 52 109 18 427`) |
| **Synthetic Negative ELF64** (`0x0f 0x0b` + `0xf1`) | `1` / `62` (`EM_X86_64`) | `128` / `23` B | `.text` | `10` insns / `1` block | `2` | `L2_STRUCTURED` | `< 7500` bps (`6000`) | **PRESERVED `// UNCERTAIN:`** (zero silent drops) |
