# Modular squaring experiment

This lab recognizes `state = (state * state) & (2^k - 1)` under the same
top-level, local-only admission and signed counter guard as the affine
experiment. It also accepts the split spelling that assigns the product
and then masks it. A square combined with an addition, a side effect, an
escaping local, or a change to the loop bound remains on the ordinary
path. The lab branch uses the same experimental command-line switch.

For a positive iteration count, an even starting state eventually reaches
zero modulo `2^k`. If the state has at least one zero low bit, each square
doubles the guaranteed number of zero low bits. After `n` squares it has
at least `2^n` of them, so `ceil(log2(k))` iterations suffice for even
seeds when `k > 0`.

An odd square is 1 modulo 8. If an odd state is already 1 modulo `2^j`,
squaring it preserves that property and adds one guaranteed bit. This follows
from factoring `x*x - 1` as `(x-1)*(x+1)`. Thus at most `max(1,k-2)`
positive steps suffice for odd states. Once the trip count meets both
bounds, the final result is exactly the original seed's parity. Smaller
counts execute the ordinary loop. The separate zero-trip path keeps the
unmasked seed and original counter. A positive transformed path writes
the finished state and exact signed bound to the counter slot.

The zero-bit mask uses the existing affine reduction to the zero ring.
For the rest of the admitted domain, the conservative universal settling
threshold is at most 29 iterations. The optimized runtime path requires no
coefficient table or new data segment.

## Verification

The checked ZIR bridge compiled and ran the new fixture with 1,024
deterministic signed seeds, short and zero trip counts, static loops and
live post-loop counters. It also tested both seed parities across all
4,294,967,295 steps of the signed i32 interval. The existing affine test
and the existing refusal test produced byte-identical executables relative
to the same bridge before this change.

An independent modular exponentiation model covered 130,944 small-domain
cases, 100,000 randomly drawn cases at widths through 31 bits, and 100,000
maximum-trip stability checks. The proof and native fixture use the
ordinary wrapping-integer policy of the edition-2026 experiment.
