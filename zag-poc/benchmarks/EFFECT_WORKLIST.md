# Dependency-driven effect propagation

The effect checker previously revisited every declaration after any effect row
changed. Declaration order therefore turned a simple call chain into a
quadratic fixed-point computation. The candidate records reverse call edges and
revisits only declarations that read a changed row. It retains increasing
declaration order within each sweep, including the rule that a reader already
visited waits for the following sweep.

The dependency scan covers the same expression and statement shapes as
`body_eff`. It also records the conservative callee-name lookup used by the
`@total` Panic proof for field and indexed calls. An extern seed is installed
before the first rule is evaluated. Duplicate internal function names use the
original full sweep because several declarations can write the same map row.
Ordinary compiler entry points reject those duplicates before effect analysis,
while the fallback preserves direct `analyze` callers.

## Focused result

The benchmark parses a chain ending in an `@io` extern and calls `analyze`.
Only declaration order changes. Times are medians of seven measured executions
after one warm-up on the same AMD EPYC 9V74 host used by the native performance
campaign.

| Declarations | Original forward | Original reverse | Worklist forward | Worklist reverse |
| ---: | ---: | ---: | ---: | ---: |
| 32 | 3.213 ms | 3.681 ms | 3.029 ms | 2.792 ms |
| 128 | 12.136 ms | 5.033 ms | 6.395 ms | 6.149 ms |
| 512 | 163.611 ms | 18.933 ms | 21.528 ms | 20.532 ms |
| 1,024 | 676.202 ms | 37.460 ms | 44.198 ms | 39.371 ms |

At 1,024 declarations, the forward case is 15.3 times faster and declaration
order contributes 1.12 times rather than 18.1 times. The worklist adds graph
construction overhead to small or already favorable inputs.

The normal CLI comparison used the byte-identical compiler artifact produced by
CI for baseline commit `04f68eb9` and a first-generation compiler rebuilt from
this candidate. Each cell is the median of five measured `znc check` executions
after one warm-up. Both compilers used `--no-zagd --no-analyze`; the command's
built-in type and effect checks remain enabled.

| Declarations | Baseline forward | Worklist forward | Baseline reverse | Worklist reverse |
| ---: | ---: | ---: | ---: | ---: |
| 256 | 219.9 ms | 194.0 ms | 197.5 ms | 193.4 ms |
| 512 | 567.3 ms | 432.8 ms | 414.4 ms | 420.9 ms |
| 1,024 | 1,619.6 ms | 963.1 ms | 964.6 ms | 980.1 ms |

The 1,024-declaration forward check is 1.68 times faster end to end. The reverse
case is within 1.6 percent of the baseline. A byte-identical compiler bootstrap
remains a qualification gate for this separate branch.

## Correctness evidence

The candidate and original analyzers produced identical complete effect maps on
1,000 seeded generated graphs. The corpus includes recursion, shuffled source
order, extern Alloc/IO/Panic rows, divisions, and `@total` functions. The joined
candidate output SHA-256 was
`83a8c7165dd95e799469f42a7dd5b7adcca18aa4d7ddca45fecc95c30a2e1625`.

Focused diagnostic comparisons were byte-identical for recursive effect paths,
multiple simultaneous effects, accepted and rejected `@total` examples, and
the E0002 Panic fixture. `selfhost/sema_test.zag` now checks both chain orders,
a recursive cycle, transient Panic clearing after an extern seed, and the
duplicate-name compatibility fallback. The rebuilt normal CLI passed all 8
effect-witness cases, 26 semantic cases, 12 typed-authority cases, and 7
no-artifact error cases.

This optimization changes scheduling only. It does not weaken capability
contracts, remove effect bits, or alter diagnostic traversal.
