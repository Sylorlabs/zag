# Let the programmer choose how much to specify

Design record · 2026-12-16 · proposal and experiment plan

A person or an agent should be able to give Zag a short, precise description of a result and get an efficient implementation with inspectable evidence. Writing a more detailed implementation stays possible. The test of success is whether an expert still needs to do that work to beat the compiler. Measure that question on unfamiliar programs.

## Decisions

1. Keep one language and one set of semantics. Retain the Script profile, indentation conveniences, and existing explicit resource boundaries. Let individual expressions delegate choices, including inside otherwise explicit code. Preserve strict modules and the ability to inspect, expand, pin or reject inferred choices. Offer suggestions on request for handwritten code. Never silently edit source.
2. Distinguish missing *intent* from missing *implementation*. A function name and types cannot define a result. Require a reference computation, a complete relation, or enough constraints to derive one. If two meanings disagree, show a distinguishing input and ask for the missing fact. Let a deterministic solver search implementations. A model may propose alternatives but has no authority over correctness.
3. Derive freedom from what callers can observe. Preserve failures, effects, aliasing, lifetime, exact numerical rules, public layout and ordering unless a checked contract allows a change. Keep allocation limits, real-time restrictions and user choices hard. Include control flow and memory traffic when they are protected observations. Unknown facts narrow the search. They never authorize a rewrite.
4. Treat latency, throughput, storage, energy, build time and working memory as different quantities. Minimize a declared objective under explicit limits. Show ties and tradeoffs. Keep proof of behavior, proof of a cost minimum in a finite model, and measured device performance separate. No claim about all programs, fastest hardware execution, or new mathematics follows from a small proof.
5. Require a fast foreground path. Aim for no resident optimizer, no tuning on idle or battery by default, and zero required persistent tuning storage. Precompute reusable solutions during toolchain development when that is cheaper. Use bounded lookup, short demand-driven search and explicit deep runs. A missed deadline preserves an already valid baseline or reports an unresolved obligation. This is a design target. Existing zagd startup policy is unchanged.
6. Pursue algorithm changes as well as instruction selection. Search for less work, less data movement and fewer intermediates. Separate semantic proof reuse from hardware ranking and invalidate only dependent facts. Prove incremental builds against clean builds after edits to bodies, interfaces, effects, layouts and imports.
7. Keep the native compiler independent. C interoperability remains optional. Specialize portable computations at the destination through small host adapters. Retain a tested baseline, defer optional tuning, impose a total byte cap, and make every local variant disposable. Keep hardware drivers and OS services explicit. Defer new platform ports.
8. Judge the language by complete jobs and the time an agent takes to produce correct changes. Include verification failures, unsupported tasks, regressions, startup and peak memory. Compare against independent implementations and holdouts. Publish losses as carefully as wins.

## First experiments

- Synthesize exact Boolean computations from a behavioral specification. Allow unused input combinations only where the contract establishes that freedom. Compare exhaustive minima with handwritten alternatives and execute generated expressions. Investigate table lookup as a substitute for repeated search.
- Derive faster algorithms from the algebra of reusable summaries. Validate against an independent direct implementation and show where the assumptions break.
- Model GPU placement with transfer, startup, reuse and cache limits. Exercise incompatible devices and invalidation without claiming hardware execution.
- Measure ordinary edits and real workloads. Reject a performance comparison if semantics or outputs differ.

## What would change these decisions?

If concise code obscures a resource or failure, expose the choice before promotion. If verification or specialization costs more than the useful work it saves, retain the baseline. If a smaller package cannot preserve required behavior, report the unsupported capability explicitly. If experts consistently win a fair comparison, collect the missing facts and search rules rather than weakening the test.

See [Script boundaries](ZAG_ZAGSCRIPT_BOUNDARY.md), [optimizer scope](ZAGSCRIPT_1_0_SCOPE.md), [planner](ZAGD_ARCHITECTURE.md), [GPU boundary](GPU_COMPILER_DRIVER_BOUNDARY.md) and [support](SUPPORT.md). This proposal changes no release claims.
