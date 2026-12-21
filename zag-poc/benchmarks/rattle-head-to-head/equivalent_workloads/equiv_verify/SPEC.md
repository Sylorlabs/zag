# Equivalent Workload 3: Equivalent Proof-Checking & Algebraic Verification Suite (`equiv_verify`)

## Purpose

Timing Anthropic's AnTT on bundled Mathlib/cubical proofs against unrelated Zag proof kernels cannot establish which language verifies equivalent programs faster. This workload pins **six identical mathematical proof obligations** that arise directly in systems verification and optimizing compilers (modular arithmetic, strength reduction, bitwise identities, overflow-free midpoint, Barrett reduction, and loop-invariant bounds safety).

Every implementation MUST check all six obligations and produce the exact same deterministic 48-bit witness digest (`DIGEST=31920043327567`).

---

## The 6 Identical Proof Obligations

1. **Commutativity & Associativity of Modular Addition**:
   - Exhaustive check over $M_2 = 251$ (`251 × 251 = 63,001` pairs):
     $(a + b) \bmod M_2 = (b + a) \bmod M_2$ and $((a + b) \bmod M_2 + c) \bmod M_2 = (a + (b + c) \bmod M_2) \bmod M_2$ with $c = (37a + 17b) \bmod 251$.
   - Strided full-domain check over $M_1 = 65521$ (`step = 257`, `255 × 255 = 65,025` pairs) with $c = (3a + 5b) \bmod 65521$.

2. **Distributivity & Constant-Multiply Shift-Add Equivalence**:
   - Exhaustive over $x \in [0, 65535]$ plus large boundary witnesses $\{10^6, 10^9+7, 2^{40}-1\}$:
     - $x \cdot 13 = (x \ll 3) + (x \ll 2) + x$
     - $x \cdot (b + c) = x \cdot b + x \cdot c$ with $b = (7x + 13) \bmod 1024$, $c = (11x + 29) \bmod 1024$.

3. **Bitwise Absorption & Involution**:
   - Exhaustive over all 8-bit pairs `[0..255] × [0..255]` (`65,536` pairs) plus 60-bit structured bit-pattern witnesses (`0`, `1`, `0x555...`, `0xAAA...`, `0xFFF...`, `0x123456789ABCDEF`):
     - $(x \oplus y) \oplus y = x$
     - $x \mathbin{\&} (x \mathbin{|} y) = x$
     - $x \mathbin{|} (x \mathbin{\&} y) = x$

4. **Overflow-Free Midpoint Identity**:
   - Exhaustive over `[0..511] × [0..511]` (`262,144` pairs) plus large non-negative witnesses $\{10^9, 2^{40}, 2^{60}-1\}$:
     - $(a \mathbin{\&} b) + ((a \oplus b) \gg 1) = \lfloor (a + b) / 2 \rfloor$
   - Overflow boundary witness at $a = b = 2^{62} - 1 = 4611686018427387903$ (where $a + b$ overflows signed `i64`):
     - $(a \mathbin{\&} b) + ((a \oplus b) \gg 1) = a$.

5. **Adler-32 Barrett `mod 65521` Equivalence over `[0, 1481280]`**:
   - Complete finite-domain proof over ALL `1,481,281` integers $x \in [0, 1481280]$ (the exact RFC 1950 `NMAX = 5552` `s1` accumulator domain):
     - `barrett_mod65521(x) == x % 65521` and $0 \le \text{barrett\_mod65521}(x) < 65521$.

6. **Loop-Invariant Bounds Safety for Linear Buffer Scan**:
   - Constructive induction check across buffer sizes $N \in \{0, 1, 2, 15, 16, 255, 256, 5552, 65536\}$:
     - Base: $0 \le i_0 \le N$
     - Step: $0 \le i < N \implies 0 \le i < N$ (in-bounds access), $0 \le i + 1 \le N$, and termination measure $0 \le N - (i + 1) < N - i$
     - Exit: $i = N$.

---

## Witness Digest & Output Contract

Each obligation produces an integer witness accumulator `c_k` folded into a 48-bit digest (`MASK48 = 281474976710655`):
```text
digest = (digest * 131 + (c_k & 281474976710655) + 1) & 281474976710655
```

- **Ground-Truth Golden Digest (Python Verified)**: `31920043327567`
- **Required Stdout Line** (default / `--verify` / `--bench <iters>`):
  ```text
  WORKLOAD=equiv_verify OBLIGATIONS=6/6 VERIFIED=1 DIGEST=31920043327567
  ```
- **Honest Verification Note**: Constructive exhaustive/witness checking in `equiv_verify.zag` / `.cpp` proves finite-domain obligations completely (e.g. all `1,481,281` values in Obligation 5) and checks dense/boundary witnesses on unbounded integers, whereas Rattle/AnTT's `omega` tactic proves universally quantified $\forall x : \mathbb{N}$ theorems symbolically over all natural numbers. See `docs/WAVE10_RATTLE_EQUIVALENT_METHODOLOGY.md` for the explicit strength comparison.
