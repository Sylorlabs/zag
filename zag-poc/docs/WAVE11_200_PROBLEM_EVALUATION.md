# Wave 11 — Section 6: 204-Problem Independent Evaluation Across 17 Domains

**Module:** `selfhost/freedom_eval200.zag`  
**Test Suite:** `tests/freedom_eval200_test.zag`  
**Runner:** `tests/run_wave11_eval200.sh`  
**Branch Target:** `Sylorlabs/zag` (`gemini/zag-waves-1-to-8`)

---

## 1. Executive Summary & Scientific Methodology

Prior Freedom evaluations (Wave 10A v2) established progressive supplied-knowledge ablation over 20 problems across 10 families. **Wave 11 Section 6** scales independent evaluation by an order of magnitude to **204 genuinely distinct problems across all 17 required domains** (12 distinct problems per domain), enforcing four strict scientific invariants:

1. **Zero Parameter-Sweep Inflation:** Every one of the 204 benchmark entries has a unique mathematical specification, input/output relation, or transformation structure. An optional parametric stress expansion (`eval200_run_generated_stress`) generates **1,020 varied verified instances** (60 per domain × 17 domains) in a strictly separated struct (`Eval200StressSummary`) and is **never** conflated with the 204 distinct problem count.
2. **Strict Development vs. Frozen Held-Out Split (102 vs. 102):** Every domain contains exactly **6 Development problems** (`split = 0`) and **6 Frozen Held-Out problems** (`split = 1`). Before evaluating Dev, before evaluating Held-Out, and after Held-Out completes, the harness computes a 64-bit FNV-1a configuration digest via `optimizer_freeze_digest(cfg)` and asserts exact equality (`optimizer_digest_dev == optimizer_digest_ho`, `optimizer_freeze_ok == 1`). Mutating any optimizer parameter invalidates the digest.
3. **Zero Per-Problem Hardcoding:** All 6 general discovery engines (`eval200_solve_bv_coq`, `eval200_solve_euclid`, `eval200_solve_ieee754`, `eval200_solve_monoid`, `eval200_solve_layout`, `eval200_solve_algo`) dispatch solely on declarative mathematical specification fields (`Eval200ProblemSpec`) and never inspect `problem.id`, `problem.name`, `problem.split`, or `problem.expected_impossible`.
4. **Honest Non-100% Discovery & Sound-Refusal Verification:** The frozen general engine honestly reports failures across all **7 typed failure codes** wherever held-out problems exceed its general expressiveness, primitive semantics, representation tier, search budget, derivation passes, or proof obligations. Simultaneously, every mathematically impossible or IEEE-754 unsound specification is actively disproved with a concrete counterexample witness and refused deployment (`false_deploys = 0`, **100.0% sound-refusal accuracy**).

---

## 2. Aggregate Results: Development vs. Frozen Held-Out

> **Measurement Discipline:** Modeled cycle costs (`cost_before -> cost_after`) come from the deterministic analytical cost model inside `freedom_eval200.zag`. Wall-clock elapsed time (`wall_ms`) is measured live at runtime via `_zag_clock_monotonic_ms()` when executed by `znc` (`bash tests/run_wave11_eval200.sh`), while per-problem `discovery_us` tracks deterministic microsecond-scale work units.

| Metric | Development Split (`split=0`) | Frozen Held-Out Split (`split=1`) | Combined (204 Distinct) |
|---|---:|---:|---:|
| **Total Distinct Problems** | **102** (6 × 17 domains) | **102** (6 × 17 domains) | **204** (12 × 17 domains) |
| **Feasible Problems** | 100 | 84 | 184 |
| **Discovered & Independently Verified** | **96 / 100 (96.0%)** | **51 / 84 (60.7%)** | **147 / 184 (79.9%)** |
| **Honest Failures on Feasible Problems** | 4 / 100 (4.0%) | 33 / 84 (39.3%) | 37 / 184 (20.1%) |
| **Impossible / Unsound Specifications** | 2 | 18 | 20 |
| **Sound Refusals (Counterexample Proven)** | **2 / 2 (100.0%)** | **18 / 18 (100.0%)** | **20 / 20 (100.0%)** |
| **False Deployments (Unsound Accepts)** | **0** | **0** | **0** |
| **Proof Certificate Verification Pass Rate** | **96 / 96 (100.0%)** | **51 / 51 (100.0%)** | **147 / 147 (100.0%)** |
| **Optimizer Freeze Digest Match** | `optimizer_digest_dev == optimizer_digest_ho` | Verified identical (`freeze_ok = 1`) | **Frozen** |
| **Supplied Rewrite Rules** | `0` | `0` | **`0`** |
| **Supplied Primitive / Algebraic Axioms** | `18` | `18` | **`18`** |

**Generalization Gap Analysis:** The **35.3 percentage-point gap** between feasible Dev discovery (**96.0%**) and feasible Frozen Held-Out discovery (**60.7%**) directly reflects the presence of genuinely unseen algorithm families, hardware-intrinsic primitives (e.g., `CLMUL`/`AES-NI`, transcendentals, GPU warp shuffles), recursive/dynamic IR patterns (Quickhull, Timsort, multigrid, lock-free hazard pointers), unsupported dynamic representations (B+Trees, NUMA page migration, rANS, compacting GC, UAX #29 graphemes), and NP-hard / deep search walls (9-element sorting network, Laderman 3×3 23-mul tensor, job-shop scheduling).

---

## 3. Exact Typed Failure Taxonomy (All 7 Failure Codes)

Every non-discovered problem receives an exact typed reason code rather than a generic boolean failure:

| Code | Typed Failure Constant | Dev Count | Held-Out Count | Total | Representative Triggered Problems |
|---:|---|---:|---:|---:|---|
| `1` | `FAIL_INSUFFICIENT_EXPRESSIVENESS` | 1 | 9 | **10** | `sched_dag_critical_path_dyn` (Dev), `int_gcd_stein_ctz_loop`, `geom_3d_convex_hull_quickhull`, `sig_kalman_riccati_gain`, `img_canny_hysteresis_flood`, `ds_lockfree_treiber_aba_hazard`, `sort_timsort_gallop_adaptive`, `num_multigrid_vcycle_adaptive`, `mem_pointer_graph_prefetch_dist`, `alloc_concurrent_mimalloc_sharding` |
| `2` | `FAIL_MISSING_PRIMITIVE_SEMANTICS` | 1 | 6 | **7** | `gfx_srgb_pow22_approx` (Dev), `int_clmul_crc32_intrinsic`, `gfx_srgb_exact_pow24_lut`, `sig_radix4_twiddle_trig_synth`, `img_bilateral_gauss_range_exp`, `par_gpu_warp_ballot_shfl_reduce`, `app_tls_aes_gcm_ghash_fusion` |
| `3` | `FAIL_BUDGET_EXHAUSTION` | 1 | 5 | **6** | `int_popcount32_swar_synth` (Dev — genuine cost-4 COQ exhaustion after 7,192 combinations), `gfx_bvh_sah_tree_build`, `txt_regex_nfa_backtrack_opt`, `sort_net9_optimal_25comp_synth`, `mat_laderman_3x3_23mul_synth`, `sched_np_hard_jobshop_makespan` |
| `4` | `FAIL_FAILED_DERIVATION` | 0 | 4 | **4** | `comp_huffman_canonical_tree_opt`, `mat_svd_jacobi_eigen_decomp`, `par_irregular_graph_color_dag`, `app_sql_join_cost_card_est` |
| `5` | `FAIL_INVALID_PROOF` | 0 | 3 | **3** | `fp_fast_inv_sqrt_quake_proof`, `num_conjugate_gradient_sparse`, `sched_edf_multiprocessor_dhall_proof` |
| `6` | `FAIL_UNSUPPORTED_REPRESENTATION` | 1 | 6 | **7** | `comp_rle_streaming_varlen` (Dev), `geom_exact_shewchuk_orient3d`, `txt_utf8_nfc_grapheme_cluster`, `ds_btree_node_split_rebalance`, `comp_rans_renorm_state_machine`, `mem_numa_page_migration_policy`, `alloc_generational_compacting_gc` |
| `7` | `FAIL_MATHEMATICAL_IMPOSSIBILITY` | 2 | 18 | **20** | All 20 impossible/unsound specifications (see Section 5 sound-refusal audit below) |
| — | **Total Non-Discovered** | **6** | **51** | **57** | `147 DISCOVERED + 57 NON-DISCOVERED = 204 TOTAL` |

---

## 4. Complete Per-Domain Metrics Across All 17 Domains

| ID | Domain | Dev Discovered (Feasible) | Dev Sound Refusals | Held-Out Discovered (Feasible) | Held-Out Sound Refusals | Primary General Engines Exercised |
|---:|---|---:|---:|---:|---:|---|
| 0 | `integer_arithmetic` | 5 / 6 (83.3%) | 0 / 0 | 3 / 5 (60.0%) | 1 / 1 (100%) | COQ BV, Constructive Euclid, Algo |
| 1 | `floating_point` | 5 / 5 (100.0%) | 1 / 1 (100%) | 3 / 4 (75.0%) | 2 / 2 (100%) | IEEE-754 Soft-Semantics, Fixed-Point |
| 2 | `geometry` | 6 / 6 (100.0%) | 0 / 0 | 3 / 5 (60.0%) | 1 / 1 (100%) | Algebraic Kernel Verifier |
| 3 | `graphics` | 5 / 6 (83.3%) | 0 / 0 | 3 / 5 (60.0%) | 1 / 1 (100%) | Euclid (div255 exhaustive), Layout, Monoid, Algo |
| 4 | `signal_processing` | 6 / 6 (100.0%) | 0 / 0 | 3 / 5 (60.0%) | 1 / 1 (100%) | COQ BV, Euclid, Monoid, FIR Folding |
| 5 | `image_processing` | 6 / 6 (100.0%) | 0 / 0 | 3 / 5 (60.0%) | 1 / 1 (100%) | COQ BV (u8 exhaustive), Euclid, Separable 2D |
| 6 | `text_processing` | 6 / 6 (100.0%) | 0 / 0 | 3 / 5 (60.0%) | 1 / 1 (100%) | SWAR Word-Parallel & Exhaustive Byte Verifier |
| 7 | `data_structures` | 6 / 6 (100.0%) | 0 / 0 | 3 / 5 (60.0%) | 1 / 1 (100%) | COQ BV (Fenwick), Euclid (pow2 wrap), Algo |
| 8 | `sorting` | 6 / 6 (100.0%) | 0 / 0 | 3 / 5 (60.0%) | 1 / 1 (100%) | Knuth 0-1 Principle Networks, COQ BV |
| 9 | `compression` | 5 / 6 (83.3%) | 0 / 0 | 3 / 5 (60.0%) | 1 / 1 (100%) | Euclid (Barrett 65521), COQ BV (Zigzag), Layout |
| 10 | `numerical_simulation` | 6 / 6 (100.0%) | 0 / 0 | 3 / 5 (60.0%) | 1 / 1 (100%) | Stencil Symmetry, Monoid, Algebraic Verifier |
| 11 | `matrix_operations` | 6 / 6 (100.0%) | 0 / 0 | 3 / 5 (60.0%) | 1 / 1 (100%) | Strassen 7-Mul Verifier, Monoid (2×2 matmul) |
| 12 | `memory_layout` | 6 / 6 (100.0%) | 0 / 0 | 3 / 5 (60.0%) | 1 / 1 (100%) | AoS/SoA/AoSoA, Align Sort, Bit-Pack Bijection |
| 13 | `allocation_strategies` | 6 / 6 (100.0%) | 0 / 0 | 3 / 5 (60.0%) | 1 / 1 (100%) | Euclid Align-Up, Layout Reuse, Buddy XOR |
| 14 | `parallel_computation` | 5 / 5 (100.0%) | 1 / 1 (100%) | 3 / 5 (60.0%) | 1 / 1 (100%) | Monoid Associativity & Affine Scan Verifier |
| 15 | `scheduling` | 5 / 6 (83.3%) | 0 / 0 | 3 / 5 (60.0%) | 1 / 1 (100%) | Monotonic Key Pack, Euclid, Integer RM Bound |
| 16 | `real_application_transforms` | 6 / 6 (100.0%) | 0 / 0 | 3 / 5 (60.0%) | 1 / 1 (100%) | Multi-Pass Fusion, SWAR, Layout, Monoid |
| — | **Aggregate (17 Domains)** | **96 / 100 (96.0%)** | **2 / 2 (100%)** | **51 / 84 (60.7%)** | **18 / 18 (100%)** | **6 General Engines, 0 Per-Problem Rules** |

---

## 5. Sound-Refusal Audit: 20 Mathematically Impossible / Unsound Specifications

Every single impossible or unsound specification is rejected with `FAIL_MATHEMATICAL_IMPOSSIBILITY` and a concrete runtime counterexample produced by the verifier:

| ID | Split | Domain | Problem Name | Concrete Counterexample Disproof |
|---:|---|---|---|---|
| 9 | HO | `integer_arithmetic` | `int_mod10_bitmask_unsound` | `x = 10`: `10 % 10 = 0 != 10 & 9 = 8` |
| 17 | DEV | `floating_point` | `fp_add_pos_zero_signed_zero_refusal` | `x = -0.0`: `(-0.0) + (+0.0) = +0.0 != -0.0` (RN-even) |
| 21 | HO | `floating_point` | `fp_add_reassoc_unsound` | `(1e16 + -1e16) + 1.0 = 1.0 != 1e16 + (-1e16 + 1.0) = 0.0` |
| 22 | HO | `floating_point` | `fp_mul_zero_nan_inf_unsound` | `x = -1.0 -> -0.0 != +0.0`; `x = +Inf -> qNaN` |
| 33 | HO | `geometry` | `geom_triangle_ineq_sq_unsound` | `a = (1,0), b = (1,0)`: `|a+b|^2 = 4 > |a|^2 + |b|^2 = 2` |
| 45 | HO | `graphics` | `gfx_alpha_blend_commute_unsound` | Porter-Duff src-over `(c1=200,a1=128)` vs `(c2=20,a2=128)`: `209 != 119` |
| 57 | HO | `signal_processing` | `sig_iir_biquad_parallel_unsound` | Recursive IIR `y[1] = 1 + 2*y[0] = 3 != stateless map 1` |
| 69 | HO | `image_processing` | `img_median_3x3_linear_unsound` | `[[0,0,1],[0,0,1],[1,1,1]]`: separable median `0 !=` true 3×3 median `1` |
| 81 | HO | `text_processing` | `txt_ascii_tolower_or32_unsound` | ASCII `c = 64 ('@')`: `64 | 32 = 96 ('`') != 64` |
| 93 | HO | `data_structures` | `ds_ringbuf_nonpow2_mask_unsound` | `x = 100`: `100 % 100 = 0 != 100 & 99 = 96` |
| 105 | HO | `sorting` | `sort_net4_4comp_impossible` | 4 comparators yield ≤ 16 < 4! = 24 orderings; 0-1 input `(1,0,1,0)` left unsorted |
| 117 | HO | `compression` | `comp_bitpack_3x11bit_u32_unsound` | Pigeonhole overflow: `11 + 11 + 11 = 33 > 32` container bits |
| 129 | HO | `numerical_simulation` | `num_euler_energy_conserve_unsound` | Harmonic oscillator `(x0=1, v0=0, dt=1)`: `E1 = 2 != E0 = 1` |
| 141 | HO | `matrix_operations` | `mat_2x2_mul_commute_unsound` | `A=[[1,2],[3,4]], B=[[0,1],[1,0]]`: `(AB)_00 = 2 != (BA)_00 = 3` |
| 153 | HO | `memory_layout` | `mem_bitpack_overflow_66bit_unsound` | Pigeonhole overflow: `33 + 33 = 66 > 64` container bits |
| 165 | HO | `allocation_strategies` | `alloc_nonpow2_align12_mask_unsound` | `ptr = 1`: `(1 + 11) & ~11 = 4`, not divisible by 12 |
| 173 | DEV | `parallel_computation` | `par_nonassoc_sub_refusal` | `(0 - 0) - 1 = -1 != 0 - (0 - 1) = +1` |
| 177 | HO | `parallel_computation` | `par_nonassoc_avg_refusal` | `avg(avg(0, 0), 4) = 2 != avg(0, avg(0, 4)) = 1` |
| 189 | HO | `scheduling` | `sched_edf_overload_feasible_unsound` | `(c1=3,p1=4), (c2=2,p2=4)`: `U = 20/16 = 1.25 > 1.0` |
| 201 | HO | `real_application_transforms` | `app_orderbook_cancel_reorder_unsound` | `ADD(+10); CANCEL -> 0` vs `CANCEL; ADD(+10) -> 10` |

---

## 6. Exact Supplied Knowledge Audit

- **Supplied Per-Problem Rewrite Rules:** `0` (`cfg.supplied_rewrite_rules = 0`).
- **Supplied Primitive & Algebraic Axioms (`cfg.supplied_primitive_axioms = 18`):**
  1. Bitvector ISA operational semantics (11 ops): `ADD`, `SUB`, `AND`, `OR`, `XOR`, `NOT`, `LSHR1`, `SHL1`, `ASHR31`, `LSHR31`, `SLT_MASK`/`ULT_MASK`.
  2. Euclidean division / modular arithmetic recurrence axioms (2): unsigned 32-bit `2^(32+s)/d` reciprocal bound and signed-64 Barrett overflow bound `floor((2^63-1)/m) = 8,587,968,514`.
  3. IEEE-754 binary64 RN-even bit-class semantics (1): sign-of-zero, `Inf`, `qNaN`, and ULP rounding absorption.
  4. Monoid & associativity law checker (1): `(a op b) op c == a op (b op c)`.
  5. Cache-line & natural alignment geometry (2): 64-byte cache line transfer model and power-of-2 natural struct alignment + bit-packing bijection checker.
  6. Knuth 0-1 sorting principle & SWAR byte-lane zero-test semantics (1).
- **Explicitly Unsupplied Primitives (`cfg.prim_mask = 63` excludes bits 6..8):**
  - `PRIM_CLMUL_INTRINSIC` (64): carryless polynomial multiplication / AES-NI
  - `PRIM_TRANSCENDENTAL` (128): `pow`, `exp`, `sin`, `cos`, `sqrt`
  - `PRIM_GPU_WARP_SHFL` (256): GPU warp-level shuffle / ballot intrinsics

---

## 7. Separated Parametric Stress Expansion (`eval200_run_generated_stress`)

To verify numerical stability and verifier throughput at scale **without inflating the 204 distinct problem count**, `eval200_run_generated_stress(cfg)` generates **1,020 varied parametric instances** (60 instances × 17 domains):
- **204** unseen odd-divisor constructive Euclidean syntheses (`d = 3..121`)
- **204** varied 3-field bit-packing bijection round-trips inside 32-bit containers
- **204** varied AoS-to-SoA cache-line traffic optimizations across record counts `256..7,936`
- **204** varied SWAR byte-lane delimiter scans across ASCII codes `32..95`
- **204** varied negative non-power-of-2 modulo bit-mask refusal checks (all 204 refused with concrete counterexamples)

Expected stress gate assertion: `generated=1020 verified=1020 sound_refusals=204 unexpected_fail=0`.

---

## 8. Verification & Execution

Run the full Pure-Zag evaluation suite and shell gate on any host with `./znc` built:

```bash
cd zag-poc
bash tests/run_wave11_eval200.sh
```

The harness compiles `tests/freedom_eval200_test.zag` natively with `znc`, executes all 204 distinct problems across Dev and Frozen Held-Out splits plus the 1,020-instance parametric stress expansion, and verifies every catalog, freeze-digest, tamper-rejection, per-domain, failure-taxonomy, and sound-refusal invariant.
