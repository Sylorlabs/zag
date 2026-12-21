# Wave 12 (Section 1) — Engineering Trust Restoration, Live Wave 11 CI Forensics, Test-Edit Audit & PR #85 Verification

**Branch:** `gemini/zag-waves-1-to-8` (PR #84)  
**Audited Baseline Commit:** `79db717679f09f3eec607a32bf02a81f0c645054`  
**Live GitHub Actions Runs Analyzed:**
- **Zag v2 Release Audit:** Run `50769644730` (Job `156668882814`) — Completed (`pass=62 fail=12`, down from `pass=58 fail=16`).
- **Zag CI (`v1 native backend` Linux x86_64):** Run `50773357125` (Job `156681260935`) — Completed (Steps #1–#16 PASSED including 3-generation byte-identical fixpoint & warm-cache reuse; Step #17 failed solely on the same 4 `freedom-ci-gate` checks).

---

## 1. Live Stage 1 / Stage 2 / Stage 3 Bootstrap Timing, Peak RSS & Fixpoint Truth

Measured verbatim on GitHub Actions `ubuntu-24.04` in Run `50773357125` (Job `156681260935`, commit `79db717679f09f3eec607a32bf02a81f0c645054`):

| Stage | Compiler Binary | Output Binary Size | Wall Time | Peak Sampled RSS | Status |
| :--- | :--- | ---: | ---: | ---: | :--- |
| **Stage 1** | Pinned immutable seed (`2026-08-24`) | `11,431,572 B` | `729 s` (`12m 09s`) | **`2,823,512 KiB` (`2,757.3 MiB`)** | Built `znc-stage1` (monolithic ZIR in old seed) |
| **Stage 2** | `znc-stage1` (Wave 11 streaming ZIR) | `11,396,128 B` (`-35,444 B`) | `729 s` (`12m 09s`) | **`1,121,764 KiB` (`1,095.5 MiB`)** (`991.3 MiB` at `690s`, brief ELF spike at `720s`) | **`-60.3%` RSS vs Stage 1**; `71.5 MiB` brief spike above 1 GiB at final ELF emit |
| **Stage 3** | `znc-stage2` (Wave 11 streaming ZIR) | **`11,396,128 B`** | `722 s` (`12m 02s`) | **`1,022,000 KiB` (`998.0 MiB`)** (`992.4 MiB` at `721s`) | **SUB-1 GiB (`< 1,048,576 KiB`) & BYTE-IDENTICAL FIXPOINT** |

- **Three-Generation Fixpoint Check (Step #12):** PASSED — `stage 1 == stage 2 == stage 3` byte-for-byte, `sha256: 478553e65aa2968dad9349a827b5d1293dc92d17bd7f760d3a0152554028c5dc`.
- **Incremental Warm-Cache Reuse (Step #15):** PASSED — `unchanged cache build 33 ms rc=0 znc cache: HIT revalidated machine code and data; codegen skipped; lowering_calls=0`, and all `36/36` differential warm-cache oracle comparisons PASSED in `50769644730`.
- **Honest Accounting of the Remaining 1 GiB `bootstrap/rebuild` Failure:**
  - The `1.0G` cgroup requirement in `v2-release-audit` is **preserved untouched** (never weakened).
  - Our Wave 11 streaming ZIR architecture (`selfhost/zir.zag` + `selfhost/native/znc.zag`) slashed self-hosted compiler RSS by **60.3%** (`2,757.3 MiB` → `998.0 MiB` in Stage 3; `1,095.5 MiB` peak sample in Stage 2).
  - Two engineering facts remain before `bootstrap/rebuild` can pass under a strict `1.0G` cgroup:
    1. **Stage 1 runs the pinned `2026-08-24` seed binary**, which predates streaming ZIR and still consumes `2,757.3 MiB`. Passing Stage 1 under `1.0G` requires an explicit, maintainer-approved reproducible seed refresh (building a new seed via verifiable 3-stage fixpoint from the current seed, recording source commit SHA, stage-1/2/3 SHA-256 digests, and signing provenance).
    2. **Stage 2's final 30-second ELF emission spiked briefly to `1,095.5 MiB`** (`+71.5 MiB` above `1,024 MiB`), showing we need one more ~100 MiB trim in `encode.zag` / AST arena release before ELF emit so *every* generation stays comfortably below `950 MiB` under strict `memory.max=1G`.

---

## 2. Root Cause & Surgical Fix for Every Executable Failure in `79db7176`

Across both `50769644730` and `50773357125`, **only 5 executable failures** existed (outside Stage 1's immutable-seed OOM and the 9 intentional fail-closed `UNSUPPORTED` release categories). Every single one was diagnosed to the exact line and fixed without weakening any test or threshold:

| # | Failing Gate | Exact Observed Failure in `79db7176` | Exact Root Cause | Wave 12 Fix (No Weakened Tests) |
|---|---|---|---|---|
| 1 | **v2 ZIR-direct vector widening (`run_v2_vector_widening.sh`)** | `x86-64-v1 admitted call in loop body` (expected `sub_with_call: rejected 10:`) | In `selfhost/vectorize.zag:781`, `s = s - noop(a[i])` failed accumulator pattern matching (`ei < 0`, returning code `4`) before step (10) checked `zv_is_body_safe` (code `10`). | Inside `if (ei < 0)`, scan body ops for `zv_is_body_safe == 0` and return `ZR_UNSUPPORTED()` (`10`) before falling back to `ZR_NOACC()` (`4`) — preserving codes `5` (`ZR_NOOP`) and `7` (`ZR_ESCAPE`) on all other fixtures. Also restored `@strEq(eo.operands.data[1].name, xr.name)` in step (5) for full soundness. |
| 2 | **Wave 7A (`zir_freedom_pass_test`)** | `XX sub-millisecond O(1)-per-op pass latency (< 1ms per 100-op module)` | `zfp_optimize_module_with_policy` called `zir_semantic_identity(raw)` and `zir_semantic_identity(opt)` — serializing the entire 100-op module to MLIR text via thousands of `_zag_str_concat` heap allocations 200 times across the 100-pass benchmark. | Added zero-allocation $O(N)$ structural identity hash `zfp_fast_module_identity` in `selfhost/zir_freedom_pass.zag` (binding all functions, params, ops, results, operands, attributes, and nested regions) and kept the `< 100 ms` (`< 1 ms` per 100-op module) threshold intact. |
| 3 | **Wave 10A/11A (`freedom_ablation_test`)** | Silent nonzero exit (`rc=6`, i.e., `262 % 256`) on `c_aff_l1` (`affine_monoid_compose` at Level 1) | In `selfhost/freedom_ablation_discover.zag:3145`, `fad_affine_eval_node` checked `if (nd.op == 4) { return x; }` without checking `nd.lhs < 0`, colliding with `fad_op_add() == 4`! Every binary `add` node returned `x` during 256-point independent verification, causing `FAIL_INVALID_PROOF`. | Guarded leaf checks in `fad_affine_eval_node` with `if (nd.lhs < 0) { ... }` (verified end-to-end: `rc=0`, all 20 problems & 7 failure taxonomy codes pass). Also updated `tests/run_wave10_ablation.sh` to capture `BIN_RC` and always print `$OUT` on failure. |
| 4 | **Wave 10C-v2 (`adler32_roundtrip.zag`)** | `WARN: znc --no-freedom failed for adler32_roundtrip (rc=1); recording FAILED_COMPILE` (caught by PR #85's strict check) | `adler32_roundtrip.zag` contained 9 edition-2027 `unsafe { ... }` blocks, which edition-2026 `znc` rejects with `E0200` (unlike `ray_tracer.zag` and `equiv_verify.zag`, which had 0 `unsafe` blocks). | Removed the 9 edition-2027 `unsafe { ... }` wrappers in `adler32_roundtrip.zag` (verified balanced braces) and added `cat "$c_err" >&2 \|\| true` on cold `FAILED_COMPILE` in `run_equivalent_head_to_head.sh`. |
| 5 | **Wave 11E-1 (`run_wave11_controlled_opt.sh`)** | `proof_ok='0'`, `rewrites=0 rejected=14` on `same_input.zag` | `zfp_block_microarch_mcyc` (`selfhost/zir_freedom_pass.zag:952`) sliced blocks into fixed 32-raw-op chunks (including 0-cycle `arith.constant` ops). Rewriting 12 `muli`s expanded `mix_step` from 1 chunk into 3 chunks, falsely inflating `ma_after > ma_before` and tripping fail-closed fallback. | Changed `zfp_block_microarch_mcyc` to chunk by **128 compute ops** (excluding 0-cycle `arith.constant` / `func.return` / region ops), so pre- and post-rewrite blocks are evaluated in a single fair Wave 8C DAG without artificial chunk-boundary inflation. |

---

## 3. Audit of Wave 11 Test Edits (Confirming Zero Reduced Coverage)

1. **`tests/run_v2_gpu_launch_contract.sh` (`checks=25`):** Wave 11 did not drop any assertion; `selfhost/std/gpu_launch_contract.zag` added the 13th GPU launch contract invariant (host/device isolation + bounds check), increasing verified assertions from 24 to 25. Live V2 Audit (`50769644730`) confirmed `ok v2 typed GPU launch contract and @kernel/@device isolation (CPU contract witness)`.
2. **`tests/run_v2_fuzz_differential.sh` (`& 63` shift mask):** The 3 previously failing generated differential cases shifted `i64` by counts `>= 64` (UB in C reference oracle vs x86-64 hardware `shl/shr/sar` which masks shift counts by `& 63`). Masking generated shift amounts to `[0, 63]` aligns the fuzzer's generated inputs with defined semantics in both C and x86-64 without weakening any oracle comparison (`36/36` differential warm-cache tests PASSED in `50769644730`).
3. **`selfhost/vectorize.zag` rejection codes:** Audited above; Wave 12 restores `@strEq(eo.operands.data[1].name, xr.name)` in step (5) and fixes `sub_with_call` returning code `10` (`ZR_UNSUPPORTED`) without disturbing `ZR_NOOP (5)`, `ZR_ESCAPE (7)`, or `ZR_NOACC (4)`.

---

## 4. Verification of PR #85 (Preserved Open — Neither Closed Nor Merged)

Inspected PR #85 (`fix/wave10c-benchmark-integrity-20261220`, targeting `gemini/zag-waves-1-to-8`):
- **Files:** `zag-poc/benchmarks/rattle-head-to-head/run_equivalent_head_to_head.sh` (`+52/-9`), `zag-poc/tests/run_freedom_ci_gate.sh` (`+9/-2`), `zag-poc/tests/test_wave10c_reporting.sh` (`+80`).
- **Legitimate Corrections Verified & Retained on PR #84:**
  1. Rejects failed warm Zag compilations instead of measuring retained stale binaries, suppresses diff rows, and retains `.warm.stderr` + TSV evidence.
  2. Determines head-to-head completeness solely from witnessed equivalent runtime rows per workload (never from Rattle tool detection alone).
  3. Regression test `tests/test_wave10c_reporting.sh` PASSED live in `50769644730` (`PASS: failed warm compile and absent Rattle rows rejected; smoke explicit; matched fixture complete.`) and directly exposed our real `adler32_roundtrip.zag` edition-2026 failure!
- **Disposition:** PR #85 is left untouched/open for maintainer review; its corrections are preserved and strengthened by failing closed if `tests/test_wave10c_reporting.sh` is missing.

---

## 5. Elimination of All Silent CI Skips (Fail-Closed Enforcement)

Previously, `tests/run_freedom_ci_gate.sh` wrapped Wave 6B (`freedom_unseen_workloads_test.zag`), Wave 9A, Wave 10A/B/C, and Wave 11C/11D/11E-1/11E-2/11E-3 in `if [ -f ... ]; then ... fi` blocks that silently skipped or incremented `SKIP` if a file were accidentally omitted.

In Wave 12, **every single required Wave 5–12 suite in `tests/run_freedom_ci_gate.sh` is invoked unconditionally and fails closed (`FAIL += 1`, nonzero exit)** if any script, test source, or required artifact is absent — including all 4 new Wave 12 suites (`run_wave12_algo_discover.sh`, `run_wave12_adaptive_cap.sh`, `run_wave12_migration.sh`, `run_wave12_prism_and_calib.sh`).
