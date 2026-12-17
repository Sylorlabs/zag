# Synthetic device placement

Run `bash run_placement.sh` from this directory. It compiles the pure selection
model with the adjacent Zag compiler and runs the deterministic checks. The
program prints the number of failed rows (zero on success). On failure it
first prints each failing row's zero-based index and exits with status 1.

The model compares a baseline and one specialized candidate. Each has an
up-front compile cost and per-call launch, transfer and compute costs, all
in synthetic ticks. The total is compile + N × (launch + transfer + compute).
The example baseline costs 10 ticks per call and the specialized candidate
costs 20 ticks to compile plus 5 per call. Four calls tie and retain the
baseline. Five calls favor specialization. The model charges compile cost
once per selection horizon and assumes the resulting variant remains cached
throughout that horizon.

A candidate is feasible only when supported, semantically proved, matched
to the required device, driver and IR identities, and within the byte budget.
Identity values are bounded integer stand-ins for exact identities. The
proof flag represents evidence supplied by a trusted caller. This model
does not generate or verify proofs. It does not execute GPU work, measure
performance, compile kernels or manage a real cache. When both candidates
are feasible, ties favor the baseline. When only one is feasible, it wins.
When neither is feasible, the result is 2. Invalid input returns -1, baseline
0 and specialization 1.

Inputs for counts, costs, byte sizes, budgets and identity tokens must be
in [0, 100000], with N strictly positive. Validation precedes cost arithmetic.
The largest possible total is 100000 + 100000 × 300000 = 30000100000,
which fits in i64. Tests cover reuse, ties, unsupported candidates,
changed identities, missing proof, budget limits, unavailable baseline,
and invalid bounds.
