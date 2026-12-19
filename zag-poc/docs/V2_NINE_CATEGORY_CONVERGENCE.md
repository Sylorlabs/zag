# Zag v2 Nine-Category Convergence Matrix (Wave 9D)

> **Founder Rule #5 (Non-Negotiable):** Resolve the nine remaining unsupported v2
> release categories through genuine implementation and executable verification.
> Never weaken, comment out, or delete an unfulfilled requirement to manufacture
> a premature `fail=0` release verdict.

Status: **Fail-closed convergence audit (not a v2 release approval).**

Wave 9D wires **14 genuine, fail-closed executable verification gates** from
Waves 1–4 (plus Category 9 verification-map integrity) directly into
`tests/run_v2_release_gate.sh`, raising executable `run_gate` coverage on Linux
x86-64 CI (`v2-release-audit.yml`) from **51** to **65** required gates. All
**9** `unsupported` gates remain explicitly fail-closed for the exact compiler,
runtime, or physical-hardware sub-requirements that are still unimplemented or
cannot be certified on headless virtual CI runners.

---

## Executive Convergence Table

| # | Release-Gate Category | Wave(s) | Executable `run_gate` Script(s) Wired in `run_v2_release_gate.sh` | Positive & Adversarial Coverage on Linux x86-64 CI | Remaining Genuine Unimplemented / Hardware-Only Sub-Requirements (Fail-Closed) |
|---|---|---|---|---|---|
| 1 | `pointer and memory model` | Wave 1B | `tests/run_v2_provenance_foundation.sh` | 10 E0204 negative compile+check cases (shadowed/struct/fn-ptr indirect callback escapes, `if`-condition borrow escape, branch/loop stack-address returns, branch-join owner-alias escape & UAF) + 4 positive execution cases | Runtime identity-carrying pointer provenance, untracked allocator coverage, arbitrary heap graphs, and general non-lexical reference lifetimes |
| 2 | `allocator and reclamation` | Wave 2C | `tests/run_v2_debug_allocator.sh` | 4 negative compile cases (`@noalloc`/`@realtime` E0002, edition-2026 E0200) + 4 `--safety=checked` runtime suites over `selfhost/std/debug_allocator.zag` (lifecycle/resize/OOB, peak live bytes, exact leak detection & fail-closed `deinit`, direct+ABA double-free/UAF/foreign-handle rejection) | Polymorphic custom-allocator interface, over-aligned (`>8`-byte) handles, compiler-enforced affine `DebugAllocation` moves, and a general dynamic lifetime model |
| 3 | `volatile/MMIO` | Wave 2D | `tests/run_v2_mmio_contract.sh` | 4 `--safety=checked` software-backed runtime suites over `selfhost/std/mmio.zag` (8/16/32/64-bit LE transactions, 32-bit bit-set/clear, bounds rejection, misaligned offset & base pointer rejection) + 6 negative compile cases (`@borrows MmioRegion` call/return escape, outside `unsafe`, wrong width, `*const` store, `@pure` effect) | Physical bare-metal/PCIe hardware device validation (uncertifiable on virtual CI), opaque hardware-bus authority, and explicit MMIO barrier/ordering contracts |
| 4 | `atomics and concurrency` | Wave 1C, Wave 3C | `tests/run_v2_concurrency_litmus.sh`, `tests/run_v2_arm64_parity.sh` | 16 negative compile cases (edition-2026 gating, `@atomicFence` safety/arity/order, `AtomicI64` order validation, `@realtime` effect rejection) + native x86-64 `MFENCE` (`0f ae f0`), Store-Buffering/Dekker 20k-round litmus, Message-Passing 20k-round litmus, 4-thread RMW/CAS locked-opcode stress, 200-cycle 2-consumer futex wake stress + ARM64 `DMB ISHLD`/`DMB ISH` (`qemu-aarch64-static`) | General thread arguments/returns/detach, TLS, safe high-level concurrency primitives, physical weak-memory ARM64 litmus evidence, and a formal language-wide concurrency memory model |
| 5 | `C ABI and dynamic linking` | Wave 2A | `tests/run_v2_cabi_bidirectional.sh` | Multi-symbol `@repr(C)` `ET_REL` objects (`GLOBAL FUNC`, private non-export, multi-import `R_X86_64_PLT32`), `ar rcs` static archive `libzag_cabi.a` linked with native C for C↔Zag↔C roundtrip + duplicate-extern alignment regression + 6 zero-artifact negative compile tests (non-`@repr(C)` ptr, bare extern, `*[]u8`, edition-2026) | By-value aggregate C ABI, variadics, Linux ELF shared-object (`--emit-shared`) output, data/GOT/TLS relocations, and dynamic-library unload/unwind/lifetime contracts |
| 6 | `CPU intrinsics/SIMD/inline assembly` | Wave 1D, Wave 3A | `tests/run_simd_cmp_minmax.sh` (x86-64 SSE2 & `ZAG_SIMD_TARGET=arm64` NEON), `tests/run_v2_vector_widening.sh` | `@simdCmpGtI32x4`/`@simdMinI32x4`/`@simdMaxI32x4` execution + exact SSE2 (`pcmpgtd`/`pandn`/`movdqa`) & NEON (`cmgt`/`smin`/`smax`) opcodes + 12 negative compile checks + 9 `--sanitize=memory` 15-byte OOB traps; ZIR-direct `vector.sub` (`vpsubq`) equivalence across `x86-64-v1..v4`, zero `refusal=`, zero hot-loop spills, 11 fail-closed refusals (`a[i]-s`, `f32`/`f64`/`u8`/`i16`, call, store, stride, short trip) | First-class vector types/ABI, broader portable/FP SIMD intrinsics, inline-assembly operand constraints/clobbers, and full target-feature/effect checking |
| 7 | `physical GPU execution` | Wave 3B | `tests/run_v2_gpu_launch_contract.sh` | 10 E0002 negative `@kernel`/`@device` direct & transitive host-effect isolation tests (`Alloc`, `Lock`, `IO`, `GPUHost`) + 1 positive `@device`→`@kernel` test + native CPU contract execution over `selfhost/std/gpu_launch_contract.zag` (3D launch geometry overflow/limit rejection, buffer alignment/range rejection, guard-canary `DeviceVerified`/`CpuFallbackRecovered`/fail-closed `GuardCanaryCorrupted`) | Physical Linux native-DRM command submission (`E_AMDGPU_SUBMIT_UNIMPLEMENTED`), headless CI physical GPU certification, and compiler-typed GPU runtime/device-memory authority |
| 8 | `sanitizers` | Wave 2B, Wave 3C | `tests/run_v2_sanitizer_hardening.sh`, `tests/run_v2_arm64_parity.sh` | 19 x86-64 `--sanitize=memory` traps/signals (null, misaligned, OOB overflow/underflow/0-byte, helper fault-site `[fn=..., line=...]`, UAF, quarantine ABA/`0xA5` poison, double/interior free, realloc-after-free, 16-byte red-zone canary, large `PROT_NONE` guard-page `SIGSEGV`/`SIGBUS`, exit leak) + 5 clean workloads + 12 ARM64 `qemu-aarch64-static` parity cases | Allocation/free origin stack reports, leading red zones, stack/global instrumentation, custom allocator tracking, and `--sanitize=undefined`/`--sanitize=thread` modes |
| 9 | `documentation verification map` | Wave 9D | `tests/run_v2_docs_map_gate.sh` (alongside `tests/run_docs_consistency.sh` & `tests/run_v2_support_matrix.sh`) | Positive full-tree audit (syntax, fail-closed `unsupported()` wiring, 65 `run_gate` script existence/`bash -n`, byte-exact matrix parity & row-count parity, 9-category convergence completeness) + 6 adversarial negative self-tests in isolated temp roots | Verification matrix itself intentionally stays fail-closed until all incomplete required capabilities across categories 1–8 are closed |
| — | *Compiler perf & fuzz hardening* | Wave 4A, Wave 4B | `tests/run_v2_peephole_regalloc_perf.sh`, `tests/run_v2_fuzz_differential.sh` | 6 hot-loop regalloc/peephole equivalence workloads (incl. live CPU flags & pointer-aliasing safety) + pure-Zag deterministic grammar/mutation fuzzer (256 cases × editions 2026/2027 + sentinel preservation) + 36-program differential oracle (default vs `--safety=checked` vs `--sanitize=memory` vs cold/warm foreground cache) | Supplements all nine categories; does not waive any open `unsupported` gate |

---

## Line-by-Line Requirement Matrix (Categories 1–9)

### Category 1: `pointer and memory model`

**Original `unsupported` requirement clause:**
> checked ordinary allocations quarantine address reuse and raw pointer categories plus lexical checks exist, but identity-carrying provenance, untracked allocator coverage, and general reference lifetimes remain incomplete

| Sub-Requirement | Status | Evidence / Remaining Gap |
|---|---|---|
| Indirect-call & callback escape analysis (shadowed fn params, struct-field callbacks, fn-ptr `@resource` escape) | **CLOSED & EXECUTABLE ON CI** | `tests/run_v2_provenance_foundation.sh` (cases 1–5, 11; E0204 compile+check rejection + positive scalar execution) |
| Flow-sensitive branch/loop may-alias & stack-address escape tracking (`if`-condition borrow escape, conditional/loop stack-addr return, branch-join owner-alias escape & UAF) | **CLOSED & EXECUTABLE ON CI** | `tests/run_v2_provenance_foundation.sh` (cases 6–10, 12–14; E0204 rejection + cleared/early-return & edition-2026 positives) |
| Runtime identity-carrying pointer provenance (fat provenance across integer roundtrips / casts) | **STILL OPEN — FAIL-CLOSED** | Raw pointers remain machine-word addresses at runtime; compiler provenance table does not carry per-pointer allocation identity across arbitrary casts. |
| Untracked / third-party allocator coverage | **STILL OPEN — FAIL-CLOSED** | Runtime quarantine/bounds metadata covers compiler-known `_zag_malloc` / `SystemAllocator` families only. |
| General non-lexical reference lifetimes across arbitrary user structs & heap graphs | **STILL OPEN — FAIL-CLOSED** | Named-origin borrow tracking covers bounded field-path depth and scalar auxiliary parameters; arbitrary graph lifetimes and pointer/aggregate callback capture remain unimplemented. |

---

### Category 2: `allocator and reclamation`

**Original `unsupported` requirement clause:**
> opaque checked SystemAllocator capabilities and bounded retained fixed-buffer/arena regions exist, but custom/debug allocators and a general lifetime model are incomplete

| Sub-Requirement | Status | Evidence / Remaining Gap |
|---|---|---|
| Checked `DebugAllocator` lifecycle (`allocate`, `allocate_zeroed`, `resize`, `deallocate`, `deinit`) with `@alloc` effect enforcement (`@noalloc`/`@realtime` E0002, edition-2026 E0200) | **CLOSED & EXECUTABLE ON CI** | `selfhost/std/debug_allocator.zag` + `tests/run_v2_debug_allocator.sh` (4 negative compile cases + `pos_lifecycle`) |
| Byte telemetry, peak live bytes high-water mark, explicit leak detection (`check_leaks()` & fail-closed `deinit()`), direct + ABA double-free, UAF, OOB, and foreign-handle rejection | **CLOSED & EXECUTABLE ON CI** | `tests/run_v2_debug_allocator.sh` (`pos_peak_accounting`, `pos_leak_detection`, `pos_double_free_and_foreign`) |
| Polymorphic custom-allocator interface & over-aligned (`>8`-byte) handles | **STILL OPEN — FAIL-CLOSED** | `DebugAllocator` is a concrete bounded struct (`max_slots <= 65536`, alignment `{1, 2, 4, 8}`); no general custom-allocator trait/vtable or arbitrary power-of-two alignment ABI exists yet. |
| Compiler-enforced affine `DebugAllocation` move semantics & general dynamic lifetime model | **STILL OPEN — FAIL-CLOSED** | `DebugAllocation` is opaque-by-convention with runtime slot/generation validation rather than compiler-enforced affine linearity; general dynamic reclamation lifetimes remain incomplete. |

---

### Category 3: `volatile/MMIO`

**Original `unsupported` requirement clause:**
> checked native 8/16/32-bit and word transactions plus bounded byte MmioRegion access exist, but physical device validation, opaque hardware authority, and the complete MMIO contract are incomplete

| Sub-Requirement | Status | Evidence / Remaining Gap |
|---|---|---|
| Bounded `MmioRegion` 8/16/32/64-bit little-endian transactions & 32-bit bit-set/bit-clear register helpers (`mmio_read*`, `mmio_write*`, `mmio_set_bits32`, `mmio_clear_bits32`) | **CLOSED & EXECUTABLE ON CI** | `selfhost/std/mmio.zag` + `tests/run_v2_mmio_contract.sh` (`exact_widths_le`, `bitfield_ops`) |
| Fail-closed bounds (`OutOfRange`) and natural alignment (`Misaligned` for both offset and base pointer) + `@borrows MmioRegion` escape, `unsafe`, width, `*const`, and `@pure` compile checks | **CLOSED & EXECUTABLE ON CI** | `tests/run_v2_mmio_contract.sh` (`bounds_reject`, `align_reject`, and 6 negative compile suites) |
| Physical bare-metal / PCIe MMIO hardware device validation | **STILL OPEN — FAIL-CLOSED (HARDWARE-GATED)** | Headless Ubuntu virtual CI runners have no physical PCIe/MMIO device hardware; software-backed memory tests do not certify real hardware bus behavior. |
| Kernel-enforced opaque hardware-bus authority & explicit MMIO memory-ordering / posted-write barrier contract | **STILL OPEN — FAIL-CLOSED** | `mmio_region(base, len)` still accepts an unsafe raw pointer that cannot prove bus ownership or device identity, and MMIO ordering/write-combining barriers are not yet part of the type/effect contract. |

---

### Category 4: `atomics and concurrency`

**Original `unsupported` requirement clause:**
> compiler-reserved unsafe AtomicI64 receiver operations, cross-target raw i32 wait/wake and direct captureless join-only thread slices on Linux x86-64 and Apple Silicon macOS, plus literal-validated load/store/RMW/CAS/fence orders exist, but language-wide fence semantics, general thread arguments/detach, litmus evidence, and a v2 concurrency model remain incomplete

| Sub-Requirement | Status | Evidence / Remaining Gap |
|---|---|---|
| `@atomicFence` & `AtomicI64` negative compile boundaries (edition-2026 gating, safe-context/arity/dynamic/range order rejection, `AtomicI64` order validation, `@realtime` effect rejection) | **CLOSED & EXECUTABLE ON CI** | `tests/run_v2_concurrency_litmus.sh` (16 negative compile cases) |
| Native fence opcode lowering (`MFENCE` `0f ae f0` on x86-64; `DMB ISHLD` `0xD50339BF` / `DMB ISH` `0xD5033BBF` on ARM64) | **CLOSED & EXECUTABLE ON CI** | `tests/run_v2_concurrency_litmus.sh` (orders 1–4) + `tests/run_v2_arm64_parity.sh` (orders 0–4 under `qemu-aarch64-static`) |
| Multi-threaded Linux x86-64 litmus & contention stress (Store-Buffering/Dekker 20k rounds, Message-Passing 20k rounds, 4-thread RMW+CAS locked-opcode contention, 2-consumer 200-cycle futex wake stress) | **CLOSED & EXECUTABLE ON CI** | `tests/run_v2_concurrency_litmus.sh` (positive suites 6–9, bounded under `timeout 15`) |
| General thread arguments/returns/detach, thread-local storage (TLS), and safe high-level concurrency primitives | **STILL OPEN — FAIL-CLOSED** | Threads remain unsafe join-only with at most one copied `i64` scalar argument; pointer/aggregate args, returns, detach, TLS, and safe mutex/channel concurrency primitives remain uncertified for v2. |
| Physical weak-memory ARM64 litmus evidence & formal language-wide concurrency memory model | **STILL OPEN — FAIL-CLOSED** | `qemu-aarch64-static` verifies functional AArch64 execution and instruction encoding, not physical weak-memory reordering; a formal language-wide happens-before/race-freedom proof remains open. |

---

### Category 5: `C ABI and dynamic linking`

**Original `unsupported` requirement clause:**
> checked v2 @cabi scalar plus bounded f64 dynamic imports, a direct captureless scalar/pointer callback, and scalar @cabi_export ET_REL objects with self-contained output or direct PLT32 import relocations exist, but general bidirectional ABI, relocation/static archive/shared-object conformance, and unload/lifetime contracts are incomplete

| Sub-Requirement | Status | Evidence / Remaining Gap |
|---|---|---|
| Multi-symbol `@repr(C)` pointer bidirectional `ET_REL` objects (`GLOBAL FUNC`, private non-export, multi-import `R_X86_64_PLT32`, duplicate-extern label stability) | **CLOSED & EXECUTABLE ON CI** | `tests/run_v2_cabi_bidirectional.sh` (sections 1 & 3) |
| Static archive (`ar rcs`, `nm -s`) bundling and native C↔Zag↔C `@repr(C)` execution + fail-closed rejection of non-`@repr(C)` pointers, bare externs, `*[]u8`, and edition-2026 `--emit-obj` | **CLOSED & EXECUTABLE ON CI** | `tests/run_v2_cabi_bidirectional.sh` (sections 2 & 4; 6 zero-artifact negative compile cases) |
| By-value aggregate C ABI, variadic C ABI, and nested/union/packed/float `@repr(C)` layouts | **STILL OPEN — FAIL-CLOSED** | Linux x86-64 `@repr(C)` bidirectional C ABI currently covers pointers to flat integer/bool/pointer structs; by-value SysV struct classification and variadics remain incomplete. |
| Linux ELF shared-object (`--emit-shared` / `ET_DYN`), data/GOT/TLS relocations, and `dlclose` unload/unwind/lifetime contracts | **STILL OPEN — FAIL-CLOSED** | Shared-object emission on Linux ELF, non-PLT32 relocation classes, and foreign unload/unwind safety remain unimplemented. |

---

### Category 6: `CPU intrinsics/SIMD/inline assembly`

**Original `unsupported` requirement clause:**
> five compiler-owned scalar intrinsics execute on native x86-64 and Apple Silicon, alongside cross-target baseline prefetch and bounded unsafe i32x4 arithmetic/bitwise operations on x86-64 SSE2 and Apple-Silicon AArch64 Advanced SIMD, but vector types/ABI, broader SIMD, inline-assembly constraints/clobbers, and full target-feature/effect checking are incomplete

| Sub-Requirement | Status | Evidence / Remaining Gap |
|---|---|---|
| Packed `i32x4` signed compare/min/max (`@simdCmpGtI32x4`, `@simdMinI32x4`, `@simdMaxI32x4`) on x86-64 SSE2 & ARM64 NEON with exact opcodes, aliasing, negative compile checks, and `--sanitize=memory` 15-byte OOB traps | **CLOSED & EXECUTABLE ON CI** | `tests/run_simd_cmp_minmax.sh` (both default `x86_64` and `env ZAG_SIMD_TARGET=arm64`) |
| ZIR-direct auto-vectorized wrapping subtraction reductions (`vector.sub` / `vpsubq`) across `x86-64-v1..v4` with zero `refusal=`, zero hot-loop spills, bit-for-bit scalar equivalence, and 11 fail-closed refusals | **CLOSED & EXECUTABLE ON CI** | `tests/run_v2_vector_widening.sh` |
| First-class portable vector value types & vector ABI (`vecN[T]`) and broader portable/FP SIMD intrinsics | **STILL OPEN — FAIL-CLOSED** | Explicit SIMD intrinsics remain pointer-based unsafe `i32x4` operations; first-class vector types/ABI and floating-point/shuffle/FMA intrinsics remain incomplete. |
| Checked inline assembly (operand constraints/clobbers) & full target-feature/effect checking | **STILL OPEN — FAIL-CLOSED** | No compiler-checked inline-assembly constraint/clobber verifier or full runtime-dispatch target-feature effect contract exists yet. |

---

### Category 7: `physical GPU execution`

**Original `unsupported` requirement clause:**
> bounded loader-backed Vulkan/OpenGL/OpenCL execution and first-class Apple gpu-metal fill/depth/blend dispatch/readback exist, but the complete typed v2 GPU capability/runtime model and Linux native-DRM submission certification remain incomplete

| Sub-Requirement | Status | Evidence / Remaining Gap |
|---|---|---|
| `@kernel` / `@device` host-effect isolation (`Alloc`, `Lock`, `IO`, `GPUHost`, direct and transitive through unannotated helpers, E0002) | **CLOSED & EXECUTABLE ON CI** | `tests/run_v2_gpu_launch_contract.sh` (10 negative E0002 compile checks + 1 positive `@device`→`@kernel` check) |
| Typed CPU-side GPU launch geometry, device-limit cap, buffer descriptor alignment/range, guard-canary integrity (`DeviceVerified`, `CpuFallbackRecovered`, fail-closed `GuardCanaryCorrupted`) | **CLOSED & EXECUTABLE ON CI** | `selfhost/std/gpu_launch_contract.zag` + `tests/run_v2_gpu_launch_contract.sh` (CPU contract witness; explicitly disclaims physical GPU execution) |
| Physical Linux native AMDGPU DRM command submission (`E_AMDGPU_SUBMIT_UNIMPLEMENTED`) & physical GPU CI certification | **STILL OPEN — FAIL-CLOSED (HARDWARE-GATED)** | Direct AMDGPU DRM submission remains unimplemented, and headless Ubuntu CI runners have no physical GPU; CPU contract witnesses never substitute for physical GPU execution. |
| Complete compiler-typed GPU runtime / device-memory address-space authority | **STILL OPEN — FAIL-CLOSED** | Device memory lifecycle, queue synchronization, and kernel binary/ISA authority remain incomplete. |

---

### Category 8: `sanitizers`

**Original `unsupported` requirement clause:**
> bounded native --sanitize=memory has exact requested-length bounds plus 16-byte checked trailing red zones and deterministic quarantine poisoning for small allocations on x86-64/ARM64; dedicated large sanitizer allocations also use coarse trailing guard pages and pre-unmap payload poisoning, with a physically verified 16 KiB guard on Apple Silicon macOS, but allocation-site reports, stack/global instrumentation, and custom allocator coverage are incomplete

| Sub-Requirement | Status | Evidence / Remaining Gap |
|---|---|---|
| Structured x86-64 `--sanitize=memory` trap diagnostics with fault-site `[kind=..., align=..., width=..., fn=..., line=...]` across null, misaligned, OOB overflow/underflow/0-byte, UAF, quarantine ABA/`0xA5`, double/interior free, realloc-after-free, 16-byte red-zone canary, large `PROT_NONE` guard-page `SIGSEGV`/`SIGBUS`, and exit-time leaks | **CLOSED & EXECUTABLE ON CI** | `tests/run_v2_sanitizer_hardening.sh` (19 adversarial trap/signal cases + 5 clean positive workloads) |
| ARM64 Linux ELF `--sanitize=memory` structured diagnostic parity (`[kind=..., align=..., width=...]`) across clean workloads and 8 negative trap categories under `qemu-aarch64-static` | **CLOSED & EXECUTABLE ON CI** | `tests/run_v2_arm64_parity.sh` (4 positive + 8 negative sanitizer parity cases) |
| Allocation-site & free-site origin stack reports | **STILL OPEN — FAIL-CLOSED** | Current diagnostics report the *faulting* access site (`fn`, `line`), not the original allocation or deallocation call stack. |
| Leading red zones, stack/global buffer instrumentation, custom-allocator tracking, and `--sanitize=undefined` / `--sanitize=thread` | **STILL OPEN — FAIL-CLOSED** | Stack frames, globals, leading red zones, arbitrary user allocators, UBSan, and TSan remain unimplemented (and rejected fail-closed). |

---

### Category 9: `documentation verification map`

**Original `unsupported` requirement clause:**
> verification matrix exists but records incomplete required capabilities

| Sub-Requirement | Status | Evidence / Remaining Gap |
|---|---|---|
| Machine-checked verification map integrity (every `run_gate` script exists and passes `bash -n`, `unsupported()` wired strictly to `fail_case`, all 14 Wave 1–4/9D gates present, byte-exact & row-count parity with `docs/V2_SUPPORT_MATRIX.generated.md`, 9-category convergence completeness, plus 6 adversarial negative self-tests) | **CLOSED & EXECUTABLE ON CI** | `tests/run_v2_docs_map_gate.sh` + `tests/run_v2_support_matrix.sh` + `tests/run_docs_consistency.sh` |
| Zero remaining `UNSUPPORTED` capabilities in the verification matrix | **STILL OPEN — FAIL-CLOSED** | By definition under Founder Rule #5, this category stays fail-closed until every open compiler/runtime/hardware requirement in Categories 1–8 is genuinely implemented and verified. |

---

## Verification & Reproduction

From `zag-poc/`:

```bash
# Regenerate and verify exact parity of the generated support matrix
bash tests/generate_v2_support_matrix.sh > docs/V2_SUPPORT_MATRIX.generated.md
bash tests/run_v2_support_matrix.sh

# Run Category 9 verification map integrity (positive + 6 adversarial negative self-tests)
bash tests/run_v2_docs_map_gate.sh

# Run documentation consistency guardrails
bash tests/run_docs_consistency.sh

# Run the authoritative fail-closed v2 release gate (65 executable run_gate checks + 9 fail-closed unsupported checks)
bash tests/run_v2_release_gate.sh
```
