# Wave 11 (Section 2) — Unbiased Discovery Experiment Audit & 7-Category Typed Failure Taxonomy

**Project:** Sylorlabs / Zag Programming Language (`zag-poc`, branch `gemini/zag-waves-1-to-8`)  
**Baseline Audited:** Commit `0a66dddf` (`zag-poc/selfhost/freedom_ablation_discover.zag`, `zag-poc/tests/freedom_ablation_test.zag`, `zag-poc/tests/run_wave10_ablation.sh`)  
**Scope:** Elimination of ALL predetermined task-specific `if (level <= ...) return NOT_DISCOVERED` shortcuts across all 20 discovery tasks, unbiased re-evaluation via the general level-configured discovery engine, and implementation of the exact 7-category typed failure taxonomy on `FadProblemOutcome`.

---

## 1. Methodological Flaw Identified & Corrected

An independent review of Wave 10A v2 (`selfhost/freedom_ablation_discover.zag` at commit `0a66dddf`) identified a critical experimental-design flaw:

> At line 2274, `fad_derive_const_mul_65521` explicitly returned `NOT_DISCOVERED` whenever `level <= 1` without invoking any general discovery mechanism!

A complete line-by-line audit of all 20 discovery tasks revealed **7 tasks with predetermined level-gated short-circuits** (`if (level <= ...) return NOT_DISCOVERED`) plus **1 subtle lemma-gating bias & Depth-3 unary asymmetry** on `gray_decode_4bit`:

| Shortcut Location (Baseline `0a66dddf`) | Affected Task(s) | Predetermined Flaw in Wave 10A v2 | Wave 11 Unbiased Correction |
| :--- | :--- | :--- | :--- |
| Line 636 (`fad_derive_udiv32`) | Tasks 0, 1, 2 (`divmod_d7`, `divmod_d13`, `divmod_d37`) & Task 3 (`divmod_d65521`) | `if (level <= 0) return NOT_DISCOVERED` immediately with `raw_combos = 0` | Removed shortcut. When `manifest.has_mul_euclid_axioms == 0` (L0), passes `x / d` directly into general COQ configured ONLY by Level 0 primitives (`raw_combos = 1,158`). Proven unbiased: `d = 2` at L0 genuinely derives `a >> 1`! |
| Line 823 (`fad_adler32_with_lemma`) | Task 3 (`adler32_mod65521_barrett`) | `if (level <= 0) return NOT_DISCOVERED` immediately with `raw_combos = 0` | Removed shortcut. When `mod_65521` lemma is absent or `has_mul_euclid_axioms == 0`, invokes general COQ on `x % 65521` (`raw_combos = 1,158`). |
| Line 2095 (`fad_discover_representation`) | Task 9 (`repr_layout_pack`) | `if (level <= 0) return NOT_DISCOVERED` immediately with `raw_combos = 0` | Removed shortcut. When `has_microarch_layout_cost == 0`, invokes general scalar COQ on inner field-packing `(a & 15) | ((b & 63) << 4)` (`raw_combos = 5,188`), then classifies multi-record cache layout as `FAIL_UNSUPPORTED_REPRESENTATION`. |
| Line 2274 (`fad_derive_const_mul_65521`) | Task 10 (`const_mul_65521`) | `if (level <= 1) return NOT_DISCOVERED` immediately — never attempted general search at L1 or L0! | Removed shortcut. When `has_structural_skeletons == 0`, invokes general shift-add-sub COQ (`fad_coq_discover_const_mul`) over Level 1's pure ISA shifts `x << 1..31` + `{+, -}` (ZERO NAF/factoring!). **L1 AUTONOMOUSLY DISCOVERS `x - ((x << 4) - (x << 16))`!** At L0, invokes general L0 COQ (`raw_combos = 1,158`; succeeds on `x * 3` as `(x+x)+x`, genuinely exhausts depth-3 budget on `x * 65521`). |
| Line 2450 (`fad_derive_affine_monoid`) | Task 19 (`affine_monoid_compose`) | `if (level <= 1) return NOT_DISCOVERED` immediately — never attempted general search at L1 or L0! | Removed shortcut. When `has_structural_skeletons == 0`, invokes general 5-variable COQ (`fad_coq_discover_affine_monoid`) over `{a1, b1, a2, b2, x}` using `{+, -, *}` at L1 (ZERO affine skeleton!) and `{+, -, &, |, ^}` at L0. **L1 AUTONOMOUSLY DISCOVERS `((a1 * a2) * x) + ((b1 * a2) + b2)`!** At L0, genuinely runs 2,110 raw combos (`1,356` quotient nodes) -> `FAIL_MISSING_PRIMITIVE_SEMANTICS`. |
| Lines 2730–2735 (`fad_run_ablation`) & Line 1900 (`fad_coq_discover_ext`) | Task 12 (`gray_decode_4bit`) | Arbitrarily disabled `use_promoted_gray_encode` at L0 even though L0 already discovered & promoted `gray_encode` in Task 11, AND Depth 3 omitted unary ops (`un_ops`). | Gave ALL levels uniform access to promoted lemmas in `bank` (`use_promoted_gray_encode = 1`, `use_lshr2 = manifest.has_multi_bit_shifts`) and made Depth 3 symmetric (checking both unary `uop(d2)` and binary `d2 bop d0/1`). **L0 AUTONOMOUSLY DISCOVERS `G(G(G(g)))` (`(I+S)^3 = G^-1` on 4-bit words, exhaustive 16/16, ZERO `>> 2`)!** |

**Static & Dynamic Enforcement:**
- Static check in `tests/run_wave10_ablation.sh` verifies ZERO occurrences of `if (level <= ...)` anywhere in `selfhost/freedom_ablation_discover.zag`. The only `if (level ...)` statements in the entire 3,840-line module are the 3 capability-manifest selectors inside `fad_describe_ablation_level(level)`.
- Dynamic check in `tests/freedom_ablation_test.zag` asserts `task_attempted_mask == 1048575` (`(1 << 20) - 1`, all 20/20 tasks genuinely executed) at **every** ablation level `3, 2, 1, 0`.

---

## 2. Exact Before vs. After Ablation Curve (20 Held-Out Problems)

Removing the predetermined shortcuts revealed **three genuine autonomous discoveries** that Wave 10A v2 had artificially suppressed:
1. **`const_mul_65521` at Level 1**: General shift-add-sub COQ over `{x << 1..31, +, -}` derives `x - ((x << 4) - (x << 16))` (`depth = 3`, `cost = 4 < 12`, 1,551 raw combos, 1,430 quotient nodes, 64/64 verified 64-bit inputs, zero NAF template).
2. **`affine_monoid_compose` at Level 1**: General 5-variable COQ over `{a1, b1, a2, b2, x}` and `{+, -, *}` with loop-invariant cost hoisting derives `((a1 * a2) * x) + ((b1 * a2) + b2)` (`depth = 3`, `cost = 4 < 8`, 1,100 raw combos, 621 quotient nodes, 256/256 verified 64-bit 5-tuples, zero affine-monoid skeleton).
3. **`gray_decode_4bit` at Level 0**: Symmetric Depth-3 COQ with uniform Level-0 lemma bank access derives `gray_encode(gray_encode(gray_encode(g)))` (`depth = 3`, `cost = 6 < 12`, 1,158 raw combos, 312 quotient nodes, 16/16 exhaustive 4-bit proof, zero `>> 2`).

| Ablation Level | Wave 10A v2 (Biased) | Wave 11 (Unbiased) | Delta | `attempted_mask` | `supplied_rules` | `lemma_reuses` | Quotient Pruning | `unsound_rejected` |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **Level 3 (Full)** | 20 / 20 (0 failed) | **20 / 20** (0 failed) | 0 | `1048575` (20/20) | `>= 1` *(control)* | 3 | **63%** | 2 (`deployed=0`) |
| **Level 2 (No Rewrite Table)** | 20 / 20 (0 failed) | **20 / 20** (0 failed) | 0 | `1048575` (20/20) | **0** | 3 | **63%** | 2 (`deployed=0`) |
| **Level 1 (Pure Operator Grammar)** | 16 / 20 (4 failed) | **18 / 20** (2 genuine failed) | **+2 derived** | `1048575` (20/20) | **0** | 3 | **61%** | 2 (`deployed=0`) |
| **Level 0 (Minimal Axioms Only)** | 10 / 20 (10 failed) | **11 / 20** (9 genuine failed) | **+1 derived** | `1048575` (20/20) | **0** | 2 | **63%** | 2 (`deployed=0`) |

Strict monotonicity remains preserved and verified: `20 >= 20 > 18 > 11`.

---

## 3. Complete 20-Task Before vs. After Audit Table

| # | Task Name | Family | Wave 10A v2 (L3 / L2 / L1 / L0) | Wave 11 Unbiased (L3 / L2 / L1 / L0) | L1 Outcome & Failure Reason | L0 Outcome & Failure Reason |
| :---: | :--- | :--- | :---: | :---: | :--- | :--- |
| 0 | `divmod_d7` | Div/Mod | D / D / D / *shortcut* | D / D / D / **F** | `DERIVED` (`FAIL_NONE`) | `NOT_DISCOVERED` (`FAIL_MISSING_PRIMITIVE_SEMANTICS`, COQ ran 1,158 combos) |
| 1 | `divmod_d13` | Div/Mod | D / D / D / *shortcut* | D / D / D / **F** | `DERIVED` (`FAIL_NONE`) | `NOT_DISCOVERED` (`FAIL_MISSING_PRIMITIVE_SEMANTICS`, COQ ran 1,158 combos) |
| 2 | `divmod_d37` | Div/Mod | D / D / D / *shortcut* | D / D / D / **F** | `DERIVED` (`FAIL_NONE`) | `NOT_DISCOVERED` (`FAIL_MISSING_PRIMITIVE_SEMANTICS`, COQ ran 1,158 combos) |
| 3 | `adler32_mod65521_barrett` | Div/Mod + Reuse #2 | D / D / D / *shortcut* | D / D / D / **F** | `DERIVED` (`FAIL_NONE`, safe max `8587968514`) | `NOT_DISCOVERED` (`FAIL_MISSING_PRIMITIVE_SEMANTICS`, COQ ran 1,158 combos) |
| 4 | `clear_lsb_to_is_pow2` | LSB + Reuse #1 | D / D / D / D | D / D / D / D | `DERIVED` (`FAIL_NONE`) | `DERIVED` (`FAIL_NONE`, reuses `clear_lsb`) |
| 5 | `isolate_lsb_u32` | LSB Algebra | D / D / D / D | D / D / D / D | `DERIVED` (`FAIL_NONE`) | `DERIVED` (`FAIL_NONE`) |
| 6 | `smear_lsb_u32` | LSB Algebra | D / D / D / D | D / D / D / D | `DERIVED` (`FAIL_NONE`) | `DERIVED` (`FAIL_NONE`) |
| 7 | `sat_add_u8` | Branchless | D / D / D / D | D / D / D / D | `DERIVED` (`FAIL_NONE`, 65,536 exhaustive) | `DERIVED` (`FAIL_NONE`, 65,536 exhaustive) |
| 8 | `min_i32_branchless` | Branchless | D / D / D / D | D / D / D / D | `DERIVED` (`FAIL_NONE`) | `DERIVED` (`FAIL_NONE`) |
| 9 | `repr_layout_pack` | Representation | D / D / D / *shortcut* | D / D / D / **F** | `DERIVED` (`FAIL_NONE`) | `NOT_DISCOVERED` (`FAIL_UNSUPPORTED_REPRESENTATION`, scalar COQ ran 5,188 combos) |
| 10 | `const_mul_65521` | Const Mul | D / D / *shortcut* / *shortcut* | D / D / **D** / **F** | **`DERIVED`** (`FAIL_NONE` — general shift-add-sub COQ, 1,551 combos!) | `NOT_DISCOVERED` (`FAIL_BUDGET_EXHAUSTION`, L0 COQ ran 1,158 combos) |
| 11 | `gray_encode_u32` | Family A: Gray | D / D / D / D | D / D / D / D | `DERIVED` (`FAIL_NONE`, promotes `gray_encode`) | `DERIVED` (`FAIL_NONE`, promotes `gray_encode`) |
| 12 | `gray_decode_4bit` | Family A: Gray | D / D / D / *lemma-gated* | D / D / D / **D** | `DERIVED` (`FAIL_NONE`, `G(g>>2)^G(g)`) | **`DERIVED`** (`FAIL_NONE` — `G(G(G(g)))` via L0 `gray_encode` lemma, 16/16!) |
| 13 | `gf2_crc4_step` | Family A: GF(2) | D / D / F / F | D / D / **F** / **F** | `NOT_DISCOVERED` (`FAIL_BUDGET_EXHAUSTION`, COQ ran 2,019 combos) | `NOT_DISCOVERED` (`FAIL_BUDGET_EXHAUSTION`, COQ ran 997 combos) |
| 14 | `sat_sub_u8` | Family B: Sat | D / D / D / D | D / D / D / D | `DERIVED` (`FAIL_NONE`, 65,536 exhaustive) | `DERIVED` (`FAIL_NONE`, 65,536 exhaustive) |
| 15 | `branchless_abs_i32` | Family B: Branchless | D / D / D / D | D / D / D / D | `DERIVED` (`FAIL_NONE`) | `DERIVED` (`FAIL_NONE`) |
| 16 | `signum_i32` | Family B: Branchless | D / D / D / D | D / D / D / D | `DERIVED` (`FAIL_NONE`) | `DERIVED` (`FAIL_NONE`) |
| 17 | `avg_floor_u32` | Family B: Avg | D / D / D / D | D / D / D / D | `DERIVED` (`FAIL_NONE`) | `DERIVED` (`FAIL_NONE`) |
| 18 | `morton_part1by1_4bit` | Family C: Morton | D / D / F / F | D / D / **F** / **F** | `NOT_DISCOVERED` (`FAIL_INSUFFICIENT_EXPRESSIVENESS`, COQ ran 2,019 combos) | `NOT_DISCOVERED` (`FAIL_INSUFFICIENT_EXPRESSIVENESS`, COQ ran 997 combos) |
| 19 | `affine_monoid_compose` | Family D: Monoid | D / D / *shortcut* / *shortcut* | D / D / **D** / **F** | **`DERIVED`** (`FAIL_NONE` — general 5-var COQ, 1,100 combos!) | `NOT_DISCOVERED` (`FAIL_MISSING_PRIMITIVE_SEMANTICS`, COQ ran 2,110 combos) |

**Positive Non-Predetermination Controls (Verified in `freedom_ablation_test.zag`):**
- `fad_derive_udiv32(2, 0, "div_d2_l0")`: **DERIVED** at Level 0 via general COQ (`a >> 1`, cost 1 < 26), proving `fad_derive_udiv32` does NOT hardcode failure at Level 0.
- `fad_derive_const_mul(3, 0, "const_mul_3_l0")`: **DERIVED** at Level 0 via general COQ (`(a + a) + a`, cost 2 < 12), proving `fad_derive_const_mul` does NOT hardcode failure at Level 0.
- `gray_decode_4bit` at Level 0 WITHOUT promoted `gray_encode` lemma: honestly fails with `FAIL_BUDGET_EXHAUSTION`, proving lemma promotion was mathematically decisive for discovering `G^3`.

---

## 4. Exact 7-Category Typed Failure Taxonomy (`FadProblemOutcome`)

Defined in `selfhost/freedom_ablation_discover.zag` (`FadProblemOutcome.failure_reason: i32` + `fad_failure_reason_name(code: i32) []u8`), packed into `FadAblationSummary.task_fail_reason_packed` (60 bits = 20 x 3 bits) with per-category summary counters, and explicitly exercised across all 8 codes (`0..7`) in `test_7_category_failure_taxonomy()`:

| Code | Constant Name | Definition | Natural Occurrences Across 20 Tasks (L3 / L2 / L1 / L0) | Explicit Diagnostic / Negative-Control Test Case |
| :---: | :--- | :--- | :---: | :--- |
| **0** | `FAIL_NONE` | Discovery succeeded and passed independent proof verification (`discovered == 1`). | `20 / 20 / 18 / 11` | `cat0_const_mul_65521_l1` (general COQ at L1) |
| **1** | `FAIL_INSUFFICIENT_EXPRESSIVENESS` | Target function cannot be represented within the level's operator grammar/leaves or lacks required bit-scatter combinators. | `0 / 0 / 1 / 1` (`morton_part1by1_4bit` at L1 & L0) | `cat1_morton4_l1` |
| **2** | `FAIL_MISSING_PRIMITIVE_SEMANTICS` | Required primitive operator (`*`, Euclidean div/rem) is absent at this ablation level; general COQ ran over allowed ops and failed. | `0 / 0 / 0 / 5` (`divmod_d7`, `divmod_d13`, `divmod_d37`, `adler32_mod65521_barrett`, `affine_monoid_compose` at L0) | `cat2_divmod_d7_l0` |
| **3** | `FAIL_BUDGET_EXHAUSTION` | Target is expressible in principle within the level's algebra, but general bounded DAG search exhausted its depth-3/node budget without finding a candidate. | `0 / 0 / 1 / 2` (`gf2_crc4_step` at L1 & L0; `const_mul_65521` at L0) | `cat3_gf2_crc4_l1` |
| **4** | `FAIL_FAILED_DERIVATION` | General constructive/algebraic derivation terminated without producing a valid candidate. | `0 / 0 / 0 / 0` *(all 20 valid Euclidean divisors converge within `s <= 31`)* | `cat4_euclid_recurrence_trunc`: `fad_derive_udiv32_bounded(65521, 4, 1)` (terminates after 5 steps; `d=65521` requires `s=15`) |
| **5** | `FAIL_INVALID_PROOF` | Candidate passed observational sampling (16/16), but failed independent algebraic/exhaustive/boundary verification (overflow or soundness counterexample). | `0 / 0 / 0 / 0` *(verifier gate prevents unsound deployment)* | `cat5_invalid_proof_barrett_ov` (`x=8587968515`) & `cat5_invalid_proof_gray_a42` (`a=42`) via `fad_outcome_from_verify_gate` |
| **6** | `FAIL_UNSUPPORTED_REPRESENTATION` | Problem requires a multi-record memory layout or cache-line representation not expressible in the level's scalar IR. | `0 / 0 / 0 / 1` (`repr_layout_pack` at L0 after genuine scalar COQ attempt) | `cat6_repr_layout_l0` |
| **7** | `FAIL_MATHEMATICAL_IMPOSSIBILITY` | Proven mathematically impossible under the axioms/domain (negative controls). | `0 / 0 / 0 / 0` *(all 20 benchmark specs are realizable)* | `cat7_impossible_div_by_zero` (`d = 0` at L3) & `cat7_impossible_barrett_8587968515` (`8587968515 * 1073987640 > INT64_MAX`) |

---

## 5. Preserved Wave 10A v2 Scientific Invariants & Verification

All Wave 10A v2 soundness guarantees remain 100% intact and verified:
1. **Exact Barrett Signed-64 Safe Bound (`8587968514`)**: `BARRETT_M1000_SIGNED_SAFE_MAX = 8587968514` (`8587968514 * 1073987640 = 9223372036745166960 <= INT64_MAX`), exact quotient `131072` & remainder `2` at `8587968514`, explicit rejection (`-1`) and proven negative signed overflow at `8587968515`.
2. **Unsound Observational Sampling Rejection Gate (`ablation_verify_candidate_independent`)**: Rejects both 16/16 observational impostors (`unsound_sampled_rejected = 2`, `deployed = 0`) with concrete witnesses `x = 8587968515` and `a = 42`.
3. **Structured Level Self-Reporting (`FadLevelManifest` / `LEVEL_STRUCTURES`)**: Unchanged across Levels 3, 2, 1, 0.
4. **Pure Zag Syntax & Hygiene**: Explicit types on every `let`, zero `~` operators, zero `for` loops, zero `orelse`, 100% paired `make[...]`/`free[...]` and `fad_coq_new`/`fad_coq_free` and `fad_lemma_bank_new`/`fad_lemma_bank_free`, strictly top-down function definitions (zero forward calls), and zero `.py`/`.c`/`.cpp`/`.rs`/`.js`/`.h` files inside `zag-poc/`.
5. **Shell & Hardware Benchmark Harness**: `tests/run_wave10_ablation.sh` passes `bash -n` and `--bench-cpp-only` with bit-exact checksum parity (`CHECKSUM_A=327682653688 CHECKSUM_B=2492446171` at `N = 10,000,000`).
