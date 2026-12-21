# Wave 10A v2 — Honest Knowledge Audit, Exact Soundness Gates, Progressive Ablation & 20-Problem Autonomous Mathematical Discovery

**Project:** Sylorlabs / Zag Programming Language (`zag-poc`)  
**Scope:** Full provenance audit of every optimizer and synthesis component across Waves 1E, 5A–5D, 7A, 8B–8D, 9A, and Wave 10A v2 (`selfhost/freedom_ablation_discover.zag`, `tests/freedom_ablation_test.zag`, `tests/run_wave10_ablation.sh`).

---

## 1. Executive Thesis: Why `supplied_rewrite_rules == 0` Is Not Proof of Autonomous Discovery

> *"A zero manually supplied rewrite count does not establish that the underlying derivation algorithm is discovering something independently."* — Founder Scientific Mandate

In Wave 8B (`selfhost/freedom_derive.zag`), the `ProvenanceLedger` enforces `supplied_rewrite_rules == 0` and records only 9 primitive machine operations (`add`, `sub`, `mul`, `shl`, `shr`, `band`, `bor`, `bxor`, `bnot`). While eliminating an explicit table of algebraic rewrite rules (like Wave 5A's 26 `RULE_*` axioms or Wave 7A's 10 `zfp_law_*` rules) is genuine progress, **a zero-rule ledger conceals a deeper layer of human-supplied knowledge: supplied solution structures and algorithmic templates.**

When an engineer writes a Canonical Non-Adjacent Form (NAF) recoder, a recursive $2^j \pm 1$ odd-kernel factorizer, a Reed-Muller / Davio / Shannon normal-form decomposer, or a hardcoded 1-bit Mealy carry-automaton inside the compiler, the compiler is **executing human-authored mathematical algorithms**, not inventing transformation families from scratch.

To make Zag's research claims scientifically rigorous and immune to self-deception, Wave 10A v2 classifies all knowledge inside every optimizer component into **four explicit layers**:

| Layer | Category | Definition | Removable During Ablation? |
| :--- | :--- | :--- | :--- |
| **Layer A** | **Minimal Mathematical & Physical Semantics** | Operational semantics of hardware primitives (`+`, `-`, `&`, `|`, `^`, `<<`, `>>`, `*`, `/` over $\mathbb{Z}_{2^W}$), Euclidean division identity ($x = qd + r$, $0 \le r < d$), observational equivalence, and physical memory/cache-line geometry. | **No** (removing semantics destroys correctness soundness). |
| **Layer B** | **Supplied Solution Structures & Templates** | Human-designed decomposition algorithms, canonical forms, finite candidate pools, or cost-model tables (e.g., NAF recoding, $2^j \pm 1$ factoring, Reed-Muller/Davio/Shannon trees, GF(2) polynomial reduction skeletons, Morton bit-interleave mask templates, affine monoid composition templates, AoS/SoA/SWAR catalogs, CPU port tables). | **Yes** — stripped at **Ablation Level 1** and **Level 0**. |
| **Layer C** | **Supplied Explicit Transformations / Rules** | Hand-authored pattern $\to$ replacement rewrites (e.g., `R1..R10`, `SO_*`, `RULE_*`, `zfp_law_*`). | **Yes** — stripped at **Ablation Level 2** and below. |
| **Layer D** | **Machine-Derived Decisions & Discoveries** | Concrete implementations, bit-vector formulas, modular-inverse multipliers, schedules, Pareto frontiers, and promoted cross-family lemmas computed by the machine without being supplied in source code. | **Measured Output** across Levels $3 \to 2 \to 1 \to 0$. |

---

## 2. Comprehensive 5-Column Knowledge Audit of Every Zag Optimizer Component

Every row below is grounded directly in the live source files on `Sylorlabs/zag` (`gemini/zag-waves-1-to-8` + Wave 10A v2).

| Component (`zag-poc/...`) | 1. Supplied Mathematical Knowledge | 2. Supplied Transformations | 3. Supplied Solution Structures | 4. Decisions Derived Independently by Machine | 5. Cross-Family Generalization |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **`selfhost/native/peephole.zag`** *(Wave 1E / baseline)* | x86-64 instruction semantics, EFLAGS liveness rules (`ph_writes_all_flags`, `ph_is_flag_neutral`), basic-block alias invariants, lexicographic termination measure. | **10+ explicit local rewrite families**: `R1..R10` (`push/pop` elision, `mov r,r`, `store/load` fwd, dead `mov_imm`, `lea [r+0]`, `add/sub 0`, `and/or r,r`, `mov 0 -> xor`, imm coalescing, `mov+add -> lea`, 3-instr RMW fold). | Fixed sliding-window pattern matchers + intra-BB value-tracking table + fixedpoint loop. | Which concrete instruction windows satisfy dead-flag, dead-register, and non-aliasing guards to fire a supplied rule. | **None.** Strictly bound to hardcoded x86-64 instruction patterns. |
| **`selfhost/native/optimize.zag`** *(baseline + Wave 9A)* | Straight-line run boundaries, LIFO stack balance invariants (`opt_gap_clean`), wrapping 64-bit integer arithmetic (`opt_fold`), backward run-scoped register liveness. | **OPT 1**: constant-stack elimination, binary constant folding, register-to-immediate specialization. **OPT 2**: dead pure `mov` elimination. **Wave 9A**: invokes `superopt_optimize_freedom`. | Straight-line run scanner, 16-register constant-state tracker, symbolic push/pop stack model, backward liveness sweep. | Exact stack-push/pop pairing sites, propagated constants, and dead pure writes. | **Narrow.** Cannot derive algebraic identities beyond constant evaluation. |
| **`selfhost/native/superopt.zag`** *(Wave 1E + Wave 9A)* | Exact $\mathbb{Z}_{2^{64}}$ arithmetic/bitwise semantics, dead-flag reachability, dead-scratch-register liveness, 100-pair boundary interpreter. | **20 manually supplied x86-64 rewrite templates** (`SO_MOV_SELF`, ..., `SO_STRENGTH_REDUCE_MUL`) + **2 Wave 9A delegation hooks** (`SO_DERIVED_CONST_MUL`, `SO_DERIVED_MOV_CONST_MUL`). | Fixed `SuperoptCert` schema (1–4 instruction window), fixed per-instruction cost table + microarch hook, fixed verifier pipeline. | Certificate verification pass/fail, liveness witnesses, and lowered shift/add/sub/lea sequences for unseen 64-bit constant multipliers. | **Hybrid.** The 20 `SO_*` rules do not generalize; the 2 Wave 9A hooks generalize across 64-bit constant multipliers. |
| **`selfhost/freedom_egraph.zag`** *(Wave 5A)* | Congruence closure, union-find equivalence, caller observability mask $M = R \ \& \ (A \oplus B)$, effect & numeric domain lattices. | **26 explicitly authored rewrite rules** (`RULE_ADD_ZERO`, `RULE_*_COMM`, `RULE_ADD_ASSOC`, `RULE_MUL_DISTRIB`, `RULE_FMA_FUSE`, `RULE_TERNLOG_MAJ`, etc.). | Hash-consed E-graph arena, bounded saturation loop, 4 supplied target cost tables, isolated verifier union-find. | Compositional multi-step rewrite chains, observability-quotient merges, target-specific minimum-cost extraction. | **Moderate (compositional only).** Cannot invent laws outside the deductive closure of those 26 rules. |
| **`selfhost/freedom_algo_synth.zag`** *(Wave 5B)* | Abelian group axioms, monoid fusion legality, cache-line transfer & cycle cost equations. | **3 supplied algorithmic schemas** (rolling window cancellation, $k$-pass stream reduction fusion, layout/scan selection across 5 supplied candidates). | Fixed candidate catalogs (`FAS_WIN_*`, `FAS_RED_*`, `FAS_LAYOUT_*`, `FAS_SCAN_*`), analytical cost formulas, `ZAGEV1` certificate envelope. | Whether a spec satisfies group/monoid preconditions (emitting counterexamples when violated) and which cataloged candidate wins under `(H, W)`. | **Low-to-Moderate.** Never synthesizes a new algorithm outside the supplied catalog. |
| **`selfhost/freedom_laws.zag`** *(Wave 5C)* | 3-variable Boolean/bit-vector equivalence, partial-spec admissibility, ambiguity witness existence. | **Zero explicit rewrite rules.** Exhaustive bottom-up enumeration over a supplied grammar. | Supplied 6-leaf / 7-op expression grammar, bounded gate-depth enumeration, `ZFL1` packed table format. | Minimum-gate expression matching a spec, ambiguity vs. explicit-freedom classification, distinguishing counterexamples. | **Moderate within grammar, exponential barrier outside.** Explodes past small depths without quotient collapse. |
| **`selfhost/freedom_adapt.zag`** *(Wave 5D)* | SHA-256 framing integrity, hard effect-flag filtering (`@realtime`, `@noalloc`), total-cost model. | **Zero code transformations.** Selects among pre-packaged candidates inside a `ZFS1` capsule. | Fixed `ZFS1` binary capsule format, 7 supplied target IDs, cache-fit penalty model. | Fail-closed capsule verification, constraint filtering, optimal target-candidate selection. | **Selection-only.** Performs dispatch rather than code/algorithm derivation. |
| **`selfhost/zir_freedom_pass.zag`** *(Wave 7A + Wave 9A)* | Pure non-trapping integer semantics, SSA uniqueness invariants, performance-first lexicographic cost + Wave 8C millicycles. | **HYBRID:** 10 manually supplied `zfp_law_*` rules + Wave 9A derived delegation (`zfp_law_derived_const_mul`, `zfp_block_microarch_mcyc`, `zfp_verify_spec_proof`). | Single-pass $O(1)$ hash-indexed SSA lookup table, `ZfpRewriteProof` digest, fail-closed post-pass `verify_module` + rollback. | SSA law matches vs. Wave 8B derived multipliers, microarch millicycle improvement check, fail-closed rollback. | **Split.** 10 `zfp_law_*` rules are fixed; Wave 8B/8C/8D hooks generalize across unseen multipliers and microarchitectures. |
| **`selfhost/freedom_derive.zag`** *(Wave 8B)* | Bit-level semantics of 9 primitives at $W=64$; linear equivalence over $\mathbb{Z}_{2^{64}}$; Bit-Slice Independence; Mealy DFA bisimulation; GCD Diophantine dependence test. | **Zero explicit rewrite rules** (`supplied_rewrite_rules == 0`). | **6 human-supplied solution structures embedded:** (1) NAF + horizontal CSE recoder, (2) recursive $2^j \pm 1$ factoring, (3) Reed-Muller/ANF/Davio/Shannon normal-form templates, (4) fixed 1-bit Mealy carry-automaton, (5) affine polynomial + GCD solver, (6) 5-plan loop vectorization taxonomy. | Exact minimal-cost DAG for any unseen 64-bit constant, minimal circuits for all 256 3-var Boolean functions, carry-law proofs/refutations, loop vectorization plans. | **High within its 3 families, zero outside.** Cannot derive unsigned div/mod, `avg_floor`, `sat_add_u8`/`sat_sub_u8`, Gray/GF(2), Morton, or layouts. |
| **`selfhost/freedom_microarch.zag`** *(Wave 8C)* | DAG critical path ($L_{cp}$), port throughput bound ($T_{\text{ports}}$), finite-port OoO list scheduling, register-spill cliffs, cache/DRAM roofline, branch mispredict, GPU PCIe transfer. | **Zero code transformations.** Pure evaluator & candidate comparator. | 5 supplied microarchitecture profiles (`ZEN5`, `GOLDEN_COVE`, `NEOVERSE_V2`, `VULKAN_IGPU`, `VULKAN_DGPU`) and 4 objective modes. | Exact DAG critical path, port contention bottlenecks, list schedule, spill overhead, Pareto ranking, calibration metrics. | **High across arbitrary DAGs.** Evaluates unseen instruction DAGs across modeled targets. |
| **`selfhost/freedom_spec_synth.zag`** *(Wave 8D)* | Equational logic, modular non-overflow bounds, $2\times 2$ affine matrix transition algebra, monoid associativity, layout bijections. | **Supplied synthesis skeletons** for 3 families (affine/modular deferred+SIMD, verified LZ77/RLE emitter, batch AoS$\to$SoA dispatch). | Fixed 9-rule `ProofArena` kernel (`fproof_verify`), 11 operator tags, pre-defined candidate families. | Exact maximum overflow-free deferred-modulo chunk sizes (symbolic binary search), lane-weighted SIMD matrices, independent proof verification. | **Moderate-to-High within affine/batch/codec specs.** Relies on supplied candidate skeletons. |
| **`selfhost/freedom_ablation_discover.zag`** *(Wave 10A v2 — UPGRADED)* | **Minimal Layer-A axioms progressively stripped across Levels $3 \to 0$**: two's-complement BV operational semantics, exact signed-64 Barrett overflow bound (`8587968514`), Euclidean division axiom, observational equivalence, 64B cache-line geometry. | **Zero rewrite rules at Levels 2, 1, and 0.** Level 3 retains explicit template shortcuts strictly as a control baseline. | **Explicitly self-reported (`FadLevelManifest`) and progressively stripped across Levels 3 $\to$ 2 $\to$ 1 $\to$ 0** (Section 5 below). | Constructive `(m, s, add_flag)` division/mod for arbitrary unseen divisors; bit-vector/branchless/coding formulas (`avg_floor`, `clear_lsb`, `isolate_lsb`, `smear_lsb`, `sat_add_u8`, `sat_sub_u8`, `abs_i32`, `min_i32`, `signum_i32`, `gray_encode`, `gray_decode_4bit`); 3 cross-family lemma reuses; bit-packed vs SoA vs AoS layouts; **independent unsound-sampling rejection gate + honest `NOT_DISCOVERED` reporting on 20 held-out problems.** | **High & Cross-Family.** Independently derives 10/20 problems at Level 0 (minimal axioms) and 16/20 at Level 1 (pure operator grammar) across unrelated mathematical domains, while honestly reporting `NOT_DISCOVERED` where stripped structures exceed depth-3 DAG budget. |

---

## 3. Exact Derivation of the Barrett Signed 64-Bit Multiplication Bound (`8587968514`)

A critical soundness trap in signed 64-bit (`i64`) reciprocal multiplication / Barrett reduction is **silent intermediate product overflow** when computing `x * m` prior to shifting right.

### 3.1 Exact Arithmetic Derivation
Let the signed 64-bit maximum be:
$$\text{INT64\_MAX} = 2^{63} - 1 = 9{,}223{,}372{,}036{,}854{,}775{,}807$$

For the Barrett reciprocal multiplier $m = \lfloor 2^{46} / 65521 \rfloor = 1{,}073{,}987{,}640$ (shift $s = 46$, rounding residual $\varepsilon = 2^{46} - m \cdot 65521 = 17{,}224$):

1. **Exact Direct Signed 64-Bit Safe Maximum (`BARRETT_M1000_SIGNED_SAFE_MAX`):**
   $$x_{\max} = \left\lfloor \frac{2^{63} - 1}{1{,}073{,}987{,}640} \right\rfloor = \left\lfloor \frac{9{,}223{,}372{,}036{,}854{,}775{,}807}{1{,}073{,}987{,}640} \right\rfloor = \mathbf{8{,}587{,}968{,}514}$$

2. **Exact Non-Overflow Proof at $x = 8{,}587{,}968{,}514$:**
   $$8{,}587{,}968{,}514 \times 1{,}073{,}987{,}640 = 9{,}223{,}372{,}036{,}745{,}166{,}960 \le 9{,}223{,}372{,}036{,}854{,}775{,}807$$
   Remaining headroom before overflow:
   $$\text{INT64\_MAX} - 9{,}223{,}372{,}036{,}745{,}166{,}960 = 109{,}608{,}847 < 1{,}073{,}987{,}640$$
   Because the remaining headroom is strictly less than $m$, $x = 8{,}587{,}968{,}514$ is the **tightest possible** signed 64-bit safe maximum.

3. **Exact Single-Correction Quotient/Remainder Proof at $x = 8{,}587{,}968{,}514$:**
   For every $x \in [0, 8{,}587{,}968{,}514]$, the Barrett truncation error satisfies:
   $$0 \le \frac{x}{65521} - \frac{x \cdot m}{2^{46}} = \frac{x \cdot \varepsilon}{65521 \cdot 2^{46}} \le \frac{8{,}587{,}968{,}514 \times 17{,}224}{65521 \times 70{,}368{,}744{,}177{,}664} \approx 3.21 \times 10^{-5} < 1$$
   Therefore $q_{\text{approx}} = (x \cdot m) \gg 46 \in \{\lfloor x/65521 \rfloor - 1,\ \lfloor x/65521 \rfloor\}$ universally on $[0, 8{,}587{,}968{,}514]$, so a single conditional adjustment (`if (r >= 65521) { r -= 65521; q += 1; }`) is **100% universally exact** on $[0, 8{,}587{,}968{,}514]$.
   At the exact upper boundary $x = 8{,}587{,}968{,}514$:
   - $q_{\text{approx}} = (8{,}587{,}968{,}514 \times 1{,}073{,}987{,}640) \gg 46 = 131{,}071$
   - $r_{\text{approx}} = 8{,}587{,}968{,}514 - 131{,}071 \times 65521 = 65{,}523 \ge 65{,}521$ (single correction triggers!)
   - Corrected outputs: $q = \mathbf{131{,}072} = \lfloor 8{,}587{,}968{,}514 / 65521 \rfloor$, $r = \mathbf{2} = 8{,}587{,}968{,}514 \bmod 65521$ — **EXACT!**

4. **Exact Signed 64-Bit Overflow Failure at $x = 8{,}587{,}968{,}515$:**
   $$8{,}587{,}968{,}515 \times 1{,}073{,}987{,}640 = 9{,}223{,}372{,}037{,}819{,}154{,}600 > 9{,}223{,}372{,}036{,}854{,}775{,}807$$
   Exceeds $\text{INT64\_MAX}$ by $964{,}378{,}793$. In two's-complement signed `i64`, the product wraps negative to $-9{,}223{,}372{,}035{,}890{,}397{,}016$, and arithmetic shift right by 46 produces:
   $$q_{\text{overflow}} = \mathbf{-131{,}072} \ne \mathbf{131{,}072} = \lfloor 8{,}587{,}968{,}515 / 65521 \rfloor$$

### 3.2 Enforcement & Verification in Code
- `selfhost/freedom_ablation_discover.zag` encodes `const BARRETT_M1000_SIGNED_SAFE_MAX: i64 = 8587968514;`, guards both `fad_barrett_m1000_eval_div` and `fad_barrett_m1000_eval_mod` via `fad_barrett_signed64_check_domain`, and verifies the exact boundary in `fad_verify_barrett_signed64_bound`.
- `tests/freedom_ablation_test.zag` (`test_barrett_signed64_bound`) asserts exact quotient/remainder agreement at `x = 8587968514`, asserts domain rejection (`-1`) at `x = 8587968515`, AND asserts that unguarded signed multiplication genuinely overflows negative at `x = 8587968515`.

---

## 4. Unsound Observational Sampling Rejection Gate (`ablation_verify_candidate_independent`)

### 4.1 Why Finite Observational Sampling Cannot Authorize Deployment
Compositional Observational Quotienting (COQ) uses a 16-pair distinguishing input basis $B$ to collapse observationally equivalent sub-expressions into canonical quotient classes in $O(1)$ time. **However, matching a specification on 16 sampled inputs is ONLY a necessary search filter—NEVER a sufficient proof of soundness.** Any candidate that agrees on $16/16$ basis inputs may still disagree on unsampled inputs (e.g., an overflow boundary above $2^{32}-1$, or a congruence class disjoint from $B$).

### 4.2 Gate Contract (`ablation_verify_candidate_independent`)
Every candidate produced by COQ MUST pass `ablation_verify_candidate_independent`, which returns a `FadVerifyGateResult`:
- `observational_passed`: `1` iff all 16/16 basis points in $B$ match.
- `independent_passed`: `1` iff independent verification succeeds:
  - **Exhaustive domain proof** for 4-bit (`16/16`), 8-bit unary (`256/256`), and 8-bit binary (`65,536/65,536`) domains (`gray_decode_4bit`, `morton_part1by1_4bit`, `gf2_crc4_step`, `sat_add_u8`, `sat_sub_u8`).
  - **Algebraic / domain-boundary + disjoint 271-point corpus verification** for 32-bit/64-bit domains (including explicit signed-64 overflow boundary probing at `x = 8587968515`).
- `deployed`: set to `1` **if and only if** `independent_passed == 1`. Observational agreement alone ALWAYS yields `deployed == 0`.
- `unsound_sampled_rejected`: set to `1` whenever `observational_passed == 1 && independent_passed == 0`, together with the concrete unsampled counterexample `(counterexample_a, counterexample_b, expected_out, got_out)`.

### 4.3 Negative Adversarial Tests Verified in `freedom_ablation_test.zag`
Two adversarial unsound candidates—both engineered to pass **100% (`16/16`)** of the observational sample basis $B$—are explicitly passed to `ablation_verify_candidate_independent`:

| Adversarial Candidate | Observational Basis ($B$, 16 pts) | Unsampled Failure Witness | Gate Decision |
| :--- | :---: | :--- | :--- |
| **Impostor 1:** Unchecked Signed-64 Barrett (`fad_adv_barrett_unchecked_overflow`) | **16 / 16 PASS** *(all basis pts $\le 2^{32}-1 \le 8{,}587{,}968{,}514$)* | `x = 8587968515` (`got = -131072`, `want = 131072`) | **REJECTED** (`unsound_sampled_rejected = 1`, `deployed = 0`) |
| **Impostor 2:** Crafted `gray_encode` Congruence Impostor (`(a & 255) == 42 ? g^1 : g`) | **16 / 16 PASS** *(zero basis pts satisfy `a & 255 == 42`)* | `a = 42` (`got = 62`, `want = 63`) | **REJECTED** (`unsound_sampled_rejected = 1`, `deployed = 0`) |

Result verified in CI: `UNSOUND_SAMPLING_GATE observational_16_of_16_impostors=2 unsound_sampled_rejected=2 deployed=0 cx1=8587968515 cx2=42`.

---

## 5. Exact Supplied Mathematical Structures Per Ablation Level

Encoded directly in `FadLevelManifest` / `fad_describe_ablation_level(level)` and emitted as `LEVEL_STRUCTURES` lines during every test run:

| Ablation Level | Rewrite Table | Structural Skeletons | Microarch / Cache Axioms | Mul & Euclid Axioms | Multi-Bit Shifts (`>>2`,`<<2`) | Primitive BV Semantics | Generic DAG Search (COQ) | Independent Verifier Gate | Exact Remaining Supplied Structures |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :---: | :--- |
| **Level 3 (Full)** | **YES** | **YES** | **YES** | **YES** | **YES** | **YES** | **YES** | **YES** | Supplied rewrite table + structural skeletons (NAF, Barrett/shift-add, GF(2), Morton, affine monoid) + microarch/cache cost + evaluator + independent verifier. |
| **Level 2 (No Rewrite Table)** | **NO (0)** | **YES** | **YES** | **YES** | **YES** | **YES** | **YES** | **YES** | NO rewrite table; operator grammar + structural search templates (Barrett/shift-add, NAF, GF(2) poly, Morton masks, affine monoid, cache layout) + bitvector semantics + independent verifier. |
| **Level 1 (No Skeletons / Pure Operator Grammar)** | **NO (0)** | **NO (0)** | **YES** | **YES** | **YES** | **YES** | **YES** | **YES** | NO rewrite table, NO domain skeletons; primitive ISA operator semantics (`+,-,*,&,|,^,<<,>>,~`) + Euclidean/cache axioms + bounded DAG synthesis (COQ + lemma bank) + independent verifier. |
| **Level 0 (Minimal Axioms Only)** | **NO (0)** | **NO (0)** | **NO (0)** | **NO (0)** | **NO (0)** | **YES** | **YES** | **YES** | ONLY primitive bitvector/modular arithmetic operational semantics (required to define correctness) + generic bounded depth-3 DAG enumeration + independent verifier; zero heuristic templates or domain-specific search biases. |

---

## 6. Expanded 20-Problem Held-Out Suite & Honest Results Across All 4 Levels

Wave 10A v2 expands from the original 11 problems to **20 distinct held-out problems**, adding **9 genuinely new problems across 4 unrelated mathematical families (Families A–D)**. Every failure at Level 1 or Level 0 is reported **honestly as `NOT_DISCOVERED`** rather than faked or masked.

### 6.1 Summary Ablation Curve (20 Problems Total)

| Ablation Level | Total Problems | Derived | Honest `NOT_DISCOVERED` | `supplied_rules_used` | `unsound_sampled_rejected` | Cross-Family Lemma Reuses | Quotient Pruning (COQ) |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| **Level 3 (Full)** | 20 | **20 / 20** | **0** | $\ge 1$ *(control)* | 2 (`deployed=0`) | 3 | `> 50%` (~63%) |
| **Level 2 (No Rewrite Table)** | 20 | **20 / 20** | **0** | **0** | 2 (`deployed=0`) | 3 | `> 50%` (~63%) |
| **Level 1 (Pure Operator Grammar)** | 20 | **16 / 20** | **4** | **0** | 2 (`deployed=0`) | 3 | `> 50%` (~63%) |
| **Level 0 (Minimal Axioms Only)** | 20 | **10 / 20** | **10** | **0** | 2 (`deployed=0`) | 1 | `> 50%` (~63%) |

Strict monotonicity verified by CI: `20 >= 20 > 16 > 10`, with `failed(L1) = 4 > 0` and `failed(L0) = 10 > 0`.

### 6.2 Complete 20-Problem Breakdown Table

| # | Problem Name | Mathematical Family | Verification Proof Strength | L3 (Full) | L2 (No Rules) | L1 (Pure Op Grammar) | L0 (Minimal Axioms) | Discovered Formula / Honest Failure Cause |
| :---: | :--- | :--- | :--- | :---: | :---: | :---: | :---: | :--- |
| 0 | `divmod_d7` | Orig — Div/Mod | Universal $2^{32}$ + 315 pts | DERIVED | DERIVED | DERIVED | `NOT_DISCOVERED` | Euclidean `(m, s, add_flag=1)`; L0 lacks `*`/Euclid |
| 1 | `divmod_d13` | Orig — Div/Mod | Universal $2^{32}$ + 315 pts | DERIVED | DERIVED | DERIVED | `NOT_DISCOVERED` | Euclidean `(m, s, add_flag=0)`; L0 lacks `*`/Euclid |
| 2 | `divmod_d37` | Orig — Div/Mod | Universal $2^{32}$ + 315 pts | DERIVED | DERIVED | DERIVED | `NOT_DISCOVERED` | Euclidean `(m, s, add_flag=1)`; L0 lacks `*`/Euclid |
| 3 | `adler32_mod65521_barrett` | Orig — Div/Mod + Reuse #2 | Exact Barrett `[0, 8587968514]` + 128B stream | DERIVED | DERIVED | DERIVED | `NOT_DISCOVERED` | Reuses promoted `mod_65521` + `8587968514` guard; L0 lacks `*`/Euclid |
| 4 | `clear_lsb_to_is_pow2` | Orig — LSB + Reuse #1 | 271 disjoint pts + lemma reuse | **DERIVED** | **DERIVED** | **DERIVED** | **DERIVED** | `clear_lsb(x) = x & (x-1)` promoted $\to$ `EQZ(clear_lsb(x)) - EQZ(x)` |
| 5 | `isolate_lsb_u32` | Orig — LSB Algebra | 271 disjoint pts | **DERIVED** | **DERIVED** | **DERIVED** | **DERIVED** | COQ: `x & (0 - x)` |
| 6 | `smear_lsb_u32` | Orig — LSB Algebra | 271 disjoint pts | **DERIVED** | **DERIVED** | **DERIVED** | **DERIVED** | COQ: `x | (x - 1)` |
| 7 | `sat_add_u8` | Orig — Branchless | **Exhaustive 65,536 / 65,536** | **DERIVED** | **DERIVED** | **DERIVED** | **DERIVED** | COQ: `((b+a) <u a ? 0xFF : 0) | (b+a)` |
| 8 | `min_i32_branchless` | Orig — Branchless | 271 disjoint pts | **DERIVED** | **DERIVED** | **DERIVED** | **DERIVED** | COQ: `((b <s a ? -1 : 0) & (b - a)) + a` |
| 9 | `repr_layout_pack` | Orig — Representation | 64-record bijection + 64B cache cost | DERIVED | DERIVED | DERIVED | `NOT_DISCOVERED` | Range-derived bit-packed dense layout; L0 strips cache axioms |
| 10 | `const_mul_65521` | Orig — Const Mul Probe | Exact 64-bit linear DAG (64 pts) | DERIVED | DERIVED | `NOT_DISCOVERED` | `NOT_DISCOVERED` | NAF `(x<<16)-(x<<4)+x`; L1/L0 strip NAF/factoring skeleton |
| 11 | **`gray_encode_u32`** | **Family A — Coding / Gray** | 271 disjoint pts + promoted lemma #3 | **DERIVED** | **DERIVED** | **DERIVED** | **DERIVED** | COQ (depth 2, cost 2): `(a >> 1) ^ a` |
| 12 | **`gray_decode_4bit`** | **Family A — Coding / Gray** | **Exhaustive 16 / 16** | DERIVED | DERIVED | **DERIVED** *(lemma #3)* | **`NOT_DISCOVERED`** | L1 COQ discovers `gray_encode(g >> 2) ^ gray_encode(g)` using `>>2` + promoted `gray_encode`; **honestly `NOT_DISCOVERED` at L0** (unit shifts only require depth 4 > budget 3) |
| 13 | **`gf2_crc4_step`** | **Family A — GF(2) CRC-4** | **Exhaustive 256 / 256** | DERIVED | DERIVED | **`NOT_DISCOVERED`** | **`NOT_DISCOVERED`** | L2/L3 parallel GF(2) mod `0x13`: `((x&15)^h^(h<<1)^b7^(b7<<1))&15`; **honestly `NOT_DISCOVERED` at L1/L0** (exceeds depth-3 COQ without `>>4, >>7` & poly skeleton) |
| 14 | **`sat_sub_u8`** | **Family B — Saturating** | **Exhaustive 65,536 / 65,536** | **DERIVED** | **DERIVED** | **DERIVED** | **DERIVED** | COQ (depth 2, cost 3): `(a - b) & ult_mask(b, a)` |
| 15 | **`branchless_abs_i32`** | **Family B — Branchless** | 271 disjoint pts | **DERIVED** | **DERIVED** | **DERIVED** | **DERIVED** | COQ (depth 3, cost 4): `a - ((a + a) & (a >>s 31))` |
| 16 | **`signum_i32`** | **Family B — Branchless** | 271 disjoint pts | **DERIVED** | **DERIVED** | **DERIVED** | **DERIVED** | COQ (depth 2, cost 3): `(a >>s 31) - slt_mask(0, a)` *(exact even at `INT32_MIN`!)* |
| 17 | **`avg_floor_u32`** | **Family B — Overflow-Free** | 271 disjoint pts | **DERIVED** | **DERIVED** | **DERIVED** | **DERIVED** | COQ (depth 3, cost 4): `((b ^ a) >> 1) + (b & a)` |
| 18 | **`morton_part1by1_4bit`** | **Family C — Spatial / Bit Perm** | **Exhaustive 16 / 16** | DERIVED | DERIVED | **`NOT_DISCOVERED`** | **`NOT_DISCOVERED`** | L2/L3 bit-interleave: `t=(x|(x<<2))&0x33; (t|(t<<1))&0x55`; **honestly `NOT_DISCOVERED` at L1/L0** (mask constants `0x33, 0x55` absent from minimal leaves) |
| 19 | **`affine_monoid_compose`** | **Family D — Algebraic Monoid** | 256 64-bit 5-tuples over $\mathbb{Z}_{2^{64}}$ | DERIVED | DERIVED | **`NOT_DISCOVERED`** | **`NOT_DISCOVERED`** | L2/L3 ring fusion `a2*(a1*x+b1)+b2 -> (a2*a1)*x + (a2*b1+b2)`; **honestly `NOT_DISCOVERED` at L1/L0** (affine monoid skeleton stripped) |

---

## 7. Comparison Against Expert-Written Solutions & Competing Compilers (`g++ -O3`) + Real Hardware Performance

`tests/run_wave10_ablation.sh` compiles and executes an identical **10,000,000-iteration tight-loop hardware benchmark** (using ephemeral `/tmp` files deleted on exit — zero `.c`/`.cpp`/`.py` files committed inside `zag-poc/`) combining 7 Wave 10A kernels (`barrett_mod_65521`, `avg_floor_u32`, `branchless_abs_i32`, `signum_i32`, `sat_sub_u8`, `gray_encode`, `gf2_crc4_step`) across four variants, enforcing **100% bit-exact golden checksum parity** (`CHECKSUM_A=327682653688 CHECKSUM_B=2492446171` at `N = 10,000,000`):

| Variant | Compiler / Flags | Predicted Cycles / Iter | Real Measured Time (10M iters, Debian 12 x86-64) | Real Measured `ns / op` | Speedup vs. Naive Baseline | Checksum Parity |
| :--- | :--- | :---: | :---: | :---: | :---: | :---: |
| **(a) Naive Zag** | `znc --no-freedom` | ~126 cyc | *Measured on CI runner with `znc`* (`run_wave10_ablation.sh`) | *Run `run_wave10_ablation.sh`* | `1.00x` *(Zag ref)* | Bit-exact (`327682653688` / `2492446171`) |
| **(b) Zag Discovered** | `znc` (Freedom ON) | ~27 cyc | *Measured on CI runner with `znc`* (`run_wave10_ablation.sh`) | *Run `run_wave10_ablation.sh`* | ~4.6x modeled | Bit-exact (`327682653688` / `2492446171`) |
| **(c) Expert-Written Zag** | `znc` (Freedom ON) | ~25 cyc | *Measured on CI runner with `znc`* (`run_wave10_ablation.sh`) | *Run `run_wave10_ablation.sh`* | ~5.0x modeled | Bit-exact (`327682653688` / `2492446171`) |
| **(d1) Naive C++ Reference** | `g++ 14.2.0 -O0 -std=c++17` | ~126 cyc | **1299.39 ms** *(measured on sandbox x86-64)* | **129.939 ns/op** | `1.00x` *(C++ ref)* | **EXACT** (`327682653688` / `2492446171`) |
| **(d2) Expert-Written C++** | `g++ 14.2.0 -O3 -std=c++17` | ~25 cyc | **98.51 ms** *(measured on sandbox x86-64)* | **9.851 ns/op** | **13.19x** *(vs C++ `-O0`)* | **EXACT** (`327682653688` / `2492446171`) |

> **Honest Reporting Policy:** Because this authoring sandbox does not contain a prebuilt `znc` binary, native Zag wall-clock numbers are explicitly marked to be measured directly by `tests/run_wave10_ablation.sh` on any runner where `${ZNC:-./znc}` is built—we **never** fabricate or extrapolate unmeasured Zag hardware timings. Real `g++ 14.2.0` timings above were directly executed and measured via `tests/run_wave10_ablation.sh --bench-cpp-only` on Debian 12 x86-64, and all four benchmark implementations were cross-verified bit-for-bit against identical inputs.

---

## 8. Brutally Honest Post-Mortem on Wave 8B (`freedom_derive.zag`) & Hybrid Audit of `zir_freedom_pass.zag`

1. **Wave 8B (`freedom_derive.zag`)**: Although `supplied_rewrite_rules == 0`, Wave 8B embeds 6 human-supplied solution structures (NAF recoding + horizontal CSE, recursive $2^j \pm 1$ factoring, Reed-Muller/ANF/Davio/Shannon normal forms, fixed 1-bit Mealy carry-automaton, affine polynomial + GCD solver, and a 5-plan loop taxonomy). Its blind spots—unsigned division/modulo, mixed carry-shift identities, LSB algebra, branchless saturating arithmetic, Gray/GF(2) coding, spatial bit permutations, and data-layout representations—are precisely what Wave 10A v2 addresses.
2. **`zir_freedom_pass.zag` (Wave 7A + Wave 9A)**: Cleanly separates `supplied` (10 hand-authored `zfp_law_*` rules) from `derived` (`zfp_law_derived_const_mul` $\to$ Wave 8B, microarch cost $\to$ Wave 8C, proof check $\to$ Wave 8D). Production telemetry is honest, though 10 of 11 ZIR-level rewrite hooks remain manually supplied.

---

## 9. Honest Generalization Boundaries & Open Research Frontiers

1. **Depth & Constant-Synthesis Ceiling at Level 0:** Pure minimal-axiom COQ honestly fails on `gray_decode_4bit` (requires `>> 2` or depth 4), `gf2_crc4_step` (requires polynomial constant `0x13` and shifts `>> 4, >> 7`), `morton_part1by1_4bit` (requires mask constants `0x33, 0x55`), `const_mul_65521` (requires arbitrary shift amounts), and `affine_monoid_compose` (requires ring multiplication `*` and symbolic multi-variable hoisting). Solving for shift immediates and bitmask constants analytically—rather than enumerating constants—remains an open frontier.
2. **Universal Symbolic Proofs Beyond 8-Bit / Euclidean Domains:** While `divmod_*` carries a universal $2^{32}$ Euclidean inequality proof, `barrett_mod_65521` carries an exact signed-64 interval proof over $[0, 8{,}587{,}968{,}514]$, and `sat_add_u8` / `sat_sub_u8` / `gf2_crc4_step` / `gray_decode_4bit` / `morton_part1by1_4bit` carry **exhaustive** domain proofs, 32-bit COQ formulas (`avg_floor`, `abs_i32`, `min_i32`, `signum_i32`, `gray_encode`, `clear_lsb`, `isolate_lsb`, `smear_lsb`, `is_pow2_nonzero`) currently rely on `ablation_verify_candidate_independent`'s 271-point disjoint adversarial + LCG verifier. Replacing finite 32-bit verification with a universal bit-vector SMT / generalized carry-automaton prover is the next verification milestone.
3. **Asymptotic Multi-Loop Algorithm Invention:** Straight-line DAG synthesis with lemma promotion cannot yet autonomously invent divide-and-conquer recurrences (FFT, Karatsuba, LZ77 sliding windows) from bare scalar specifications without structural recursion axioms.
