# Unified Freedom-Space Architecture: $\mathcal{F} = (E, \mathcal{O}, \mathcal{C}, \mathcal{K})$

Design record & mathematical specification · Wave 5A · `sylorlabs/zag`

> **Section 17 Research Mandate:** *"Can compiler freedom, program synthesis, mathematical verification, algorithm discovery, and hardware adaptation share ONE unified mathematical representation where a program is a space of permitted computations $\mathcal{F} = (E, \mathcal{O}, \mathcal{C}, \mathcal{K})$ with constraints, evidence, and costs?"*

---

## 1. Plain-English Overview

A traditional compiler represents a function as a **single rigid instruction tree** (an AST or SSA graph). When an optimization pass rewrites that tree, it immediately throws away the previous form. This creates the classic *phase-ordering problem* (applying strength reduction too early hides a fused multiply-add; applying factoring too early hides a SIMD vectorization) and forces program synthesis, verification, and hardware instruction selection to live in separate, incompatible representations.

Zag's **Freedom-Space** replaces the single tree with a **compact mathematical space of all permitted implementations** of a computation:

$$\mathcal{F} = (E,\; \mathcal{O},\; \mathcal{C},\; \mathcal{K})$$

In plain English, the four components answer four orthogonal questions:

1. **$E$ (Equivalence Graph / E-Graph):** *"Which computations are algebraically or structurally equivalent?"* — Stores exponentially many equivalent implementations in polynomial space by sharing common subexpressions inside equivalence classes (*e-classes*).
2. **$\mathcal{O}$ (Caller Observability Quotient):** *"Which differences can callers actually see?"* — Generalizes PR #58's exact Boolean observation mask $M = R \ \& \ (A \oplus B)$ so two implementations that are *not* globally equal can still be merged into the same e-class whenever every caller produces the exact same observable output.
3. **$\mathcal{C}$ (Hard Constraint Lattice):** *"What is strictly forbidden?"* — Enforces Zag's non-negotiable effect lattice (`Alloc`, `Lock`, `IO`, `Panic`, `Deterministic`, etc.), numeric domain rules (`Wrapping` vs. `Saturating` vs. `Checked`), and memory/code-size caps. $\mathcal{C}$ gates both **which rewrite axioms may fire** and **which candidates are feasible to extract**.
4. **$\mathcal{K}(P, H, W)$ (Hardware & Workload Cost Functional):** *"Which permitted implementation is cheapest on this silicon for this workload?"* — Deterministically extracts $P^* = \arg\min_{P \in \mathcal{F}} \mathcal{K}(P, H, W)$. Because semantic proof ($E, \mathcal{O}, \mathcal{C}$) is separated from hardware ranking ($\mathcal{K}$), targeting `x86-64` scalar, `x86-64` SIMD, `ARM64` NEON, or code-size optimization simply re-runs extraction on the **same** saturated Freedom-Space.

Every merge inside $E$ emits an inspectable `ProofStep` into a chained `ProofCertificate`. An **independent proof verifier** (`fe_verify_certificate`) replays the certificate from scratch using its own union-find without trusting the search engine, keeping the Trusted Computing Base (TCB) small and auditable.

---

## 2. Formal Mathematical Definition

Let $\Sigma$ be a typed operator signature (constants, variables, arithmetic, bitwise, conditional selection, and target-fusable primitives such as `FMA` and ternary logic). A **Freedom-Space** for a program region is the 4-tuple:

$$\mathcal{F} = (E,\; \mathcal{O},\; \mathcal{C},\; \mathcal{K})$$

### 2.1 $E$: Hash-Consed E-Graph with Bounded Equality Saturation

Formally, an E-Graph is $E = (U, M, H)$ where:

- **$U$ (Union-Find):** A partition of e-class identifiers $\text{Id} = \{0, 1, \dots, m-1\}$ defining an equivalence relation $\sim_E$ via canonical representatives $\text{find}: \text{Id} \to \text{Id}$ with path compression.
- **$M$ (E-Node Store):** A finite set of e-nodes $n = (f, c_1, \dots, c_k, v, \varepsilon, \tau)$, where $f \in \Sigma$ is an opcode of arity $k$, $c_i \in \text{Id}$ are child e-class IDs, $v \in \mathbb{Z}$ is an optional literal/variable payload, $\varepsilon \in \mathcal{P}(\mathcal{E}_{\text{zag}})$ is the node's effect bitmask, and $\tau \in \mathcal{D}_{\text{num}}$ is its numeric domain.
- **$H$ (Hash-Cons Map):** A bijection from canonicalized e-nodes $\text{canon}(n) = (f, \text{find}(c_1), \dots, \text{find}(c_k), v)$ to their owning canonical e-class ID.

**Congruence Closure Invariant.** After every `fe_rebuild` pass, $E$ satisfies:

$$\forall n_1, n_2 \in M:\quad \text{canon}(n_1) = \text{canon}(n_2) \implies \text{class}(n_1) \sim_E \text{class}(n_2).$$

**Exponential Compression in Polynomial Space.** An e-class $c$ represents the set of concrete terms $\mathcal{L}(c)$ inductively:
$$\mathcal{L}(c) = \bigcup_{(f, c_1, \dots, c_k) \in \text{nodes}(c)} \bigl\{\, f(t_1, \dots, t_k) \mid t_i \in \mathcal{L}(c_i) \,\bigr\}.$$
If $d$ independent subexpressions each admit $2$ equivalent forms, the E-Graph stores $O(d)$ nodes while representing $|\mathcal{L}(c)| = 2^d$ distinct programs.

**Bounded Equality Saturation.** Given a guarded rewrite set $\mathcal{R}_{\mathcal{C}}$ and hard resource caps $(B_{\text{nodes}}, B_{\text{iters}})$:
$$E_{t+1} = \text{Rebuild}\bigl(E_t \cup \{\, \text{apply}(\rho, E_t) \mid \rho \in \mathcal{R}_{\mathcal{C}} \,\}\bigr)$$
terminating at the earliest $t \le B_{\text{iters}}$ where $E_{t+1} = E_t$ (fixpoint / saturated) or $|M| \ge B_{\text{nodes}}$ (budget-bounded).

---

### 2.2 $\mathcal{O}$: Caller Observability Quotient

In PR #58 (`IMPLEMENTATION_CHOICE.md` and `experiments/choice/observe.zag`), caller-derived freedom for a pure three-input bit-lane region was established as:

$$M = R \ \& \ (A \oplus B), \qquad \text{legal}(c) \iff ((c \oplus r) \ \& \ M) = 0$$

where $R \in \{0, \dots, 255\}$ is the bitmask of reachable truth-table rows, $A$ is the caller's output table when the inner expression is forced to `0`, and $B$ is the caller's output table when forced to `1`.

We lift this directly into the E-Graph as a **quotient equivalence** $\equiv_{\mathcal{O}}$:

1. **Bitwise / Truth-Table Observability:** For two pure e-classes $c_1, c_2$ with verified truth tables $T(c_1), T(c_2) \in \{0, \dots, 255\}$ and caller witness $(R, A, B)$:
   $$c_1 \equiv_{\mathcal{O}} c_2 \iff \bigl((T(c_1) \oplus T(c_2)) \ \& \ (R \ \& \ (A \oplus B))\bigr) = 0.$$
   When satisfied, `fe_apply_observability` merges $c_1$ and $c_2$ in $E$ and records a `PROOF_OBSERVABILITY` step carrying $(R, A, B, M)$.
   - *Concrete example (PR #58 Majority Collapse):* Three-input majority $\text{maj}(x, y, z) = (x \ \& \ y) \mid (z \ \& \ (x \mid y))$ has $T = 232$ and requires 4 gates. Under caller $(x == y) \ \& \ \text{maj}(x, y, z)$, $R = 255$, $A = 0$, $B = 153$, giving $M = 153$. Since $((232 \oplus 170) \ \& \ 153) = 0$, $\text{maj}(x, y, z)$ collapses directly into the 0-gate e-class of $x$ ($T = 170$).
2. **Multi-Caller Composition & Revocation:** When multiple callers $j = 1, \dots, k$ share one implementation, the combined observation mask is the bitwise disjunction:
   $$M_{\text{total}} = \bigvee_{j=1}^{k} M_j.$$
   Adding an unrestricted caller ($M_2 = 255$) yields $M_{\text{total}} = 255$, which immediately fails $((232 \oplus 170) \ \& \ 255) = 62 \neq 0$ and **revokes** the collapse. Unknown callers, exported symbols, escapes, volatile accesses, and unmodeled effects conservatively force $M = 255$ (full preservation).
3. **Algebraic Domain & Effect Observability:** Beyond bit masks, $\mathcal{O}$ generalizes to any caller context $C[\cdot]$:
   $$e_1 \equiv_{\mathcal{O}} e_2 \iff \forall \sigma \in \Sigma_{\text{reach}},\; \text{Obs}\bigl(\llbracket C[e_1] \rrbracket(\sigma)\bigr) = \text{Obs}\bigl(\llbracket C[e_2] \rrbracket(\sigma)\bigr)$$
   where $\text{Obs}$ includes return values, visible `IO`, traps/`Panic`, and protected memory traffic.
4. **Sequential Multi-Output Discipline (PR #58 Rule #4):** Two substitutions that are each invisible alone can become visible together (e.g., observer $a \ \& \ b$ when $a = b = 0$). Therefore, `fe_apply_observability` merges **one** region at a time and requires callers to recompute $(R, A, B, M)$ before any subsequent observability merge on a dependent output.

---

### 2.3 $\mathcal{C}$: Hard Constraint Lattice

$\mathcal{C}$ is a bounded product lattice grounded directly in Zag's v2 effect model (`V2_EFFECT_MODEL.md`):

$$\mathcal{C} = \bigl(\mathcal{P}(\mathcal{E}_{\text{zag}}),\; \subseteq\bigr) \times \mathcal{D}_{\text{num}} \times \{\text{Det}, \text{Any}\} \times \mathbb{N}_{\infty}^{\text{mem}}$$

where:
- $\mathcal{E}_{\text{zag}} \supseteq \{\text{Alloc}, \text{Lock}, \text{IO}, \text{Panic}, \text{Raises}, \text{Unsafe}, \text{Atomic}, \text{FFI}, \text{Device}, \text{GPUHost}\}$. Effects compose monotonically by set union ($\varepsilon(f(\vec{c})) = \varepsilon_f \cup \bigcup_i \varepsilon(c_i)$). Capability annotations such as `@realtime` or `@pure` define a **forbidden effect mask** $\varepsilon_{\text{forbid}}$.
- $\mathcal{D}_{\text{num}} = \{\text{Wrapping}, \text{Saturating}, \text{Bitwise}, \text{CheckedPanic}\}$ specifies exact numeric semantics.
- $\mathbb{N}_{\infty}^{\text{mem}}$ caps e-graph memory (`max_nodes`) and saturation iterations (`max_iters`).

$\mathcal{C}$ enforces two **fail-closed gates**:

1. **Rewrite Soundness Gate ($\text{guard}(\rho, \mathcal{C})$):** Every rewrite axiom $\rho$ must prove its algebraic preconditions hold in $\mathcal{C}$ before firing:
   - *Saturating arithmetic (`NUM_SATURATING`):* Blocks associativity $(a+b)+c \to a+(b+c)$, additive cancellation $(a+b)-a \to b$, distributivity $a(b+c) \to ab+ac$, strength reduction $x \cdot 2 \to x \ll 1$, and FMA fusion. As proved in PR #58's `windows.zag` for `sat_i8`: with $x = 100, y = 100, z = -100$, $(x + y) - x + z = (127 - 100) - 100 = -73 \neq 0 = y + z$.
   - *Trapping / `IO` / `Panic` effects:* Blocks speculative elimination (`x * 0 -> 0`, `x & 0 -> 0`, `x ^ x -> 0`, dead-branch elimination `select(1, t, e) -> t`) and reordering (`a + b -> b + a`) whenever an affected operand carries `EFF_IO` or `EFF_PANIC`, because discarding or reordering a trap or I/O call changes observable behavior.
2. **Extraction Feasibility Gate:** Any e-node $n$ with $(\varepsilon(n) \ \& \ \varepsilon_{\text{forbid}}) \neq 0$ is assigned cost $+\infty$ and can never be extracted into $P^*$.

---

### 2.4 $\mathcal{K}(P, H, W)$: Hardware & Workload Cost Functional

Given a hardware cost vector $H$ and workload profile $W$:

$$\mathcal{K}(P, H, W) = \sum_{n \in \text{DAG}(P)} \text{cost}_H(n.\text{op}, W) + \mathbb{I}[\neg\text{feasible}_{\mathcal{C}}(P)] \cdot \infty$$

Extraction solves:

$$P^* = \arg\min_{P \in \mathcal{L}(c_{\text{root}}) \cap \mathcal{C}} \mathcal{K}(P, H, W)$$

via deterministic fixed-point dynamic programming over the saturated E-Graph (`fe_extract_best`), breaking exact cost ties deterministically by lowest e-node index so builds remain byte-reproducible.

For specialization decisions with baseline per-call cost $b$, specialized per-call cost $s$, setup/compile cost $K \ge 0$, and workload call count $N$, $\mathcal{K}$ directly incorporates PR #58's break-even criterion: specialization wins strictly iff $N(b - s) > K$, i.e., $N \ge \lfloor K / (b - s) \rfloor + 1$ for $b > s$.

**Multi-Target Extraction from One Freedom-Space.** Because $E, \mathcal{O}, \mathcal{C}$ are target-independent, `fe_extract_best` extracts different optimal implementations from the **same** saturated E-Graph for:
- `H_X86_SCALAR` (prefers shifts `x << 1`, unfused `ADD(MUL(a,b), c)`, standard Boolean gates),
- `H_X86_SIMD` (prefers AVX2 `FMA(a, b, c)` and `VPTERNLOG`-style 3-input logic fusion),
- `H_ARM64_NEON` (prefers NEON `FMA`/`MLA` and `ADD(x, x)` over shift-immediate),
- `H_SIZE_OPT` (minimizes encoded instruction byte count).

---

## 3. Comparison of Three Competing Formulations

| Dimension | 1. E-Graph + Observability Quotient $\mathcal{F} = (E, \mathcal{O}, \mathcal{C}, \mathcal{K})$ | 2. Abstract Interpretation Lattice (Intervals / Polyhedra / Known-Bits) | 3. Version-Space Algebra (VSA / Join-Intersection Trees) |
| --- | --- | --- | --- |
| **Core Object** | Equivalence classes of terms closed under congruence + guarded rewrites + caller quotient $\mathcal{O}$ | Over-approximating abstract state $\alpha(S) \in A$ via Galois connection $(\alpha, \gamma)$ | Finite DAG of union ($\cup$) and join ($\bowtie$) nodes over a fixed DSL grammar |
| **Algebraic Discovery** | **Native:** multi-step associative, distributive, cancellation, and hardware-fusion rewrites without phase-ordering loss | **Weak:** discovers facts (*what values can occur*), not alternative algorithms (*how to compute them*) | **Limited:** excels at inductive synthesis from I/O examples, struggles with bidirectional algebraic identities & cycles |
| **Caller Freedom ($\mathcal{O}$)** | **First-class:** $\mathcal{O}$ directly collapses distinct e-classes with verifiable $(R, A, B, M)$ witnesses | **Indirect:** backward demand/liveness analysis can compute masks, but cannot store competing rewrites | **Native for I/O specs:** naturally filters by examples, but lacks congruence closure across shared subexpressions |
| **Hard Constraints ($\mathcal{C}$)** | **Native:** effect & numeric-domain bitmasks gate both rewrite firing and extraction | **Strong for numeric bounds:** proves non-overflow/reachability preconditions needed to unlock rewrites | **External:** must filter candidates post-hoc or stratify grammar |
| **Multi-Hardware Extraction ($\mathcal{K}$)** | **Native:** re-extract $P^*$ for any $H$ in $O(|M|)$ DP without re-running semantic proofs | **None:** requires a separate lowering/isel pass | **Possible:** bottom-up ranking over DAG, but no cyclic e-class sharing |
| **Proof Certificates** | **Compact & independently checkable:** linear list of `(axiom / congruence / observability)` steps replayed by a tiny TCB | **Heavy:** requires invariant/fixpoint certificates across CFG loops | **Implicit:** membership in grammar, harder to audit for equivalence to a reference program |
| **Primary Weakness** | E-graph blowup on associative-commutative chains; additive tree cost ignores DAG sharing & register pressure | Does not represent multiple implementations simultaneously | Poor at general compiler optimization and cyclic equivalences |

### Why $\mathcal{F} = (E, \mathcal{O}, \mathcal{C}, \mathcal{K})$ Unifies Them

Rather than discarding Abstract Interpretation or Version-Space Algebra, $\mathcal{F}$ **subsumes both as projections**:
- **Abstract Interpretation becomes E-Class Analysis:** Known-bits, truth tables (`class_truth`), value ranges, and Zag's effect sets (`class_effects`) attach directly to each e-class in $E$, supplying the exact preconditions $\mathcal{C}$ needs to guard rewrites safely.
- **Version-Space Algebra is the Acyclic Subcase:** Every e-class is a union node ($\cup$) and every e-node is a join node ($\bowtie$) over its child e-classes—with congruence closure and cycles added so bidirectional algebraic laws (like factoring $\leftrightarrow$ distribution) coexist without infinite unrolling.

---

## 4. Strict Honesty: Bounded vs. Global Optimality

Following `IMPLEMENTATION_CHOICE.md` Decision #4, Zag strictly separates three claims that must **never** be conflated:

1. **Semantic Equivalence Proof (Soundness):** Checked independently by `fe_verify_certificate` against the stated axiom guards, numeric domain $\mathcal{D}_{\text{num}}$, effect mask $\mathcal{C}$, and caller observability witness $\mathcal{O}$. If verification passes, equivalence holds *under those stated assumptions*—no claim is made about unmodeled side channels, volatile hardware registers, or unchecked `unsafe` blocks.
2. **Bounded Model Optimality (Finite Search Minimum):** When saturation reaches a fixpoint (`saturated == 1`) before hitting `(max_nodes, max_iters)`, `fe_extract_best` finds a minimum-cost tree **only within**:
   - the finite rewrite basis $\mathcal{R}_{\mathcal{C}}$,
   - the bounded e-graph explored within $(B_{\text{nodes}}, B_{\text{iters}})$, and
   - the additive tree-cost model $\mathcal{K}(P, H, W)$.
   When saturation stops early due to budget (`saturated == 0`), the extracted candidate provides an upper bound $U$ on cost, not a global proof of optimality; where a lower bound $L$ is available, the optimality gap is reported as $(U - L)/L$ (or absolute gap $U$ when $L = 0$).
3. **Real-Hardware Optimality (Empirical Measurement):** Global program optimality is undecidable (Rice's theorem / Kolmogorov complexity), and additive tree costs do not model shared-DAG reuse (ILP extraction is NP-hard), register spills, instruction-cache pressure, or out-of-order pipeline hazards. Therefore, **no claim of "fastest possible hardware execution" follows from an E-Graph extraction alone**; native execution benchmarks on target silicon remain the final authority.

---

## 5. Independent Proof-Certificate Architecture

To uphold Zag's *"proof, not convention"* principle, the search engine (`fe_saturate`, `fe_apply_observability`) is **untrusted**. Every union in $E$ appends a `ProofStep` to `ProofCertificate`, linked by a rolling 64-bit chained digest (`chain_hash`).

The independent verifier `fe_verify_certificate(g, cert)`:
1. Allocates a **fresh, isolated Union-Find** (`vparent`)—it never reads `g.parent`.
2. Recomputes and checks the chained integrity hash of every step and the final `chain_hash`.
3. Re-validates every step's mathematical justification from scratch:
   - `PROOF_CONGRUENCE`: verifies matching opcode/value and that every child pair is already equivalent in `vparent`.
   - `PROOF_OBSERVABILITY`: recomputes $M = R \ \& \ (A \oplus B)$, checks effect freedom (`EFF_IO | EFF_PANIC`), and verifies $((T(\text{lhs}) \oplus T(\text{rhs})) \ \& \ M) = 0$.
   - `PROOF_AXIOM`: re-checks numeric-domain guards (rejecting wrapping-only rules under `NUM_SATURATING`/`NUM_CHECKED_PANIC`), effect guards, and the exact structural pattern of `rule_id` in `vparent`.
4. Rejects any tampered, forged, mis-guarded, or broken-chain certificate fail-closed.

---

## 6. Reference Implementation & Validation

- **Core Engine & Independent Verifier:** `zag-poc/selfhost/freedom_egraph.zag` (pure Zag, zero external dependencies beyond `std/list.zag`).
- **Executable Test Suite:** `zag-poc/tests/freedom_egraph_test.zag` driven by `zag-poc/tests/run_v2_freedom_egraph.sh`.
- **CI Workflow:** `.github/workflows/freedom-egraph-core.yml` (rebuilds `znc` from the committed seed and executes the full suite).
