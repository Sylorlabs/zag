# Wave 11 — Sections 4 & 5: Autonomous Structure Discovery & Reusable Verified Mathematical Understanding

**Target Repository:** `Sylorlabs/zag` (branch `gemini/zag-waves-1-to-8`)
**Modules:**
- `selfhost/freedom_struct_discover.zag` — Autonomous Mathematical Constraint-Driven Structure Discovery Engine (`FsdSpec`, `FsdGrammar`, `FsdDiscoveryReport`, `FsdWitness`)
- `selfhost/freedom_math_kb.zag` — Bounded, Daemon-Free, Tamper-Evident Verified Mathematical Knowledge Base (`MathKb`, `MathDiscovery`, `ZMK1` wire codec)
- `tests/freedom_struct_kb_test.zag` — 27-assertion self-verifying pure-Zag test suite
- `tests/run_wave11_struct_kb.sh` — Executable native `znc` verification gate

---

## 1. Motivation: Why Wave 11 Moves Beyond Templates and Exhaustive Search

Wave 10's 4-level supplied-knowledge ablation (`L3=20/20`, `L2=20/20`, `L1=16/20`, `L0=10/20`) established a decisive empirical result: **solution structures contributed far more than explicit rewrite tables**. Stripping the rewrite table (`L3 -> L2`) cost 0 problems, whereas stripping domain structural skeletons (`L2 -> L1`) and arithmetic axioms (`L1 -> L0`) dropped discovery from 20/20 to 16/20 and 10/20.

Wave 11 addresses the two follow-on scientific questions:
1. **Section 4 (Structure Discovery):** Instead of hardcoding domain skeletons OR enumerating exponential AST spaces, can the compiler **derive solution structures directly from a declarative mathematical specification** using algebraic constraint probing, partition refinement, Jacobian dependency analysis, and integer inequality solving — and then synthesize a minimal problem-specific implementation grammar (`FsdGrammar`)?
2. **Section 5 (Reusable Verified Understanding):** Once structures are discovered and verified, how can the compiler store, generalize, **compose** (2 independent discoveries $\to$ 3rd verified discovery), guard against invalid generalizations via stored **counterexamples**, invalidate deterministically, and keep storage **strictly bounded** with **zero persistent background daemon**?

---

## 2. Part A (Section 4): Mathematical Constraint-Driven Structure Discovery

`selfhost/freedom_struct_discover.zag` takes ONLY a declarative mathematical specification `FsdSpec` (domain geometry, bit-width, signedness, safe min/max bounds, modulus, cascade order, cost/effect constraints) and a pure black-box transition/reduction oracle `fsd_eval_spec(spec, state, x0, x1)`. None of the five discovery engines branch on `spec.spec_id`.

### 2.1 Engine 1 — Natural Algebraic Decompositions & Quotient Factoring (`fsd_analyze_quotient_and_decomp`)

1. **Myhill-Nerode / Moore Partition Refinement:**
   On the bounded probe window $[d_{\min}, d_{\min} + D - 1]$ ($D \le 64$), the engine partitions states by observable output signatures $\Pi_0$, then iteratively splits equivalence classes until fixpoint $\Pi_{k+1} = \Pi_k$:
   $$s_1 \equiv s_2 \iff \forall a \in A_{\text{probe}},\; f(s_1, a) \equiv f(s_2, a).$$
   When the quotient collapses ($|Q| < D$), the engine searches for the exact minimal congruence period $p \in [2, D/2]$ satisfying $f(x + p) = f(x)$ across the full probe domain (while confirming $f$ is non-constant).
   - *Verified example (`mod_period_16_quad`):* $f(x) = ((x \bmod 16)^2 + 3(x \bmod 16) + 1) \bmod 16$ on $[0, 63]$ collapses from 64 inputs to $\le 16$ quotient classes and discovers exact minimal period $p = 16$ (since $f(x + 8) \equiv f(x) + 8 \not\equiv f(x) \pmod{16}$).

2. **Bit-Slice Independence Probing:**
   For unsigned bitvector specs without cross-bit modulus, the engine perturbs every input bit $j \in [0, W-1]$ independently across `(state, x0, x1)` and checks whether output difference $(f(x \oplus 2^j) \oplus f(x))$ is strictly contained in bit $j$, plus translation invariance across bit lanes ($k=0$ vs $k=5$).
   When proven, $f$ factors into $W$ identical 1-bit slices, collapsing an exponential $2^{\text{arity}\cdot W}$ domain to a canonical $2^{\text{arity}}$-row single-bit truth vector.
   - *Verified example (`bit_parallel_mux_3var`):* 16-bit bitwise mux $(a \land b) \lor (\neg a \land s)$ is proven bit-slice independent across all 16 bit lanes.

3. **Jacobian Coordinate Dependency Matrix & Affine-Linear Split:**
   For $d$-coordinate state transitions ($d \in \{1..4\}$), the engine probes coordinate perturbations across 8 distinct base states to construct the exact boolean Jacobian matrix $J \in \{0,1\}^{d \times (d + \text{arity})}$:
   - **Separable Coordinate Projections:** Coordinate $i$ is decoupled if row $J[i]$ has zero cross-state bits ($J[i][j] = 0\;\forall j \ne i$).
   - **Dead / Absorbing Coordinates & Unused Inputs:** Row $J[i] = 0$ proves coordinate $i$ is constant/invariant across all inputs; column $J[\cdot][4+k] = 0$ proves input $x_k$ is dead.
   - **Affine-Linear vs. Nonlinear Split:** Extracts candidate $(a, c, b)$ from $f(0,0), f(1,0), f(0,1)$ and verifies $f(s, x) \equiv a s + c x + b \pmod M$ across 16 diverse points (exact discrete second-difference vanishing $\Delta^2 f \equiv 0$).

### 2.2 Engine 2 — Algebraic Laws, Automorphism & Logarithmic Doubling (`fsd_analyze_algebra_and_selfsim`)

- **Direct Binary Law Probing:** Probes associativity ($7^3 = 343$ triples), commutativity ($7^2 = 49$ pairs), identity element ($e \in \{0,1\}$), and abelian group cancellation $f(f(a,b), a^{-1}) = b$. Whenever associativity or cancellation FAILS, the engine records the exact first **counterexample witness** `(cex_a, cex_b, cex_c, cex_lhs, cex_rhs)`:
  - *Negative Control 1 (`nonassoc_sub_fold`, $f(a, b) = b - a$):* Disproved at $(1, 0, 0)$ with `lhs = 1 != -1 = rhs`. Parallel tree reduction is refused.
  - *Negative Control 2 (`sat_i8_window_add`, $\text{clamp}_{[-128,127]}(a+b)$):* Disproved on associativity and cancellation; rolling window accumulator is refused.
- **Lifted Affine Monoid & Logarithmic Doubling:** Whenever Engine 1 proves affine linearity $s' = (a s + x + b) \bmod M$, Engine 2 lifts each step into the affine operator monoid:
  $$(a_2, b_2) \circ (a_1, b_1) = (a_2 a_1 \bmod M,\; (a_2 b_1 + b_2) \bmod M),$$
  verifies composition associativity on 8 operator triples, and verifies **logarithmic doubling** $f^{(2^k)}(s_0) = (f^{(2^{k-1})} \circ f^{(2^{k-1})})(s_0)$ for $k \in \{1, 2, 3, 4\}$ (2, 4, 8, and 16 steps) against sequential evaluation from 3 distinct seeds.

### 2.3 Engine 3 — Auxiliary Variables & Intermediate Representations (`fsd_infer_aux_and_ir`)

1. **Deferred-Modulus Chunk Slack Bound (Exact Integer Inequality Solver):**
   For an order-$k$ modular running cascade with modulus $M$ and element bound $B_{\max}$, worst-case accumulator growth after $N$ unreduced steps is:
   $$s_2^{\max}(N) = (M - 1) + N(M - 1) + \frac{N(N+1)}{2} B_{\max}.$$
   Exact integer binary search finds the largest $N_{\max}$ satisfying $s_2^{\max}(N_{\max}) \le U_{\max}$ and verifies both $s_2^{\max}(N_{\max}) \le U_{\max}$ and $s_2^{\max}(N_{\max}+1) > U_{\max}$ plus 64-step differential modular equivalence:
   - For $M = 65521, B_{\max} = 255, U_{\max} = 2^{32} - 1 = 4{,}294{,}967{,}295$:
     - **Derived $N_{\max} = 5552$**
     - $s_2^{\max}(5552) = 4{,}294{,}690{,}200 \le 4{,}294{,}967{,}295$ (SAFE)
     - $s_2^{\max}(5553) = 4{,}296{,}171{,}735 > 4{,}294{,}967{,}295$ (OVERFLOW!)
   - Simultaneously derives the signed-64 Barrett reciprocal $m = \lfloor 2^{46} / 65521 \rfloor = 1{,}073{,}987{,}640$ and exact non-overflow bound:
     $$X_{\max} = \left\lfloor \frac{2^{63}-1}{1{,}073{,}987{,}640} \right\rfloor = 8{,}587{,}968{,}514,$$
     confirming headroom $(2^{63}-1) - X_{\max}\cdot m = 109{,}608{,}847 < m$.

2. **Running Accumulator Inference:** Inferred strictly when `window_width > 1` AND `alg.has_group_cancel == 1`, transforming $O(N \cdot W)$ sliding recomputation into $O(N)$ rolling updates (verified over 32-element streams).

3. **Bit-Packed Coordinate Bijection:** Computes exact bit-widths $w_i = \lceil \log_2(\text{max}_i + 1) \rceil$ over **live** coordinates only (excluding any dead coordinates proved by Engine 1!). When $\sum w_i \le 64$, synthesizes shift-mask `(pack, unpack)` and proves `unpack(pack(v)) == v` across all 16 corner combinations:
   - *Verified example (`compact_4field_record`):* bounds `[15, 63, 7, 31]` $\to$ widths `(4, 6, 3, 5) = 18 bits` $\le 64$, collapsing 4 words into 1 word ($O(N \cdot 4) \to O(N)$).
   - *Verified example (`separable_3d_with_dead_coord`):* live bounds `[255, 255]` with dead `c2 = 7` $\to$ packs in **16 bits** instead of 19 bits!

### 2.4 Engine 4 — Parallelism & Dead-Computation Elimination (`fsd_analyze_parallel_and_dce`)

- **Parallel Tree-Reduction Schedule:** Strictly gated on proven associativity (`alg.is_associative == 1`). Computes depth $\lceil \log_2 N \rceil$ and SIMD lane count, then executes a concrete balanced binary tree reduction (both for direct binary monoids and lifted 8-element affine operator trees) and asserts bit-exact equality with sequential left-to-right folding.
- **Dead-Computation Elimination (DCE):** Verifies every zero-dependency coordinate from $J$ remains equal to its constant witness across 16 perturbed inputs before authorizing coordinate elision.

### 2.5 Engine 5 — Minimal Implementation Grammars (`FsdGrammar`) & Tamper-Evident Witnesses (`FsdWitness`)

From the discovered property bitmask `props_mask`, `fsd_build_minimal_grammar` constructs a problem-specific minimal grammar restricting the candidate space from an unrestricted baseline ($12^6 = 2{,}985{,}984$ ASTs) to a polynomial/constant grammar ($12\text{--}256$ candidates — a $>10{,}000\times$ reduction!). `fsd_synthesize_from_grammar` constructs a concrete `FsdImplPlan` strictly within that grammar, differentially verifies it against `fsd_eval_spec`, and seals all results under a 64-bit FNV-1a digest verified independently by `fsd_verify_discovery_witness` (fail-closed on any 1-bit tamper).

---

## 3. Part B (Section 5): Bounded, Daemon-Free Verified Mathematical Knowledge Base (`MathKb`)

`selfhost/freedom_math_kb.zag` implements a bounded, zero-daemon, tamper-evident knowledge store directly ingesting Section 4 discoveries (`mkb_ingest_fsd_report`) and supporting O(1) cross-program reuse, compositional discovery, counterexample-guarded generalization, deterministic invalidation, and `ZMK1` binary serialization.

### 3.1 Complete 8-Field `MathDiscovery` Schema

Every live entry in `MathKb` stores all 8 required field groups:

| # | Requirement | Concrete Fields in `MathDiscovery` |
|---|---|---|
| 1 | Mathematical relationship | `struct_tag`, `canon_form`, `canon_key_hash`, `param0`, `param1`, `param2` |
| 2 | Applicable domains | `bit_width`, `is_signed`, `safe_min`, `safe_max`, `modulus` |
| 3 | Required assumptions | `assumptions_mask` (`PURE`, `ASSOC`, `COMMUT`, `NO_OVERFLOW`, `ALIGNED`, `GROUP_CANCEL`, `BIT_INDEP`, `MOD_LINEAR`) |
| 4 | Proof obligations & digest | `proof_kind`, `proof_witnesses`, `proof_exhaustive`, `proof_digest` (FNV-1a over all 8 groups), `verified` |
| 5 | Resource implications | `latency_delta_mcyc`, `reg_pressure_delta`, `mem_bytes_delta`, `binary_size_delta` |
| 6 | Hardware applicability | `arch_mask` (`SCALAR`, `SSE2`, `AVX2`, `AVX512`, `ARM64`, `GPU`) |
| 7 | Counterexamples to invalid generalizations | `has_cex`, `cex_domain_tag`, `cex_a`, `cex_b`, `cex_c`, `cex_expected`, `cex_actual`, `cex_note` |
| 8 | Compositional lineage | `id`, `parent_a`, `parent_b`, `derived_from_composition` |

### 3.2 Automatic Generalization & Counterexample-Guarded Matching (`mkb_match_relevant`)

`mkb_match_relevant` infers the canonical query tag from a new unseen program's `FsdSpec` in $O(1)$, probes the 256-slot open-addressing hash index (`MKB_INDEX_SLOTS = 256`, load factor $\le 0.25$ at cap 64), and enforces **five fail-closed guards**:
1. **Tamper-evident proof digest guard** (`mkb_verify_entry_digest`)
2. **Hardware bitmask guard** (`(entry.arch_mask & target_arch_mask) != 0`)
3. **Assumption subsumption guard** (`(entry.assumptions_mask & provided) == entry.assumptions_mask`)
4. **Exact safe domain guard** (`[spec.domain_min, spec.domain_max] ⊆ [entry.safe_min, entry.safe_max]`)
5. **Stored counterexample guard** (explicitly rejects invalid generalizations and returns the concrete witness):
   - Barrett mod-65521 queried with `domain_max = 8587968515` $\to$ **REFUSED** (`cex_a = 8587968515`)
   - Rolling window queried on `sat_i8` (`is_signed=1, bit_width=8`) $\to$ **REFUSED** (`cex = [100, 100, -100]`, expected `100` vs actual `27`)
   - Associative tree split queried on non-associative `a[i] - acc` $\to$ **REFUSED** (`cex = (1, 0, 0)`, `1 != -1`)
   - AVX2+ Parallel Affine Scan queried on SSE2 host $\to$ **REFUSED** (`hardware_arch_mask_incompatible`)

### 3.3 Compositional Discovery Proofs (`mkb_compose_discoveries`)

Three distinct verified compositions prove that two independent discoveries combine into a verified 3rd discovery (plus a negative guard rejecting incompatible pairs):

1. **Composition #1 — Modular Deferral + Barrett Reciprocal $\to$ Chunked Deferred Barrett Reduction:**
   - Verifies identical modulus ($M = 65521$) AND domain containment $s_2^{\max}(5552) = 4{,}294{,}690{,}200 \le 8{,}587{,}968{,}514$ (safety margin $4{,}293{,}278{,}314$).
   - Runs an independent **6,000-byte differential stream proof** (crossing the $N_{\max} = 5552$ chunk boundary) verifying bit-exact parity with per-byte `mod 65521`.
   - Emits `MKB_TAG_CHUNKED_BARRETT` with `derived_from_composition = 1`, intersected `arch_mask`, unioned `assumptions_mask`, and inherited Barrett overflow counterexample at `8587968515`.

2. **Composition #2 — Affine Monoid Composition + Associative Tree Split $\to$ Parallel Affine Prefix Scan:**
   - Verifies `MKB_ASSUMP_ASSOC` on the affine monoid parent and non-empty hardware intersection (`AVX2 | AVX512 | ARM64 | GPU`, properly excluding `SSE2`).
   - Runs an independent **16-element Kogge-Stone/Blelloch parallel prefix scan proof** (depth $\log_2 16 = 4$) verifying bit-exact equality against sequential recurrence at all 16 prefix positions `0..15`.
   - Emits `MKB_TAG_PARALLEL_AFFINE_SCAN` with `derived_from_composition = 1`.

3. **Composition #3 — Separable DCE + Bit-Packed Bijection $\to$ Pruned Live-Only Bit-Packed Bijection:**
   - Proves strict live bit-width reduction (`18 bits -> 15 bits` after eliding constant coordinate `c2 = 7`) and verifies 8-corner live `pack/unpack` bijection roundtrip.
   - Emits `MKB_TAG_PRUNED_BITPACK_BIJ` with `derived_from_composition = 1`.

### 3.4 Bounded Growth, Eviction, Invalidation & Daemon-Free `ZMK1` Serialization

- **Hard Cap:** `MKB_MAX_ENTRIES = 64`. `mkb_evict_if_full` enforces a deterministic **utility-weighted LRU score**:
  $$\text{score}(e) = 1000\cdot e.\text{reuse\_hits} + 250\cdot e.\text{composed} + 10\cdot e.\text{last\_used\_tick} + \min\!\left(500,\max\!\left(0, \frac{-\Delta\text{lat}_{\text{mcyc}}}{100}\right)\right).$$
  Under a 100-insertion stress test, `live_count` stays strictly $\le 64$, exactly `36` evictions occur, the hot 10-reuse Barrett entry survives, the cold low-utility entry is evicted, and `mkb_verify_kb_integrity` remains `1`.
- **Deterministic Invalidation:** `mkb_invalidate_by_arch` strips dropped arch bits (invalidating entries whose `arch_mask` reaches `0`) and `mkb_invalidate_by_assumption` removes entries requiring a violated assumption; both rebuild the 256-slot index cleanly with zero tombstones and re-seal `kb_seal_digest`.
- **Daemon-Free `ZMK1` Wire Format:** Fixed `20B header ("ZMK1", version, live_count, kb_seal) + live_count * 172B fixed little-endian entries + 8B trailing FNV-1a frame seal`. Uses explicit two's-complement sign extension (`mkb_read_i32_le`) for negative resource deltas and fails closed on any 1-bit flip in either wire bytes or in-memory fields.

---

## 4. Measured Verification & Cost Telemetry

All 27 self-verifying assertions in `tests/freedom_struct_kb_test.zag` pass with zero allocation leaks (`make == free`):

- **Summary:** `wave11-struct-kb pass=27 fail=0`
- **Hard entry cap:** `MKB_MAX_ENTRIES = 64` (verified under 100 insertions $\to$ `live=64`, `stress_evictions=36`)
- **Storage footprint:**
  - In-memory `MathDiscovery` struct: `232 bytes` (`@sizeOf[MathDiscovery]()` on 64-bit host)
  - Total RAM at full 64-entry capacity (+ 256-slot `i32` index): `15,872 bytes` (`~15.5 KiB`)
  - Deterministic `ZMK1` wire size: **`172 bytes/entry`** + `28 bytes` framing (`11,036 bytes` total at full 64-entry capacity)
- **Lookup & verification cost:**
  - `lookups = 1006`, **`avg_probes = 1.00`** (`avg_probes_x100 = 100`), **`max_probes = 2`** (strictly bounded $O(1)$)
  - `1,000` verified O(1) lookups completed in `< 1 ms` (`lookup_1000_ms = 0`)
  - `verify_checks = 1047`, `gen_checks = 1006`, `gen_refusals = 4`, `inv_ops = 128`, `compositions = 3`

---

## 5. Honest Limitations & Next Steps

1. **Bounded Probing vs. Full Symbolic SMT Universality:**
   - Partition refinement probes a bounded domain window ($D \le 64$) and binary algebraic law probing checks a 7-point structured/boundary grid ($7^3 = 343$ triples). While exact for small domains and effective at catching real counterexamples (`sat_i8`, `nonassoc_sub`, `8587968515`), a pathological operator that agrees on the probe window and diverges only at an arbitrary huge prime input would require coupling Engine 2's witness obligation to `selfhost/freedom_derive.zag`'s 1-bit Carry-DFA bisimulation or `selfhost/smt_solve.zag` for universal bitwidth proof.
2. **Compositional Rule Set:**
   - `mkb_compose_discoveries` currently proves 3 algebraic composition schemas (deferred-mod + Barrett, affine monoid + associative tree split, separable DCE + bitpack bijection) and fails closed on unknown pairs. Generalizing composition to arbitrary morphism-typed DAG chaining (matching output domain/assumption postconditions of discovery A to preconditions of discovery B) is the natural Wave 12 extension.
3. **Wire Codec String Canonicalization:**
   - `ZMK1` serializes all numeric fields, domains, assumptions, digests, counterexamples, and parent lineage deterministically in fixed 172-byte records and reconstructs human-readable `canon_form` labels from `struct_tag` to avoid variable-length string heap fragmentation. Custom user-defined tags beyond the enum table map to `"generic_verified_discovery"`.
4. **Native Compiler Wiring:**
   - `freedom_struct_discover.zag` and `freedom_math_kb.zag` are standalone pure-Zag modules ready to be wired into `selfhost/zir_freedom_pass.zag` and `selfhost/freedom_cli.zag` once integrated into the main compiler driver and gated by `tests/run_wave11_struct_kb.sh`.
