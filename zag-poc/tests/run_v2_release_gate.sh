#!/usr/bin/env bash
# Authoritative v2 release gate.
#
# This gate is deliberately fail-closed: every required category is printed as
# PASS, FAIL, or UNSUPPORTED with a reason.  An unsupported required category is
# a failure, never a silent omission or a release pass.
set -u
cd "$(dirname "$0")/.."

pass=0
fail=0

pass_case() { echo "  ok  $1"; pass=$((pass + 1)); }
fail_case() { echo "  XX  $1"; fail=$((fail + 1)); }
run_gate() {
  local name=$1; shift
  if "$@" >/tmp/zag-v2-gate.log 2>&1; then
    pass_case "$name"
  else
    fail_case "$name"
    cat /tmp/zag-v2-gate.log
  fi
}
unsupported() {
  fail_case "$1 — UNSUPPORTED: $2"
}

echo "── Zag v2 release gate ──"
# The authoritative gate uses the same bounded no-swap bootstrap profile that
# proves the compiler on this shared workstation.  Without an explicit cap,
# bootstrap's protective workstation reserve can reject a healthy build merely
# because unrelated desktop processes consume available RAM.
run_gate "bootstrap/rebuild" env ZAG_BOOTSTRAP_MEMORY_MAX_BYTES=1073741824 ./bootstrap.sh
run_gate "foreground session policy" bash tests/run_foreground_session.sh
run_gate "v1 semantic compatibility" bash tests/run_semantics.sh
run_gate "v1 native execution" bash tests/run_native.sh
run_gate "shared declared-type authority" bash tests/run_typed_authority.sh
run_gate "v2 edition boundary" bash tests/run_v2_edition.sh
run_gate "defer and errdefer activation" bash tests/run_defer_activation.sh
run_gate "ARM64 defer and errdefer activation" env ZAG_DEFER_TARGET=arm64 bash tests/run_defer_activation.sh
run_gate "SysV indirect alignment" bash tests/run_indirect_alignment.sh
run_gate "native unsigned arithmetic" bash tests/run_unsigned_native_edges.sh
run_gate "checked narrowing" bash tests/run_v2_checked_narrowing.sh
run_gate "shift counts" bash tests/run_v2_shift_counts.sh
run_gate "division by zero" bash tests/run_v2_division_zero.sh
run_gate "signed division overflow" bash tests/run_v2_signed_division_overflow.sh
run_gate "unsafe lexical and raw-pointer boundary" bash tests/run_v2_edition.sh
run_gate "try-wrapped borrow identity" bash tests/run_v2_try_borrow.sh
run_gate "mutation-aware aggregate provenance" bash tests/run_v2_aggregate_provenance.sh
run_gate "resource contract syntax and identity" bash tests/run_resource_contract_syntax.sh
run_gate "affine resources and retained views" bash tests/run_resource_affine.sh
run_gate "fixed-buffer checked runtime authority" bash tests/run_fixed_buffer_runtime.sh
run_gate "retained arena allocator authority" bash tests/run_arena_allocator.sh
run_gate "v2 atomic i64 operations" bash tests/run_v2_atomic_exchange.sh
run_gate "v2 atomic load/store memory-order validation" bash tests/run_v2_atomic_orders.sh
run_gate "compiler-reserved AtomicI64 storage" bash tests/run_v2_atomic_storage.sh
run_gate "validated Linux futex wait/wake boundary" bash tests/run_x86_atomic_futex.sh
run_gate "validated Linux thread spawn/join boundary" bash tests/run_x86_thread_spawn.sh
run_gate "fail-closed indirect effect boundary" bash tests/run_v2_effect_adversarial.sh
run_gate "fail-closed kernel host-effect boundary" bash tests/run_v2_kernel_effects.sh
run_gate "v2 option rejection" bash tests/run_v2_option_rejection.sh
run_gate "malformed-input crash corpus" bash tests/run_crash_corpus.sh
run_gate "deterministic fuzz smoke" bash tests/run_fuzz_smoke.sh
run_gate "hard errors leave no artifact" bash tests/run_no_artifact_errors.sh
run_gate "documentation consistency" bash tests/run_docs_consistency.sh
run_gate "generated support matrix" bash tests/run_v2_support_matrix.sh
run_gate "WASM emission regression (no runtime)" bash tests/run_native_wasm.sh
run_gate "GPU frontend validation (not execution)" bash tests/run_native_gpu.sh
run_gate "dynamic ELF ABI boundary" bash tests/run_dynamic_abi.sh
run_gate "x86-64 C ABI object export boundary" bash tests/run_x86_64_cabi_object.sh
run_gate "ARM64 C ABI object export boundary" bash tests/run_arm64_cabi_object.sh
run_gate "x86-64 explicit C struct representation" bash tests/run_repr_c_layout.sh
run_gate "validated x86 POPCNT intrinsic" bash tests/run_x86_popcount.sh
run_gate "validated x86 BMI1 ANDN intrinsic" bash tests/run_x86_andn.sh
run_gate "validated x86 trailing-zeros intrinsic" bash tests/run_x86_trailing_zeros.sh
run_gate "validated x86 byte-swap intrinsic" bash tests/run_x86_byte_swap.sh
run_gate "validated x86 leading-zeros intrinsic" bash tests/run_x86_leading_zeros.sh
run_gate "validated x86 prefetch intrinsic" bash tests/run_x86_prefetch.sh
run_gate "validated x86 volatile MMIO widths" bash tests/run_x86_volatile_widths.sh
run_gate "bounded MMIO-region authority" bash tests/run_mmio_region.sh
run_gate "validated x86 SSE2 SIMD add" bash tests/run_x86_simd_add_i32x4.sh
run_gate "validated x86 SSE2 SIMD subtract" bash tests/run_x86_simd_sub_i32x4.sh
run_gate "validated x86 SSE2 SIMD bitwise" bash tests/run_x86_simd_bitwise_i32x4.sh

# Waves 1–4 executable verification gates across all nine v2 release categories
# plus compiler performance and Milestone 9 fuzz/differential hardening.
run_gate "v2 provenance and indirect-call escape foundation" bash tests/run_v2_provenance_foundation.sh
run_gate "v2 checked DebugAllocator lifecycle and leak detection" bash tests/run_v2_debug_allocator.sh
run_gate "v2 MMIO register width, alignment, and borrow contract" bash tests/run_v2_mmio_contract.sh
run_gate "v2 concurrency litmus, contention stress, and fence boundaries" bash tests/run_v2_concurrency_litmus.sh
run_gate "v2 bidirectional C ABI @repr(C) objects and static archives" bash tests/run_v2_cabi_bidirectional.sh
run_gate "validated x86 SSE2 SIMD cmp/min/max" bash tests/run_simd_cmp_minmax.sh
run_gate "validated ARM64 NEON SIMD cmp/min/max" env ZAG_SIMD_TARGET=arm64 bash tests/run_simd_cmp_minmax.sh
run_gate "v2 ZIR-direct vector widening (vector.sub) equivalence and refusals" bash tests/run_v2_vector_widening.sh
run_gate "v2 typed GPU launch contract and @kernel/@device isolation (CPU contract witness)" bash tests/run_v2_gpu_launch_contract.sh
run_gate "v2 native --sanitize=memory diagnostic and trap hardening" bash tests/run_v2_sanitizer_hardening.sh
run_gate "v2 ARM64 atomic fence and sanitizer parity" bash tests/run_v2_arm64_parity.sh
run_gate "v2 peephole and regalloc hot-loop equivalence" bash tests/run_v2_peephole_regalloc_perf.sh
run_gate "v2 grammar fuzzing and differential execution oracle" bash tests/run_v2_fuzz_differential.sh
run_gate "v2 nine-category verification map integrity" bash tests/run_v2_docs_map_gate.sh

unsupported "pointer and memory model" "checked ordinary allocations quarantine address reuse, raw pointer categories/lexical checks exist, and flow-sensitive branch/loop may-alias plus indirect-call/callback escape checks pass, but identity-carrying runtime pointer provenance, untracked allocator coverage, arbitrary heap graphs, and general non-lexical reference lifetimes remain incomplete"
unsupported "allocator and reclamation" "opaque checked SystemAllocator capabilities, bounded retained fixed-buffer/arena regions, and checked DebugAllocator (slot/generation tracking, leak detection, ABA double-free and foreign-handle rejection) exist, but a polymorphic custom-allocator interface, over-aligned (>8-byte) handles, compiler-enforced affine DebugAllocation moves, and a general dynamic lifetime model remain incomplete"
unsupported "volatile/MMIO" "checked native 8/16/32/64-bit volatile transactions and bounded alignment/width/bitfield MmioRegion software contracts with @borrows enforcement pass, but physical hardware device validation (not certifiable on virtual CI), opaque hardware-bus authority, and explicit MMIO barrier/ordering contracts remain incomplete"
unsupported "atomics and concurrency" "compiler-reserved AtomicI64 receiver operations, validated memory orders, x86-64 MFENCE and ARM64 DMB ISHLD/ISH fence lowering, x86-64 Store-Buffering/Message-Passing litmus tests, 4-thread RMW/CAS contention, and futex wake stress pass, but general thread arguments/returns/detach, TLS, safe high-level concurrency primitives, physical weak-memory ARM64 litmus evidence, and a formal language-wide concurrency memory model remain incomplete"
unsupported "C ABI and dynamic linking" "checked v2 @cabi scalar/f64 dynamic imports, captureless callbacks, scalar and @repr(C)-pointer bidirectional ET_REL objects with PLT32 relocations, and ar static-archive C<->Zag<->C roundtrips pass, but by-value aggregate C ABI, variadics, Linux ELF shared-object (--emit-shared) output, data/GOT/TLS relocations, and dynamic-library unload/unwind/lifetime contracts remain incomplete"
unsupported "CPU intrinsics/SIMD/inline assembly" "five compiler-owned scalar intrinsics, baseline prefetch, unsafe i32x4 add/sub/bitwise/cmpgt/min/max on x86-64 SSE2 and ARM64 NEON, and ZIR-direct vector.sub widening across x86-64-v1..v4 pass, but first-class vector types/ABI, broader portable/FP SIMD intrinsics, inline-assembly operand constraints/clobbers, and full target-feature/effect checking remain incomplete"
unsupported "physical GPU execution" "bounded loader-backed Vulkan/OpenGL/OpenCL execution, Apple gpu-metal fill/depth/blend profiles, and the typed CPU-side GPU launch/buffer/guard-canary contract with @kernel/@device effect isolation pass, but physical Linux native-DRM command submission (E_AMDGPU_SUBMIT_UNIMPLEMENTED), headless CI physical GPU certification, and compiler-typed GPU runtime/device-memory authority remain incomplete"
unsupported "sanitizers" "native x86-64 and ARM64 --sanitize=memory verify exact bounds, trailing 16-byte red zones, 0xA5 quarantine poisoning, large PROT_NONE guard pages, exit-time leak traps, and structured fault-site diagnostics, but allocation/free origin stack reports, leading red zones, stack/global instrumentation, custom allocator tracking, and undefined/thread sanitizer modes remain incomplete"
unsupported "documentation verification map" "generated support matrix, docs consistency, and nine-category convergence map integrity gates pass, but the verification matrix still records incomplete required capabilities across categories 1-8"

echo "════ v2-release pass=$pass fail=$fail ════"
[ "$fail" -eq 0 ]
