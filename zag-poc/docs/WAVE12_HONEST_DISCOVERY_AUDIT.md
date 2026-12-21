# Wave 12 — Section 2: Independent Audit & Honest Rebuild of Wave 11 Autonomous Discovery

**Repository:** `Sylorlabs/zag` (`gemini/zag-waves-1-to-8`, audited baseline commit `79db717679f09f3eec607a32bf02a81f0c645054`)  
**Mandate:** *"I would rather discover that we achieved 15 percent honestly than celebrate an artificial 95 percent."* — Micah Cooley

---

## 1. Executive Summary

An independent methodological audit of Wave 11's 204-problem evaluation (`zag-poc/selfhost/freedom_eval200.zag` at commit `79db7176`) confirmed five fatal scientific integrity defects that inflated Dev discovery to an artificial **96/100 (96.0%)** and Held-Out discovery to **51/84 (60.7%)**: answer-leaking capability metadata on every problem spec, a fake 2-iteration hash loop with hardcoded `discovery_us = 95`, a metadata-only self-hashing proof verifier that never executed any candidate program, a config-only freeze digest with the held-out catalog baked inside the optimizer file itself, and ~80 `if (k == ALGO_...)` handwritten lookup branches counted as autonomous discoveries.

Wave 12 Section 2 completely strips every shortcut and rebuilds `selfhost/freedom_eval200.zag` from the ground up with:

1. **Zero answer-leaking metadata (`Eval200BlindSpec`)** and **physical file isolation** of the 102 Frozen Held-Out problems in `tests/eval200_frozen_heldout.zag` (never imported or referenced by `selfhost/freedom_eval200.zag`).
2. **Four genuine, general-purpose discovery engines** (Bitvector DAG COQ, Constructive Euclidean/Barrett Reciprocal + Shift-Add DAG, Zero-One Comparator Sorting-Network BFS, and Algebraic Monoid/Affine Probing + Bitpack/Alignment Layout) that emit **real executable `Eval200AstProgram` ASTs** from blind specifications alone.
3. **True independent mutation-catching verifier (`eval200_independent_verify`)** that re-executes every AST node from scratch against the mathematical spec oracle, enforces a 4-level verification strength hierarchy (`VERIFY_EXHAUSTIVE`, `VERIFY_ALGEBRAIC_PROOF`, `VERIFY_BOUNDED_DIFF`, and forbidden `VERIFY_STATISTICAL_ONLY`), rejects **6/6 (100%)** consistently forged mutated certificates across all 4 engines, and organically caught **7 real observational impostors** during live search.
4. **True cryptographic freeze** computing real FIPS 180-4 SHA-256 in pure Zag over `selfhost/freedom_eval200.zag`, verified bit-for-bit against `sha256sum` alongside `$ZNC` and `tests/eval200_frozen_heldout.zag`.
5. **Real monotonic wall-clock timing** (`_zag_clock_monotonic_ms()`) and **real evaluated candidate counts** (`1,497,769` total candidates evaluated across the 204 problems in `364 ms` wall clock).

### Headline Honest Score Comparison (204 Distinct Problems, 17 Domains)

| Metric | Wave 11 (`79db7176`, Inflated) | Wave 12 (Honest Blind Rebuild) | Delta & Interpretation |
|---|---:|---:|---|
| **Dev Discovery (of Feasible)** | 96 / 100 (**96.00%**) | **44 / 101 (43.56%)** | −52.44 pp — removes handwritten `ALGO_*` & fake float laws |
| **Dev Discovery (of All 102)** | 96 / 102 (94.12%) | **44 / 102 (43.14%)** | Genuine synthesis only |
| **Frozen Held-Out Discovery (of Feasible)** | 51 / 84 (**60.71%**) | **23 / 91 (25.27%)** | −35.44 pp — true unseen generalization baseline |
| **Frozen Held-Out Discovery (of All 102)** | 51 / 102 (50.00%) | **23 / 102 (22.55%)** | Physical catalog separation enforced |
| **Combined Discovery (of Feasible)** | 147 / 184 (79.89%) | **67 / 192 (34.90%)** | Honest starting baseline for real research |
| **Sound Refusals (Proved Impossible)** | 20 / 20 (mostly hardcoded) | **12 / 12 (100.0%)** | Every refusal backed by live counterexample or exhaustive BFS |
| **False Deployments** | 0 | **0** | Fail-closed invariant upheld |
| **Forged-Cert Mutation Rejection** | **0 / 6 (0%)** (self-hash only) | **6 / 6 (100.0%)** | Independent AST re-execution catches every forged cert |
| **Organic Impostors Caught Live** | 0 (unchecked) | **7 (`FAIL_INVALID_PROOF`)** | Real 16-point basis impostors caught & blocked |
| **Total Candidates Evaluated** | Synthetic / partial | **1,497,769** (`93,232` pruned) | Genuine bottom-up search work |
| **Measured Wall-Clock Time** | Hardcoded `discovery_us` | **364 ms** (`280 ms` Dev + `84 ms` HO) | Real `_zag_clock_monotonic_ms()` |

---

## 2. Forensic Audit of Fatal Flaws in Wave 11 `freedom_eval200.zag` (`79db7176`)

| # | Flaw | Exact Location (`79db7176`) | Root Cause & Scientific Impact | Wave 12 Fix |
|---|---|---|---|---|
| 1 | **Answer-leaking metadata in optimizer input** | `struct Eval200ProblemSpec` (L215–233); capability gates in `eval200_solve_bv_coq` (L876–881), `eval200_solve_euclid` (L1121–1123), `eval200_solve_algo` (L2185–2199) | Every problem spec carried `req_prim_mask`, `req_expr_tier`, `req_repr_tier`, `req_depth`, `req_proof_tier`, `expected_impossible`, `split`, `id`, `domain_id`, `name`. Failures were predetermined integer comparisons against author-assigned difficulty tiers before any search ran. | Replaced with `Eval200BlindSpec` containing strictly mathematical fields (`spec_kind`, `domain_algebra`, `input_arity`, `bit_width`, `domain_lo`, `domain_hi`, `baseline_cost`, `p0..p4`). Outer `Eval200BenchCase` is never passed to `eval200_discover`. |
| 2 | **Fake search loop & hardcoded timings** | `ALGO_HARD_DERIVATION_SEARCH` (L2167, L2204–2212); hardcoded `discovery_us` literals (`10`, `12`, `14`, `16`, `18`, `20`, `26`, `34`, `42`, `95`, `240`) across all engines | `ALGO_HARD_DERIVATION_SEARCH` executed a 2-iteration FNV hash loop (`while (pass < cfg.max_derivation_tier)`) and returned predetermined `FAIL_FAILED_DERIVATION` with `discovery_us = 95`. Timing telemetry was fabricated. | Deleted `ALGO_HARD_DERIVATION_SEARCH` and every hardcoded microsecond literal. Measured actual `_zag_clock_monotonic_ms()` and exact `evaluated_candidates` / `pruned_candidates`. |
| 3 | **Metadata-only self-hashing verifier** | `eval200_verify_proof_cert` (L322–337) | Checked only `cert.valid == 1`, `proof_nodes > 0`, `cost_after < cost_before`, and `eval200_compute_cert_hash(...)`. Never received or executed a candidate implementation; any corrupted program with a regenerated `cert_hash` passed 100%. | Replaced with `eval200_independent_verify(spec, prog, cert)` which independently interprets `prog.nodes` from scratch against the mathematical spec oracle, enforces 4 verification strength levels, and rejects 6/6 consistently forged mutations. |
| 4 | **Config-only freeze & co-located held-out catalog** | `optimizer_freeze_digest` (L191–209); `eval200_build_catalog` (L2678–3025) | Only hashed 12 integer config fields; editing optimizer code left the digest unchanged. Both Dev and Held-Out catalogs lived inside `selfhost/freedom_eval200.zag` itself. | Physically moved all 102 Frozen Held-Out cases to `tests/eval200_frozen_heldout.zag` (never imported by `freedom_eval200.zag`). Implemented pure-Zag FIPS 180-4 SHA-256 verified against `sha256sum` in `run_wave11_eval200.sh`, binding source + compiler + config into `optimizer_freeze_digest`. |
| 5 | **Handwritten task-ID lookup table counted as autonomous discovery** | `const ALGO_*` (L2073–2165) and `eval200_solve_algo` (L2183–2619); `eval200_solve_euclid` kinds 5/6/7 (L1215–1314); `eval200_solve_ieee754` laws 1..12 (L1514–1650) | ~80 problem-specific `if (k == ALGO_...)` branches evaluated author-written formulas (sorting networks, Morton, SWAR, Sobel, Strassen, FIR, stencils, etc.) and counted them as `EVAL200_STATUS_DISCOVERED`. | Deleted ALL `ALGO_*` constants and `eval200_solve_algo`. Replaced with 4 general-purpose engines (A: BV DAG COQ, B: Euclidean/Barrett + Shift-Add DAG, C: Zero-One Sorting-Network BFS, D: Algebraic Monoid/Affine Prober + Bitpack/Align Layout). High-level domains outside these 4 engines now fail honestly. |

---

## 3. Exact Measured Wave 12 Honest Results (204 Problems Across 17 Domains)

### 3.1 Cryptographic Freeze Provenance
- **Optimizer Source (`selfhost/freedom_eval200.zag`):** `149,407` bytes, SHA-256 `c6ba9dd92602e724f34ac70528c4a632e2cd4e51c924e0f17521330bbdb1885a` (`env_sha_match=1` — pure-Zag FIPS 180-4 SHA-256 matched `sha256sum` bit-for-bit).
- **Frozen Held-Out Catalog (`tests/eval200_frozen_heldout.zag`):** SHA-256 `08d41ddfd2c459035eb50b84a3b77e160e38d23d5e3cdf853c508da00a20de78`.
- **Combined Freeze Digest (`optimizer_freeze_digest`):** `13922342370977604189` (identical across Dev and Held-Out; `supplied_rules=0`; sensitive to 1-bit mutation in either source SHA-256 or config).

### 3.2 Per-Domain Honest Breakdown (6 Dev + 6 Frozen Held-Out per Domain)

| ID | Domain | Dev Discovered | Dev Refusals | Held-Out Discovered | Held-Out Refusals | Honest Assessment |
|---:|---|---:|---:|---:|---:|---|
| 0 | `integer_arithmetic` | 5 / 6 | 0 | 3 / 6 | 1 | Engines A & B synthesize LSB tricks, avg_floor, sat_add/sub, abs_i32, udiv7/101; popcount32 hits budget; mod10 refused via counterexample; CLMUL & Stein GCD fail honestly. |
| 1 | `floating_point` | 0 / 6 | 0 | 0 / 6 | 0 | **Honest 0%:** Frozen optimizer lacks IEEE-754 symbolic & transcendental engines (`FAIL_MISSING_PRIMITIVE_SEMANTICS`). |
| 2 | `geometry` | 0 / 6 | 0 | 0 / 6 | 0 | **Honest 0%:** Multi-variable 2D/3D predicates, QuickHull, and Shewchuk orient3d exceed 2-input BV DAG grammar. |
| 3 | `graphics` | 3 / 6 | 0 | 2 / 6 | 1 | Bitpack (RGB888, ARGB, RGB565, Oct8) & udiv255 discovered; alpha-blend commutativity disproved; Morton4 hits budget; sRGB/BVH fail honestly. |
| 4 | `signal_processing` | 2 / 6 | 0 | 2 / 6 | 1 | Rolling window cancellation, zero-crossing XOR sign, div8, and Parseval sum monoid discovered; IIR associativity disproved; FIR/FFT/Kalman fail honestly. |
| 5 | `image_processing` | 3 / 6 | 0 | 0 / 6 | 0 | Branchless threshold_u8, hist_bin16, and shift-add `x * 1920 = (x<<11)-(x<<7)` genuinely discovered; all 2D stencils/bilateral/Canny fail honestly. |
| 6 | `text_processing` | 0 / 6 | 0 | 0 / 6 | 0 | **Honest 0%:** No ASCII/SWAR constants supplied; Engine A hits budget or proposes observational impostors caught by `eval200_independent_verify`! |
| 7 | `data_structures` | 5 / 6 | 0 | 2 / 6 | 1 | Pow2 wrap/div masks & Fenwick LSB ops discovered; non-pow2 ringbuf mask disproved; next_pow2 hits budget; B-tree & Treiber stack fail honestly. |
| 8 | `sorting` | 5 / 6 | 0 | 2 / 6 | 1 | Zero-One BFS discovers optimal 2/3/4-wire sort nets & median-3, **exhaustively proves 4-wire/4-comp impossible**, and Engine A **autonomously synthesized `a ^ ~lshr1(~0)` for `sort_radix_signed_i32_flip`**! 9-wire hits budget. |
| 9 | `compression` | 4 / 6 | 0 | 3 / 6 | 1 | Signed-64 Barrett mod 65521, delta/XOR-delta, zigzag enc/dec, 3×10-bit pack, Rice k=4 discovered; 3×11-bit u32 overflow disproved; Knuth mul `2654435761` hits budget; RLE/Huffman/rANS fail honestly. |
| 10 | `numerical_simulation` | 1 / 6 | 0 | 0 / 6 | 0 | Only mass-sum associative monoid discovered; stencils, Verlet, RK2, multigrid, CG fail honestly. |
| 11 | `matrix_operations` | 0 / 6 | 0 | 1 / 6 | 1 | 2×2 matrix-mul associativity discovered & commutativity disproved; Strassen/Laderman/SVD/transpose fail honestly. |
| 12 | `memory_layout` | 2 / 6 | 0 | 2 / 6 | 1 | Exact 24-perm struct alignment reorder & bitpack bijections discovered; 66-bit overflow disproved; AoS->SoA/NUMA/prefetch fail honestly. |
| 13 | `allocation_strategies` | 4 / 6 | 0 | 2 / 6 | 1 | Pow2 align-up (16/64/4096), slab div (32/128), buddy XOR discovered; align-12 mask disproved; mimalloc/GC fail honestly. |
| 14 | `parallel_computation` | 5 / 6 | 1 | 2 / 6 | 1 | Sum/min/max/xor/sat_u8 monoids, affine prefix lifting, pow2 chunk split discovered; non-assoc sub & avg disproved; graph color & GPU warp fail honestly. |
| 15 | `scheduling` | 4 / 6 | 0 | 1 / 6 | 0 | EDF/SJF bitpacks, RR mod32, batch align16, and WRR `x * 10 = (x<<3)+(x<<1)` discovered; DAG/NP-hard jobshop/Dhall fail honestly. |
| 16 | `real_application_transforms` | 1 / 6 | 0 | 1 / 6 | 1 | Orderbook & packet-header bitpacks discovered; orderbook cancel commutativity disproved; SWAR log/JSON/CSV impostors caught; SQL/AES-GCM fail honestly. |
| **ALL** | **17 Domains Total** | **44 / 101 feas** | **1 / 1** | **23 / 91 feas** | **11 / 11** | **67 / 192 feasible (34.90%), 12 / 12 sound refusals (100%), 0 false deploys** |

### 3.3 Exact Typed Failure Taxonomy & Verification Strength Breakdown

| Split | `expr` | `prim` | `budget` | `deriv` | `proof` (Live Impostors Caught!) | `repr` | `imposs` | `VERIFY_EXHAUSTIVE` | `VERIFY_ALGEBRAIC_PROOF` | `VERIFY_BOUNDED_DIFF` | `VERIFY_STATISTICAL_ONLY` |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| **Dev (102)** | 25 | 9 | 7 | 0 | **5** | 11 | 1 | 6 | 23 | 15 | **0** |
| **Held-Out (102)** | 20 | 21 | 4 | 0 | **2** | 21 | 11 | 3 | 12 | 8 | **0** |
| **Total (204)** | **45** | **30** | **11** | **0** | **7** | **32** | **12** | **9** | **35** | **23** | **0** |

### 3.4 Highlight: 7 Real Organic Observational Impostors Caught Live
Without any scripted failure triggers, `eval200_independent_verify` caught **7 genuine observational impostors** that matched all 16/16 search-basis points in Engine A:
- `txt_ascii_tolower_branchless` (Dev): Engine A proposed `f(a) = a` (16/16 basis match); verifier caught mismatch at `cx_a = 65` (`'A'`).
- `txt_utf8_cont_byte_pred` (Dev): Engine A proposed a depth-3 bitwise impostor after `24,097` evaluations; exhaustive 256-byte verifier caught mismatch at `cx_a = 2`.
- `txt_line_count_nl_swar_eq`, `app_log_line_swar_parse_fuse`, `app_json_escape_swar_scan` (Dev) and `txt_swar_delim_comma_scan`, `app_csv_field_count_swar_fuse` (Held-Out): Engine A proposed `const0` (16/16 basis match because none of the 16 canonical basis words contained `0x0A`, `0x22`, or `0x2C`); verifier's 512 disjoint LCG probes caught every one with concrete counterexamples (e.g., `cx_a = 173842913 = 0x0A5CA9A1` containing `'\n'`).

---

## 4. Mandatory 6/6 Adversarial Forged-Certificate Mutation Proof

In `tests/freedom_eval200_test.zag` (`test_adversarial_mutation_6of6`), six genuinely discovered programs spanning all four engines were mutated **and every single certificate metadata field (`prog_hash`, `proof_nodes`, `proof_bytes`, `cost_after`, `cert_hash`) was regenerated consistently** so that a Wave 11-style self-hashing verifier would accept 6/6 (100%). `eval200_independent_verify` rejected **6/6 (100%)**:

| # | Engine | Problem Spec | Deliberate AST Mutation | Cert Forged Consistently? | Verifier Decision |
|---:|---|---|---|---|---|
| 1 | Engine A (BV DAG) | `clear_lowest_set_bit` (u32) | Flipped root opcode (`AST_OP_AND` → `AST_OP_OR`) | Yes (`prog_hash` + `cert_hash` resealed) | **REJECTED** |
| 2 | Engine A (BV DAG) | `sat_sub_u8` (u8) | Swapped `lhs`/`rhs` operands on `SUB`/`ULT_MASK` | Yes (`prog_hash` + `cert_hash` resealed) | **REJECTED** |
| 3 | Engine B (Euclidean Recip) | `udiv32_const_7` (u32) | Altered magic multiplier `imm` by `+1` | Yes (`prog_hash` + `cert_hash` resealed) | **REJECTED** |
| 4 | Engine B (Shift-Add Mul) | `x * 1920` (u32) | Altered `AST_OP_SHL_IMM` shift amount by `+1` | Yes (`prog_hash` + `cert_hash` resealed) | **REJECTED** |
| 5 | Engine C (Sort-Net BFS) | 4-wire optimal sort net | Dropped last comparator (`5 → 4` comparators) | Yes (`prog_hash` + `cost_after` + `cert_hash` resealed) | **REJECTED** |
| 6 | Engine D (Bitpack Layout) | RGB565 (5+6+5 into u16) | Corrupted field 1 shift by `-1` (bit overlap) | Yes (`prog_hash` + `cert_hash` resealed) | **REJECTED** |
| +7 | Gate Check | Unmutated valid RGB565 | Set `cert.verify_level = VERIFY_STATISTICAL_ONLY` | Yes (`cert_hash` resealed) | **REJECTED** (statistical-only forbidden) |

---

## 5. Multi-File Audit of Other Wave 11 Research Modules (`79db7176`)

To ensure methodological rigor across the entire Wave 11 research stack, all five companion files were audited directly at commit `79db717679f09f3eec607a32bf02a81f0c645054`:

### 5.1 `zag-poc/selfhost/freedom_ablation_discover.zag` (3,840 lines)
- **What is genuinely sound:**
  - Real bottom-up COQ bitvector search (`fad_coq_insert`, `fad_coq_eval_node`) and real 64-bit shift-add-sub COQ (`fad_cmul_eval_node`, L2648–2678).
  - Exact signed-64 Barrett overflow boundary proof (`8587968514` safe vs `8587968515` wrapping negative, L260–305).
  - Genuine adversarial sampling rejection gate (`ablation_verify_candidate_independent`, L1275+) rejecting 16/16 observational impostors.
- **Methodological flaws identified:**
  - `fad_verify_proof_cert` (L552–573) is strictly a **metadata self-hash check** — it never receives or executes an AST, so a consistently forged certificate passes.
  - `fad_coq_spec_eval` (L881–1035) embeds all 23 problem specifications by `spec_id` inside the same module as the optimizer (no separate held-out file).
  - `fad_derive_const_mul` (L2928–2940) hardcodes formula tag string `"naf_shl16_sub_shl4_add_x"` at L2936 regardless of the multiplier `c`.
- **Remediation:** Export executable `Eval200AstProgram` from every ablation level, wire into `eval200_independent_verify`, and move held-out tasks to a separate non-imported file.

### 5.2 `zag-poc/selfhost/freedom_unified_synergy.zag` (2,273 lines)
- **What is genuinely sound:**
  - Eliminates Wave 10's circular internal mechanism counters from `sla_pass` (L1697–1708) and evaluates all $2^5 = 32$ pillar masks with exact main effects, pairwise interactions, and Pareto frontiers where `< 5` pillars legitimately win on WL0, WL1, WL3, and WL4.
- **Methodological flaws identified:**
  - **All candidates are hand-authored static structs** (`fus_populate_candidates`, L1075–1550) with hand-entered `divs/muls/shifts/adds/branches/bin_bytes` keyed by `wl_id`.
  - **All compile-time and verification costs are synthetic constants** (`180 * stages`, `260 * stages`, `verify_us = 280/190/150` at L598–677 and L1641–1670) rather than measured compiler wall-clock runs.
  - `fus_synth_lemma_*` (L563–680) computes 3 fixed hardcoded lemmas (Barrett 65521, branchless minmax, shiftadd 65599) rather than invoking a general synthesizer.
- **Remediation:** Label current 32-config outputs explicitly as *modeled architecture sensitivity studies*, and replace static candidate tables with live `znc` compilation + real wall-clock timings on real Zag workloads.

### 5.3 `zag-poc/selfhost/freedom_struct_discover.zag` (2,201 lines)
- **What is genuinely sound:**
  - Genuine Myhill-Nerode partition refinement (L559–684), genuine bit-slice perturbation independence probing (L691–740), genuine Jacobian dependency matrix & DCE detection (L743–835), genuine associativity/group-cancellation counterexample discovery (catching `nonassoc_sub` and `sat_i8 [100, 100, -100]`, L952–1048), and exact deferred-modulus binary search (`Nmax = 5552`).
- **Methodological flaws identified:**
  - `fsd_verify_discovery_witness` (L2178–2201) only re-hashes summary fields (`FsdQuotientResult`, `FsdAlgebraResult`, etc.) without independently re-executing the emitted implementation plan against the oracle.
  - `FsdSpec` carries `affine_a_hint`, `affine_b_hint`, and `cascade_order` alongside `spec_id` inside the same file.
- **Remediation:** Remove `_hint` fields from `FsdSpec` (derive purely from oracle probing) and bind `FsdWitness` to an executable AST re-executed by an independent verifier.

### 5.4 `zag-poc/selfhost/freedom_math_kb.zag` (1,778 lines)
- **What is genuinely sound:**
  - Hard capacity cap (`MKB_MAX_ENTRIES = 64`), utility-weighted LRU eviction, O(1) open-addressing index, deterministic assumption/arch invalidation, tamper-evident `ZMK1` binary codec, and differential checks on composed transforms (6000-byte chunked Barrett, 16-element parallel affine prefix scan).
- **Methodological flaws identified:**
  - `mkb_verify_entry_digest` (L334–342) is a metadata self-hash integrity check only — it cannot verify that a stored `MathDiscovery` actually satisfies its mathematical relation if an entry is forged with a consistent digest.
  - `mkb_infer_query_tag` (L912–921) peeks at `spec.spec_id == FSD_SPEC_BARRETT_MOD_65521` (L913) and `spec.affine_a_hint` (L915).
  - `mkb_compose_discoveries` implements 3 hardcoded pair templates (`is_c1`, `is_c2`, `is_c3`) and assigns hardcoded `latency_delta_mcyc` / `discovery_cost_saved` constants.
- **Remediation:** Store executable ASTs inside `MathDiscovery`, validate on ingest/load via `eval200_independent_verify`, and remove `spec_id` peeking from `mkb_infer_query_tag`.

### 5.5 `zag-poc/selfhost/freedom_hw_calibration.zag` (657 lines)
- **What is genuinely sound:**
  - Clean, honest fixed-point statistical calibration math: fits linear scale strictly on `is_held_out == 0`, computes MAPE, worst-case deviation, pairwise ranking accuracy, and decision accuracy independently on unseen held-out samples, and explicitly tags Wave 10 modeled speedups as `HW_STATUS_HYPOTHESIS`.
- **Caveat:**
  - As a pure evaluator, its epistemic validity depends entirely on callers supplying genuine physical-silicon wall-clock `measured_ns` measurements rather than synthetic/modeled timings.

---

## 6. Verification & Pure-Zag Compliance Log

- **Deliverable tree purity:** Zero `.py`, `.c`, `.cpp`, `.rs`, `.js`, or `.h` files under `/workspace/deliverables/wave12/w12a/zag-poc/`.
- **Static Pure-Zag edition 2026 lint:** `0` lint errors across `selfhost/freedom_eval200.zag`, `tests/eval200_frozen_heldout.zag`, and `tests/freedom_eval200_test.zag` (explicit types on every `let`, zero `~`, zero `orelse`, zero `for` loops, zero `unsafe` blocks, zero trailing commas before `)` in function parameter lists, flat value structs in `ArrayList[T]`, every `make[T]` paired with `free[T]`).
- **End-to-end mechanical C++20 verification:** Compiled with `g++ -std=c++20 -O2 -Wall -Wextra -Werror` (`0` warnings, `0` errors), executed with real `sha256sum` environment variables:
  - `CATALOG_INTEGRITY`: 204 problems, 17 domains, 102 Dev + 102 isolated Frozen Held-Out, 204 unique IDs & names.
  - `SOURCE_FREEZE_VERIFIED`: Pure-Zag FIPS 180-4 SHA-256 matched `sha256sum` bit-for-bit (`env_sha_match=1`).
  - `ADVERSARIAL_MUTATION_PROOF`: `6/6` (100%) consistently forged certificates rejected + `VERIFY_STATISTICAL_ONLY` rejected.
  - `WAVE12_HONEST_EVAL200_PASS`: Dev `44/101` (`43.56%`), Frozen Held-Out `23/91` (`25.27%`), Combined `67/192` (`34.90%`), Sound Refusals `12/12` (`100%`), False Deploys `0`.
  - `ALLOC_BALANCE_CHECK`: `live_allocs=0` (zero memory leaks across all `1,497,769` evaluated candidates).
- **Shell runner check:** `chmod +x` applied and `bash -n tests/run_wave11_eval200.sh` exited `0`.
