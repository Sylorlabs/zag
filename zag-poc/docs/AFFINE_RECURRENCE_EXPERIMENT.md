# Affine recurrence lowering

The Linux x86-64 AST bridge recognizes bounded scalar recurrences in ordinary
static edition-2026 executables and computes their final state directly.

```bash
./znc benchmarks/cases/loop_chain.zag -o /tmp/loop-affine --no-zagd
./znc view benchmarks/cases/loop_chain.zag --level native --no-zagd
/tmp/loop-affine
ZNC=./znc bash tests/run_affine_loops.sh
```

Native inspection reports the number of admitted source loops. A runtime trip
count below 32 executes the ordinary loop after a fixed guard cost. The
foreground machine-code cache distinguishes enabled and disabled lowering.
The existing `--experimental-affine-loops` flag keeps its build report,
cache bypass, and diagnostics for unsupported combinations.

## Admission and proof

The loop starts at the first non-initializer in a function's top-level block.
Its preceding statements may only be non-shadowing explicit `i32` declarations
from literals or available by-value scalars. The loop accepts a strict signed
`i < bound` condition and the induction update `i = i + 1`. The bound is an
`i32` literal or a distinct local slot. The body updates one other `i32` slot
with an affine expression followed by a contiguous low-bit mask. It may spell
that update as one assignment or two. The compiler looks through a bounded
tree of additions, subtractions and affine products. It refuses functions
whose earlier statements can take an address or execute a call, and bodies
with a side effect, early exit or potentially trapping expression. Reading or
taking the address of a result after the loop still sees the source-defined
final value.

Let the mask be `2^k - 1` with `0 <= k <= 31`. Reducing arithmetic in the
i32 wrapping ring to its low `k` bits commutes with addition, subtraction and
multiplication. The compiler computes the two coefficients of the recurrence
`F(x) = a*x + b mod 2^k` recursively from the accepted expression tree.
Composing two affine maps produces another affine map. The composition of
`(a,b)` after `(c,d)` is `(a*c, a*d+b)` reduced modulo `2^k`. Squaring
and composing according to the trip count's bits produces exactly the source
loop's final state. The bounded coefficients make each product and the
following coefficient addition fit in an i64. The unmasked first seed may
use every bit of an i32. Only its low bits affect a positive-trip result.

If the signed starting index is at least the bound, the source performs no
iteration and both slots must retain their incoming values. Otherwise each
increment terminates at or before the signed upper bound, with no overflow.
The trip count is the 64-bit difference `bound - i`, as large as
`4294967295`. The transformed path writes the affine result and the exact
final index. Constant bounds and starting indices permit precomputing the
coefficients. Runtime bounds require logarithmic work.

Affine skip-ahead is established mathematics used for linear congruential
generators. The compiler experiment tests whether it can recover and safely
apply that identity from ordinary typed source with runtime inputs.
[Example derivation](https://www.afs.enea.it/software/libnag/nagdoc_fl24/pdf/G05/g05intro.pdf)

The verified AST bridge owns this transform. Checked and sanitized builds,
Zag Script, edition 2027, native build receipts, hot reload, debug emission,
linked inputs, and explicit vectorization or semantic transform requests retain
their existing lowering. The suite checks static and runtime results, a full
signed counter range, cold and warm cache output, and retention of observable
side effects in loops outside the admission rules.
