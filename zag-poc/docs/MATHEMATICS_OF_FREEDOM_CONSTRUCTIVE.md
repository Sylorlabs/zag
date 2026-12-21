# The Mathematics of Constructive Freedom-Space Derivation (Wave 8B)

**Status:** Wave 8B Research & Engineering Specification (`selfhost/freedom_derive.zag`)  
**Target:** Challenging Wave 7A's rule-driven algebraic rewriting (`zir_freedom_pass.zag`) by eliminating manually authored rewrite rules and enumerative search wherever algebraic structure permits direct constructive derivation with universal proofs.

---

## 1. Unified Freedom-Space & The Provenance Discipline

Following Zag's unified Freedom-Space formulation, a compiler choice problem is defined by a specification $S$, hard behavioral/resource constraints $C$, and a hardware target model $H$:

$$\mathcal{F}(S, C, H) = \{ P \mid P \models S \;\land\; P \models C \text{ on } H \}, \qquad P^* = \arg\min_{P \in \mathcal{F}(S, C, H)} \mathrm{Cost}(P, H, W).$$

Conventional optimizing compilers (and rule-driven e-graphs) approximate $\mathcal{F}$ by applying human-authored rewrite rules $L \to R$. That design carries three structural weaknesses:

1. **Knowledge Leakage / Brittleness:** Every optimization only fires on patterns a compiler author explicitly anticipated (e.g., `x * 3 -> (x << 1) + x`, `~(~x | ~y) -> x & y`). Novel constants (such as primes `43`, `73`, `137`, `65521`, or 64-bit hash multipliers) or unfamiliar Boolean compositions fall outside the rule table.
2. **Search Explosion:** Equality saturation and enumerative superoptimization pay exponential blowup in rule interaction and expression depth to rediscover laws that follow directly from the underlying algebra.
3. **Weak Correctness Evidence:** Testing rewrites on boundary values ($0, 1, -1, 2^{63}-1$) never proves universal equivalence over $2^{64}$ or $2^{192}$ states.

### Strict Knowledge Provenance Ledger (`ProvenanceLedger`)

Wave 8B enforces a hard, machine-checkable boundary between **supplied** and **derived** knowledge inside `ProvenanceLedger`:

| Category | Supplied to Wave 8B | Machine-Derived by Wave 8B |
| :--- | :--- | :--- |
| **Primitive Semantics** | Exactly 9 machine ops (`add`, `sub`, `mul`, `shl`, `shr`, `band`, `bor`, `bxor`, `bnot`) and bit-width $W = 64$. | — |
| **Rewrite Rules** | **0 (enforced ledger invariant: `supplied_rewrite_rules == 0`)** | All constant-multiplication DAGs, canonical bitwise circuits, arithmetic-bitwise equivalences, and loop vectorization plans. |
| **Correctness Authority** | Operational bit-level semantics of the 9 primitives. | Independent, $O(\text{poly})$ universal algebraic certificates (Linear Ring Induction, Bit-Slice Independence, Mealy Carry-DFA Bisimulation, Diophantine GCD / Monoid Proofs). |

---

## 2. Engine 1 — Constructive 64-Bit Constant-Multiplication Synthesis

### 2.1 Problem Statement

Given any constant $c \in \mathbb{Z}_{2^{64}}$ (covering both unsigned $u64$ and two's-complement signed $i64$ constants identically in the ring $\mathbb{Z}_{2^{64}}$), synthesize a shift-add-sub DAG over `{MD_ZERO, MD_INPUT, MD_SHL, MD_ADD, MD_SUB}` computing $c \cdot x \pmod{2^{64}}$ with **zero hardcoded rules** and **zero enumerative search**, together with a universal proof over all $2^{64}$ inputs.

### 2.2 Constructive Synthesis Pipeline

Engine 1 runs four purely structural algebraic derivations and selects the minimum-cost universally certified DAG:

1. **Step A — Canonical Non-Adjacent Form (NAF) in $O(\log c)$:**
   Using exact 65-bit `(hi, lo)` unsigned state, compute the unique signed-digit expansion
   $$c = \sum_{i=0}^{63} d_i 2^i \pmod{2^{64}}, \qquad d_i \in \{-1, 0, +1\}, \qquad d_i d_{i+1} = 0.$$
   **Theorem 1 (NAF Minimum Weight & Modular Truncation):** Among all signed-digit radix-2 representations of $c$, NAF achieves minimum Hamming weight ($\le \lceil 64/2 \rceil = 32$ nonzero digits, average $\approx W/3 \approx 21.3$ for random 64-bit constants). Furthermore, any carry digit emitted at bit index $i \ge 64$ contributes $\pm 2^i x \equiv 0 \pmod{2^{64}}$ and drops out identically. For example, $c = 2^{64}-1 = \texttt{0xFFFFFFFFFFFFFFFF}$ has NAF $+2^{64} - 2^0 \equiv -x \pmod{2^{64}}$, constructively yielding `sub(0, x)` (1 op) with zero special-case code.
   Positive and negative terms are accumulated separately via pairwise **balanced binary trees** (reducing critical-path depth from $O(k)$ to $O(\log_2 k)$) followed by at most one final subtraction.

2. **Horizontal NAF Common-Subexpression Extraction (Bernstein / Dempster-Macleod CSE):**
   Starting from the active NAF term list $\{(u_r, s_r, \sigma_r)\}$, iteratively identify the most frequent disjoint pair signature $(u_a, u_b, \Delta, \sigma_a \sigma_b)$ with $\Delta = s_b - s_a \in [1, 32]$ occurring $\ge 2$ times, materialize the shared sub-kernel $w = u_a \pm (u_b \ll \Delta)$ once, and replace every matched pair by a single shifted reference to $w$. Across 1,000 random 64-bit constants, this purely constructive pass cuts mean total ops by **35.1%** (41.25 $\to$ 26.77) and mean add/sub ops by **34.6%** (20.38 $\to$ 13.32).

3. **Step B — Constructive Recursive Factoring & Odd-Kernel Peeling:**
   - **Power-of-two factoring:** Strip trailing zeros $c = 2^k \cdot m$ ($k = \mathrm{ctz}(c)$) via $c \bmod 2 = 0$.
   - **Primitive $2^j \pm 1$ recognition:** Directly test bit-identities $((m + 1) \,\&\, m) = 0$ and $((m - 1) \,\&\, (m - 2)) = 0$.
   - **Multiplicative divisor factoring:** Loop over $j \in [2, 31]$ computing $a = 2^j \pm 1$; whenever $a < m$ and $m \bmod a = 0$, recursively synthesize $m / a$ and apply one shift-add/sub stage. For composites such as $105 = 7 \cdot 15$ or $465 = 15 \cdot 31$, this produces 4-op (2 add/sub) DAGs that strictly beat plain NAF.
   - **1-step odd-kernel peeling:** Factor $m = (q \ll k) \pm 1$ whenever $q$ admits a primitive $2^j \pm 1$ factor (e.g., prime $73 = (9 \ll 3) + 1$, prime $137 = (17 \ll 3) + 1$).

4. **Two's-Complement Negation Duality:**
   Synthesize $-c \pmod{2^{64}}$ and emit `sub(0, dag(-c))`, capturing negative constants (e.g., `-7`, `-43`) symmetrically.

### 2.3 Step C — Universal 64-Bit Linear Evaluation Certificate

**Theorem 2 (Ring Linearity over $\mathbb{Z}_{2^{64}}$):** Let $G = (V, E)$ be a topological DAG over `{MD_ZERO, MD_INPUT, MD_SHL, MD_ADD, MD_SUB}` with every shift $0 \le s < 64$. Define $k_i \in \mathbb{Z}_{2^{64}}$ inductively:

$$k_{\text{ZERO}} = 0, \quad k_{\text{INPUT}} = 1, \quad k_{\text{SHL}(u,s)} = k_u \cdot 2^s \bmod 2^{64}, \quad k_{\text{ADD}(u,v)} = (k_u + k_v) \bmod 2^{64}, \quad k_{\text{SUB}(u,v)} = (k_u - k_v) \bmod 2^{64}.$$

Because $(\mathbb{Z}_{2^{64}}, +, -)$ is an abelian ring in which left-shift by $s < 64$ is exact multiplication by $2^s$, structural induction proves $\forall i \in V,\; \forall x \in \mathbb{Z}_{2^{64}},\; v_i(x) \equiv k_i \cdot x \pmod{2^{64}}$. Therefore:

$$k_{\text{root}} \equiv c \pmod{2^{64}} \iff \forall x \in \{0, \dots, 2^{64}-1\},\; \mathrm{eval}(G, x) \equiv c \cdot x \pmod{2^{64}}.$$

Checking this certificate requires **$O(|V|)$ integer operations** (microseconds) and gives a **universal proof over all $2^{64} \approx 1.84 \times 10^{19}$ inputs** — completely eliminating sampling or boundary testing as a soundness mechanism.

### 2.4 Hardware Cost Honesty (`prefer_over_mul`)

Not every shift-add-sub DAG beats hardware `imul`. Using latency-aware score $\mathrm{score} = 2 \cdot \#\text{add/sub} + \#\text{shift} + \text{depth}$ against a hardware `imul` threshold (`hw_mul_score = 9`), Engine 1 selects the DAG for low-cost constants (`0, 1, 2, 3, 5, 7, 9, 15, 17, 24, 31, 127, 255, 4095, 0x100000001, -1, -7`) and honestly flags `prefer_over_mul = 0` for dense constants like `0x9E3779B97F4A7C15` (28 ops, depth 8), where native `movabs + imul` wins.

---

## 3. Engine 2 — Constructive Bitwise Normal Forms & Carry-Automaton Bisimulation

### 3.1 Pure Bit-Parallel Expressions: Bit-Slice Independence Theorem

Let $e(x, y, z)$ be any expression over $k \le 3$ 64-bit variables composed of bit-parallel primitives `{band, bor, bxor, bnot}` and uniform constants `{0, ~0}`.

**Theorem 3 (Bit-Slice Independence):** Because each bit-parallel primitive acts identically and independently on every bit lane $b \in \{0, \dots, 63\}$, the entire semantic behavior of $e$ over $(\mathbb{Z}_{2^{64}})^3$ is completely determined by its **8-bit Truth Vector** $T(e) \in \{0, \dots, 255\}$ evaluated on the 8 canonical 1-bit triples $(x_r, y_r, z_r)$ for row $r = x + 2y + 4z \in \{0..7\}$:
$$T(0) = \texttt{0x00}, \quad T(\sim 0) = \texttt{0xFF}, \quad T(x) = \texttt{0xAA}, \quad T(y) = \texttt{0xCC}, \quad T(z) = \texttt{0xF0}.$$
Hence:
$$\forall x, y, z \in \mathbb{Z}_{2^{64}},\; e_1(x,y,z) = e_2(x,y,z) \iff T(e_1) = T(e_2).$$
This yields an **$O(1)$ universal proof over $2^{192} \approx 6.28 \times 10^{57}$ input states**, and when $T(e_1) \neq T(e_2)$ immediately constructs a distinguishing counterexample from $\mathrm{ctz}(T(e_1) \oplus T(e_2))$.

### 3.2 Constructive Synthesis Without Lookup Tables or Rules

Given $T(e)$, Engine 2A synthesizes a compact canonical DAG using purely algebraic decompositions over the supplied primitives:

1. **Fast Reed-Muller / Zhegalkin Transform (ANF):** Three butterfly XOR stages compute the exact $\mathbb{F}_2[x,y,z]$ polynomial representation of $T(e)$.
2. **Exact 0/1/2-Op & Depth-2 3-Op Primitive Basis Decomposition:** Applies supplied primitives directly to the 5 Level-0 wires (`0, ~0, x, y, z`) to recover all 0-op, 1-op, 2-op, and balanced depth-2 3-op functions (instantly deriving `x ^ x == 0`, `(x | y) ^ (x & y) == x ^ y`, `(x & y) | (x & ~y) == x`, and De Morgan `~(~x | ~y) == x & y`).
3. **Constructive Cofactor Algebra over each split variable $v \in \{x, y, z\}$** (with exact $\le 2$-op 2-variable cofactor synthesizer `synth_2var_exact`):
   - **Positive Davio:** $f = f_0 \oplus (v \land (f_0 \oplus f_1))$ — directly derives branchless MUX `(x & z) | (y & ~z) == y ^ ((x ^ y) & z)` (3 ops instead of 4, saving both an op and a register) and 4-op optimal `maj(x, y, z)`.
   - **Negative Davio:** $f = f_1 \oplus (\neg v \land (f_0 \oplus f_1))$.
   - **Monotone-OR / Monotone-AND:** Whenever $f_0 \le f_1$ pointwise ($f_0 \land \neg f_1 = 0$), $f = f_0 \lor (v \land f_1)$ and $f = f_1 \land (v \lor f_0)$ (and symmetrically when $f_1 \le f_0$).
   - **Shannon Expansion & Complement Duality:** $(v \land f_1) \lor (\neg v \land f_0)$ and $\neg \mathrm{synth}(\neg T)$.

Every synthesized candidate is independently re-evaluated via `bit_eval_truth_vec` and accepted only when $T(e_{\text{synth}}) = T(e_{\text{input}})$.

### 3.3 Carry-Propagating Arithmetic-Bitwise Laws: 1-Bit Mealy DFA Bisimulation

Pure bit-slice independence breaks as soon as carry-propagating arithmetic (`+`, `-`, unary `-`) or shifts (`<< 1`) enter the expression, because bit $b$ depends on lower bits $0 \dots b-1$. However, every operation in `{0, 1, ~0, ~, &, |, ^, +, -, neg, << 1}` is a **synchronous LSB-to-MSB finite-state Mealy transducer**:

- `band, bor, bxor, bnot, 0, ~0, var`: 0 state bits (pure combinational).
- `add`: 1 carry bit $c \in \{0, 1\}$ ($c_0 = 0$; $o = a \oplus b \oplus c$, $c' = \lfloor(a+b+c)/2\rfloor$).
- `sub`, `neg`: 1 borrow bit $br \in \{0, 1\}$ ($br_0 = 0$; $o = (a - b - br) \bmod 2$, $br' = [a - b - br < 0]$).
- `shl1`: 1 delay bit $d \in \{0, 1\}$ ($d_0 = 0$; $o = d$, $d' = a$).
- `1`: 1 global `at_lsb` bit (init $1$, transitions to $0$ after bit 0).

**Theorem 4 (Finite Carry-Automaton Bisimulation):** Form the synchronous product automaton $M_1 \times M_2$ with initial state $q_0$. Perform exact BFS over all reachable states $q \in Q_{\text{reach}}$ and all 8 input bit-triples $(x_b, y_b, z_b) \in \{0, 1\}^3$:
- If $\forall q \in Q_{\text{reach}},\; \forall u \in \{0,1\}^3,\; \lambda_1(q, u) = \lambda_2(q, u)$, then $E_1(x,y,z) = E_2(x,y,z)$ holds **universally for ALL bit-widths $W \ge 1$** (including all $2^{192}$ 64-bit input triples).
- If any reachable $(q, u)$ exhibits $\lambda_1(q, u) \neq \lambda_2(q, u)$, unwinding the BFS parent pointers emits the **exact minimal-bit distinguishing counterexample** $(x, y, z)$.

In practice, classic identities (`x + y == (x ^ y) + ((x & y) << 1)`, `-x == ~x + 1`, `x - y == x + ~y + 1`, `(x + y) + z == x + (y + z)`) visit only **1 to 6 reachable states** (8–48 transitions).

---

## 4. Engine 3 — Constructive Affine Loop & Vectorization Discovery

Engine 3 derives legal SIMD vectorization plans directly from loop structure and Engine 2's algebraic provers — with **zero hardcoded loop templates**:

1. **Affine Index Extraction:** Evaluates each array subscript AST over loop index $i$ and loop-invariant constants into $a \cdot i + b$. Non-linear subscripts (e.g., $i \cdot i$) fail closed (`valid = 0` $\implies$ `SCALAR_ONLY`).
2. **Diophantine Cross-Iteration Dependence Distance $d$:**
   - **Uniform stride ($a_1 = a_2 = a \neq 0$):** Solves $a i_1 + b_1 = a i_2 + b_2 \implies d = (b_1 - b_2)/a$. If $(b_1 - b_2) \bmod a \neq 0$ (e.g., `A[2i]` vs `A[2i+1]`), residue classes are **provably disjoint** ($d = 0$). Otherwise, loop-carried RAW/WAW distance $d > 0$ restricts legal SIMD widths strictly to $W \le d$; read-before-write WAR anti-dependences remain SIMD-safe when statement order confirms load precedes store.
   - **Non-uniform stride ($a_1 \neq a_2$):** Applies the Diophantine GCD test $g = \gcd(|a_1|, |a_2|)$. If $(b_1 - b_2) \bmod g \neq 0$ (e.g., `A[4i]` vs `A[2i+1]`), accesses are provably disjoint; otherwise Engine 3 fails closed (`REFUSED_NON_UNIFORM_DEP`).
3. **Zero-Template Monoid Derivation for Reductions:**
   - Bitwise reductions (`band`, `bor`, `bxor`): Engine 3 calls **Engine 2A** to prove $(x \oplus y) \oplus z = x \oplus (y \oplus z)$ universally and discovers the identity element ($0$ or $\sim 0$) by checking $T(x \oplus e) = T(x)$.
   - Arithmetic reductions (`add`, `sub`): Engine 3 calls **Engine 2B (Carry-DFA)** to prove or refute associativity universally (`add` is proved associative with identity $0$; `sub` is refuted with counterexample $(0,0,1)$ and rejected!).
   - Order reductions (`min`, `max`): Universally proved over the 27 triples of the 3-element total order lattice $\{0, 1, 2\}$.
   - Affine linear recurrences (`acc = m * acc + f(i)`): Classified as `AFFINE_PREFIX` via the associative $2 \times 2$ affine composition monoid $(m_2, b_2) \circ (m_1, b_1) = (m_2 m_1, m_2 b_1 + b_2)$ (matching Zag's `affine_loop.zag`).

---

## 5. Comparison Against Competing Compiler Optimization Paradigms

| Dimension | Wave 8B Constructive Derivation | E-Graphs (Equality Saturation) | Classical Term Rewriting | SMT Solvers (Z3 / Bitwuzla) | Enumerative Superoptimization |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Hand-authored rules needed** | **0** | Tens–hundreds | Hundreds | 0 (for checking), external for synthesis | 0 (grammar only) |
| **Compile-time complexity** | $O(\log^2 c)$ / $O(1)$ / $O(\|Q\|)$ | Exponential worst-case (needs timeouts/fuel) | $O(N \cdot \|R\|)$ (phase-ordering sensitive) | NP-/PSPACE-hard (bit-blasting) | Exponential in instruction count |
| **64-bit universal soundness** | **Exact algebraic certificates** | Sound iff rules are sound | Sound iff rules are sound | Exact (when it terminates) | Exact only if paired with SMT/DFA |
| **Novel constants / formulas** | Handles arbitrary 64-bit $c$ and all 256 3-var Boolean fns natively | Fails unless matching rules exist | Fails unless rule exists | Slow for synthesis | Infeasible beyond ~4–6 ops |
| **Global op-count optimality** | Optimal for simple classes; bounded gap on hard DAGs (see §6) | Optimal modulo rule set & saturation | Not guaranteed | Optimal with CEGIS loop (very slow) | Proven optimal within grammar/bound |

---

## 6. Honest Research Boundary: Where Constructive Derivation Ends & Residual Search Begins

In accordance with Zag's scientific standard (`docs/IMPLEMENTATION_CHOICE.md`), we explicitly separate what constructive derivation solves completely from where residual search remains genuinely unavoidable:

1. **3-Variable Boolean DAG Optimality (Exact Measured Gap):**
   Across all 256 3-variable Boolean functions over `{NOT, AND, OR, XOR}`, Wave 8B's purely constructive Engine 2A (zero lookup table, zero search) achieves a mean of **3.176 ops** vs. an offline tree-BFS oracle mean of **3.086 ops**:
   - **230 / 256 (89.8%)** match or beat tree-BFS (3 functions strictly beat tree-BFS by 1 op thanks to DAG node sharing in Davio/cofactor circuits).
   - **26 / 256 (10.2%)** sit exactly **+1 op** above the tree-BFS minimum (max gap = 1 op, max ops = 6).
   *Conclusion:* Pure algebraic cofactor decomposition covers ~90% of 3-var Boolean space optimally in microseconds; closing the final 1-gate gap on the remaining 10% (or exploiting multi-output shared sub-DAGs) genuinely requires bounded DAG search or an offline-proven table (such as Zag's `logic_dag_catalog.zag`).

2. **Arbitrary-Constant Optimal Addition-Subtraction Chains:**
   Finding the globally minimum-length addition-subtraction chain for an arbitrary integer $c$ is a classic hard combinatorial problem. NAF + horizontal CSE + $2^j \pm 1$ factoring cuts random 64-bit constant op count by **35.1%** constructively in $O(\log^2 c)$, but does not prove global chain-length optimality over all arbitrary intermediate multipliers (e.g., $43 = 45 - 2$ vs. $43 = 3 \cdot 14 + 1$ vs. NAF).

3. **Higher-Arity & Non-Regular Domains:**
   - For $k \ge 5$ Boolean variables, truth vectors have $2^k$ bits and exact synthesis enters exponential territory; constructive ANF/BDD factoring degrades gracefully to heuristics while exact optimality requires SAT/CEGIS search.
   - Non-linear arithmetic (integer division/modulo by variables, variable shift amounts, floating-point rounding/NaNs) leaves the finite-state Mealy automaton class (multiplication of two *variables* $x \cdot y$ is not finite-state in bit-serial streaming, because partial products require $O(W)$ state bits).
   - Multi-dimensional coupled polyhedral loop nests (skewing, tiling, unimodular transforms) require integer linear programming / polyhedral scheduling beyond 1D affine Diophantine distance analysis.

### Recommended Unified Zag Architecture

Use **Wave 8B Constructive Derivation as the fast, zero-rule foreground path** (producing universally certified optimizations in microseconds), paired with **bounded residual search / precomputed verified catalogs** strictly when an admissible lower bound $L < U$ shows provable headroom under the target hardware cost model.

---

## 7. Local Experimental Verification Summary

All algorithms in `selfhost/freedom_derive.zag` were mirrored 1-to-1 and executed locally via `/workspace/verify_wave8b.py`:

| Verification Suite | Scope | Universal Proof Pass Rate | Concrete Differential Check | Measured Wall Time | Key Quantitative Finding |
| :--- | :--- | :---: | :---: | :---: | :--- |
| **Engine 1 (Held-Out Constants)** | 31 64-bit constants (primes `43, 73, 127, 137, 65521`, `0x9E3779B97F4A7C15`, composites `105, 465, 1071`, negatives `-1, -7, -43`) | **31 / 31 (100%)** | **31 / 31 (100%)** (10 probes/const) | 21.12 ms | All 31 certified mod $2^{64}$; `105` & `465` win via `factor-peel-dag` (4 ops); `1071` & `45` via `naf-cse-dag` (4 ops); `127, 255, 4095, 0x100000001, -7` in 2 ops; `-1` in 1 op. |
| **Engine 1 (Random 64-bit Stress)** | 1,000 random $u64$ constants | **1,000 / 1,000 (100%)** | **1,000 / 1,000 (100%)** (5 probes/const) | 1,708.27 ms (1.71 ms/const) | Mean total ops cut **41.25 $\to$ 26.77 (-35.1%)**; mean add/sub cut **20.38 $\to$ 13.32 (-34.6%)**. |
| **Engine 2A (Exhaustive 3-Var Boolean)** | **100% of all 256** 3-var Boolean functions | **256 / 256 (100%)** | **256 / 256 (100%)** (64-bit probes) | 297.74 ms (1.16 ms/fn) | Mean **3.176 ops** (vs 3.086 tree-BFS oracle); **230/256 (89.8%)** match or beat tree-BFS; max gap +1 op; MUX reduced 4 $\to$ 3 ops; MAJ reaches 4-op global minimum. |
| **Engine 2B (Carry-DFA Bisimulation)** | 7 positive identities + 2 negative refutations | **9 / 9 (100%)** | Exact state-space bisimulation | 6.27 ms | All 7 identities proved for ALL $W \ge 1$ in **1–6 reachable states** (8–48 transitions); both invalid laws refuted with exact minimal counterexamples (`(1,1,0)` and `(0,0,1)`). |
| **Engine 3 (Affine Loop & Vectorization)** | 17 held-out loop patterns (maps, GCD disjoint/conflict, RAW/WAR, 7 reductions, affine LCG, non-affine) | **17 / 17 (100%)** | Monoids proved via Engine 2A/2B | 7.89 ms | Zero hardcoded loop templates; `add`/`bxor`/`band`/`bor`/`min`/`max` monoids & identities derived automatically; `sub` refused by Carry-DFA; non-affine `A[i*i]` fail-closed. |
