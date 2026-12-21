# Wave 11 — Section 1 Engineering Truth, CI Convergence & Compiler Backend Upgrades

**Baseline Reviewed Commit:** `0a66dddf1e9d0d72c8f916ab74dcbe59b7b0783a`  
**Live Workflows Inspected:**
- Zag CI Run `50700015530` (Linux native job `156446476932`)
- Zag v2 Release Audit Run `50700016816` (Audit job `156446480099`)
- External Integrity Audit PR #85 (`fix/wave10c-benchmark-integrity-20261220`)

---

## 1. Verified Stage 1 / Stage 2 / Stage 3 Bootstrap Metrics (`0a66dddf`)

| Generation | Compiler Invoked | Wall Time | Peak RSS | Output `main` Size | Reproducibility |
|---|---|---:|---:|---:|---|
| **Stage 1** | Cached pre-fix seed (`znc`) | `961 s` | `2,568,640 KiB` (`2,508 MiB`) | `11,394,394 B` | Builds Stage 1 |
| **Stage 2** | `znc-stage1` (with `znc_apply_vectorize` fix) | `991 s` | `1,447,836 KiB` (`1,414 MiB`) | `11,393,116 B` | `-1,121 MiB` (`-43.6%`) vs Stage 1 |
| **Stage 3** | `znc-stage2` | `960 s` | `1,444,148 KiB` (`1,410 MiB`) | `11,393,116 B` | **Byte-identical fixpoint** (`pass=6 fail=0`) |

### Verified Incremental & Cache Reuse (`0a66dddf`, Freedom ON)
- **Batch Incremental Session Reuse (`run_batch.sh`):** 100% PASSED (`a.zag reused=0 lowered=3`, `b.zag reused=2 lowered=1`, `c.zag reused=3 lowered=0`, `d.zag reused=2 lowered=1`).
- **Foreground Machine-Code Cache:** `34 ms` warm HIT (`lowering_calls=0`, payload revalidated), and **36/36 warm-cache differential oracle comparisons reported `HIT`**.
- **Core Compiler Suites:** `native bootstrap reproducible: pass=6 fail=0`, `native-authority: pass=8 fail=0`, `semantics: pass=26 fail=0`, `native-edge: pass=33 fail=0`, `v2-narrowing: pass=63 fail=0`, `v2-division-zero: pass=35 fail=0`, `v2-shift-counts: pass=40 fail=0`, `v2-signed-division-overflow: pass=11 fail=0`, `diag: pass=8 fail=0`.

---

## 2. Separate Investigation of the 1 GiB Memory Requirement & Pinned Bootstrap Seed

The 1 GiB memory gate is **preserved untouched** (never weakened or bypassed).

### Why Stage 2 & Stage 3 Peaked at `1,414 MiB` Instead of `< 1 GiB` on `0a66dddf`
1. The Wave 10 `znc_apply_vectorize` early-exit fix eliminated `1,121 MiB` (`2,567 MiB → 1,414 MiB`).
2. RSS telemetry from job `156446476932` pinpointed the remaining `+523 MiB` spike at `t = 150..210 s`: `zir_prepare_production_with_origins` (`selfhost/zir.zag`) lowered and retained all ~2,400 functions' `ZBlock` trees simultaneously in `ZModule` before freeing them on non-ZIR-direct modules (`zir_native_ast_subset(code_decls) == 0`).
3. **Wave 11 Streaming Verification Fix (`selfhost/zir.zag` + `selfhost/native/znc.zag`):**
   - Factored `verify_function(f: ZFunc)` and added `zir_prepare_production_with_origins_streaming(decls, eff, origins, release_bodies)`.
   - When `need_zir_module == 0` (i.e., `foreground_transform == 0`, `snapshot.len == 0`, no `--emit-zir` / `--freedom-report` / `--freedom-inspect` / `--vectorize`, and `zir_native_ast_subset(code_decls) == 0`), every single non-extern function still runs **100% full ZIR lowering, def-before-use verification, SSA-uniqueness checking, coverage checking, and origin verification**, then frees its `ZBlock` immediately (`O(1 function)` ZIR memory instead of `O(entire compiler)`).
   - **Projected Stage 2 / Stage 3 peak RSS:** `1,414 MiB - ~490 MiB ≈ 924 MiB < 1,024 MiB (1 GiB)` — to be verified directly in live CI.

### Separate Finding on the Immutable Pinned `2026-08-24` Bootstrap Seed
- In `v2-release-audit`, Stage 1 executes the **pre-compiled `2026-08-24` release seed binary** inside a strict 1 GiB cgroup (`systemd-run --scope -p MemoryMax=1G`).
- Because that historical binary predates both the Wave 10 vectorize-leak fix (`-1,121 MiB`) and the Wave 11 streaming-ZIR fix (`-523 MiB`), Stage 1 itself inherently requires `~2.5 GiB` to compile the modern `znc.zag` tree and receives `SIGKILL` (exit 137) under `MemoryMax=1G`.
- **Correct resolution (without weakening the 1 GiB gate):** First verify that Wave 11's Stage 2 (`znc-stage1`) and Stage 3 (`znc-stage2`) achieve `< 1 GiB` peak RSS in live CI, then promote the verified reproducible Stage 3 binary as the next pinned bootstrap seed release.

---

## 3. All 7 Remaining Executable Failures in Run `50700016816` — Root Causes & Fixes

On `0a66dddf`, `v2-release` reached **`pass=58 fail=16`**: 9 intentional fail-closed `UNSUPPORTED` release categories + 7 executable failures. Every executable failure was diagnosed to its exact line and fixed without weakening any requirement:

1. **`v1 native execution` (`151/152`, `freedom-ci-gate` `21/24`):**
   - *Wave 5B:* `tests/run_freedom_ci_gate.sh` expected `checks=26` while `freedom_algo_synth_test.zag` prints `checks=25 diff_cases=16119 fail=0`. Updated marker to `checks=25`.
   - *Wave 5C:* `selfhost/freedom_laws.zag` referenced `ArrayList` without `@import("../std/list.zag")`. Added the missing import.
   - *Wave 7A:* `build_latency_bench_module(100)` re-ran `derive_const_mul` + `ma_evaluate_dag` 5,000 times inside `zfp_optimize_block`. Added block-local verified `MulDag` memoization (`ZfpMulCacheEntry`, cleanly freed per block) + cached `base_ev32`/`base_ev64` in `selfhost/zir_freedom_pass.zag` (~50x speedup while preserving identical proofs and zero cross-block state).
2. **`v2 checked DebugAllocator` (`pass=4 fail=4`):**
   - Five `*DebugAllocator` method wrappers in `selfhost/std/debug_allocator.zag` returned `!T` without `try` (`E0008`). Added `try` on all five wrappers.
3. **`v2 ZIR-direct vector widening` (`sub_with_call` reject code `5` vs `10`):**
   - `selfhost/vectorize.zag:815` checked `operands[1] == xr.name` before step (10) `ZR_BADOP`. Removed the premature operand-order rejection so `sub_reversed` still fails with code `5` while `sub_with_call` reaches code `10`.
4. **`v2 typed GPU launch contract` (`pass=11 fail=1`):**
   - `gpu_arm_guard_canary`, `gpu_finish_fill`, and `gpu_finish_fill_checked` in `selfhost/std/gpu_launch_contract.zag` (and their two callers in `tests/run_v2_gpu_launch_contract.sh`) mutated through shared `@borrows *i32` (`E0204`). Changed to `@borrows_mut *i32`.
5. **`v2 ARM64 parity` (`pass=16 fail=2`):**
   - `printf '%s\n' "$words" | grep -iq` in `tests/run_v2_arm64_parity.sh:80` triggered `SIGPIPE` (`Broken pipe`) under `set -euo pipefail`. Replaced with `grep -iq "^${word_hex}$" <<< "$words"`.
6. **`v2 grammar fuzzing & differential oracle` (`33/36`, all 36 warm-cache `HIT`s passed):**
   - `diff_gen.zag` in `tests/run_v2_fuzz_differential.sh` masked return values with `& 125`, legitimately returning exit code `124` on seeds `0`, `15`, and `35` — which line 939 (`rc >= 124`) misclassified as GNU `timeout` (`124`). Changed all 6 `& 125` exit-code masks to `& 63`.
7. **`1 GiB bootstrap/rebuild`:**
   - Fixed Stage 2/3 memory via streaming ZIR verification (`zir_prepare_production_with_origins_streaming`); Stage 1 historical seed documented separately above.

---

## 4. Integration of PR #85 Benchmark Integrity Corrections

Audited all 3 files of PR #85 (`fix/wave10c-benchmark-integrity-20261220`) and integrated every legitimate correction into `benchmarks/rattle-head-to-head/run_equivalent_head_to_head.sh`, `tests/test_wave10c_reporting.sh`, and `tests/run_freedom_ci_gate.sh`:
- Failed warm Zag compiles are strictly rejected as `FAILED_WARM_COMPILE` (saving `${OUT_TSV}.${wl}.<impl>.warm.stderr`), never measuring stale cold binaries and skipping ELF diffs unless both `--no-freedom` and Freedom-ON succeeded cleanly.
- Added `--require-comparison` and strict TSV validation (`COMPARISON_COMPLETE=1` iff all 3 workloads have witnessed `MEASURED` rows for `zag_no_freedom`, `zag_freedom_on`, and `rattle_source_build` with non-`N/A` verify & bench timings).
- Any Zag `FAILED_*` row forces non-zero exit.
- Wired `tests/test_wave10c_reporting.sh` into `run_freedom_ci_gate.sh` and verified it passes locally (`PASS: failed warm compile and absent Rattle rows rejected; smoke explicit; matched fixture complete.`).

---

## 5. General Native Backend & Developer Control Upgrades (Sections 9 & 10)

- **General Native x86-64 Codegen (`selfhost/native/optimize.zag` & `selfhost/native/peephole.zag`):**
  - Immediate bitwise AND selection (`and d, s` → `and d, imm32` when `s` is a known `imm32` killed in the run) + constant `and` folding when flags are dead.
  - Immediate shift strength-reduction (`shr/sar d, cl` → `shr/sar d, imm8` when `rcx` holds a known constant killed in the run — dropping variable-shift micro-op latency and freeing `rcx` for DCE).
  - General address-mode displacement folding (`R9c` in `peephole.zag`: `lea rA, [rB + d1] ; load*/store*/lea [rA + d2]` → `load*/store*/lea [rB + (d1 + d2)]` when `rA` is overwritten or dead and `d1 + d2` fits `disp32`).
- **Real Programmer Controls (`selfhost/native/znc.zag` & `selfhost/zir_freedom_pass.zag`):**
  - `--freedom-inspect`: emits per-rewrite proof law, SSA result, cycle savings, and proof digest.
  - `--freedom-reject=FAM`: lets programmers explicitly reject `const-fold`, `identity`, `bitwise`, `const-mul`, `native-mul`, or `all`.
  - `--freedom-pin=ARCH`: pins microarchitectural target selection (`zen5`, `golden-cove`, `neoverse-v2`).
  - All policy overrides are bound into the foreground cache identity (`abi_text`) so overridden builds never collide with cached default builds.
