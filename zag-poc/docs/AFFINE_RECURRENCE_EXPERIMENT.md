# Affine recurrence experiment

The Linux x86-64 AST bridge can recognize a bounded scalar recurrence and skip
directly to its final state. Build a compiler from this source and enable the
experiment for a standalone edition-2026 Zag executable.

```bash
./znc benchmarks/cases/loop_chain.zag -o /tmp/loop-plain \
  --no-zagd --no-foreground-cache
./znc benchmarks/cases/loop_chain.zag -o /tmp/loop-affine \
  --no-zagd --experimental-affine-loops
/tmp/loop-plain
/tmp/loop-affine
ZNC=./znc bash tests/run_affine_loops.sh
```

The build reports the number of admitted source loops. A runtime trip count
below 32 executes the ordinary loop after a fixed guard cost. The experimental
option bypasses the foreground machine-code cache.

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

The experiment stays on the verified AST bridge. The CLI refuses checked or
sanitized builds, Zag Script, edition 2027, native build receipts, hot reload,
debug emission, linked inputs and other transformation requests. The test
suite checks static and runtime results, a full signed counter range, unchanged
artifacts for unsupported loops, and preservation of an observable body
side effect when the transformation refuses it.
