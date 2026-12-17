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

## Research decisions after the first run

[Run the experiments](../experiments/choice/README.md) for the implementation, minimum-cost argument and observed limitations. The Boolean example supports a concrete compiler design. A function body alone does not describe its optimization opportunities. The consumers carry information about which answers can affect the program.

### What to implement next in the compiler

Start in an explicitly requested advice mode. Lower one pure, total, single-result bitwise region with at most three independent Boolean inputs per bit lane. Treat unknown calls, exported results, escapes, aliasing, volatile access, exceptions, cross-lane operations and unmodeled effects as observation boundaries. A flag promising purity alone cannot rule out a trap. Require a checked argument for every relaxed row. Accept full preservation when there is no such argument.

1. Evaluate the existing region on all eight rows. Propagate its forced-zero and forced-one alternatives through the supported uses in lockstep. Use only proven reachability constraints. Union the differences seen at the boundary.
2. Query the offline catalog with the required output bits and observation mask. Charge the original graph only for nodes actually removed. A shared node that survives elsewhere saves nothing. Rebuild the selected graph in typed IR and independently replay the observation certificate before offering it.
3. Give the agent the original source span, assumption dependencies, procedure version, full reference table, observed rows, chosen recipe, required target features, objective, baseline cost and residual uncertainties. Changing a caller invalidates its mask. A change to driver cost does not invalidate the Boolean identity.
4. When the region has multiple outputs, search them together or freeze all other outputs while proving one substitution at a time. Two changes independently invisible in the original context can become visible together. If the observer is a AND b and both originally equal zero, either alone may become one. Changing both is wrong. Recompute after each accepted change.
5. Compare end-to-end code from the ordinary CLI on unseen workloads. Gate-count optimality is an explanation. Actual backend choice needs a target model, register pressure, emitted-code validation and timing. Lowering must remain optional until its behavior is checked through native execution.

### Fast path and resource policy

Precompute the small table when building the toolchain. Cache semantics independently from rankings. For a three-input contract the complete result table needs only eight bits and so does the mask. Canonicalize required bits by clearing unobserved rows. There are only 6,561 distinct queries. A direct array with one byte per answer would take 6,561 bytes plus recipes. Benchmark this against scanning 256 recipes before adding complexity to the compiler. Embed only selected code in the application.

For larger regions, use a lower bound L and a feasible cost U in the same units. Equality proves optimality only for the search domain and cost model. For positive L, (U−L)/L bounds the relative gap. With L=0 report an absolute gap. If a solver stops early, report the incumbent and bound separately. Prune a branch only with an admissible bound, never a noisy hardware estimate. Keep latency and byte-size alternatives when neither dominates. A cost estimate may order the search. It cannot authorize an incorrect implementation.

A program with repeated work can afford specialization if the time saved exceeds the full setup cost. For baseline cost b, specialized cost s including per-use transfers, and additional setup K ≥ 0, a strict win needs N(b−s)>K. With b>s the earliest winning integer count is floor(K/(b−s))+1. If b≤s it cannot win on time for nonnegative K. Use conservative estimates when frequency is uncertain. Respect a storage cap across the entire application, including metadata, temporary files and replacements. The two-candidate experiment covers a single choice only. A production cache must reserve space transactionally and allow a zero-byte persistent policy.

Ship portable semantics and required capability declarations once. Build a legal baseline on each supported host. Keep a small adapter for process startup, memory, I/O, windowing and device submission. A portable computation cannot create a missing OS service. Treat driver caches as local and disposable. Revalidate compatibility and rebuild after identity changes. Keep native ISA paths optional. Test on real hardware before making claims about superiority to a vendor stack.

### Measurements that decide whether this ships

The ordinary CLI edit test found slower cache hits. Profile the full path before adding another cache. Check the same valid and invalid edits with and without reuse, including caller-only edits that revoke permissions. Check byte-identical clean builds where required. Keep a foreground budget, explicit deep mode, full diagnostics and a reproducible pinned build. A release must work with an empty cache.

Use the unmodified CAD workload alongside streaming aggregation, branch-heavy search, UTF-8 parsing, real-time audio blocks and an independent research workflow that learns a rule from examples and validates it on withheld data. Record outputs and refusal cases first. Separate equal algorithms, idiomatic implementations and best tuned versions. Publish the exact tools, options, source hashes, memory peaks and build costs. Randomize paired execution order and reserve holdouts before tuning. Report losses, confidence intervals and the fastest correct external control. For agent trials, hold model, context, attempts and task fixed. Measure time to the first independently correct patch, token use, regressions and unnecessary code.

### Release responsibility

Before merging a release, identify a versioned scope and freeze the candidate. Reconcile stacked, duplicated, unrelated and conflicting changes by content. Test the candidate on the exact merge result with a reproducible bootstrap, negative tests, Script gates, native platform evidence and real applications. Preserve a rollback point. Verify every branch against the final remote tip and check dependencies, open work, protection and automation references before pruning. A clean branch list is not a release criterion.
