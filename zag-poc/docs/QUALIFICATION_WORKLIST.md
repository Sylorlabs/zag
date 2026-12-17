# Qualification worklist

A check is closed only with evidence tied to the candidate revision. Keep the [release boundary](SUPPORT.md) and [implementation decisions](IMPLEMENTATION_CHOICE.md) alongside these tests. The worklist is broader than the current feature branch.

| Work | Evidence needed before closing |
| --- | --- |
| Exact circuit catalog | Regenerate, replay all 256, verify minimality independently, reject damaged records and enumerate all 6,561 partial specifications. |
| Derive choices from source | Advice and opt-in native build on real expressions. Exercise repeated uses, edit invalidation, type errors, unsupported constructs and cache isolation. |
| General substitution | Extend the per-bit proof to multi-region uses, pinned choices, ownership, ordering and effects. Prove combinations jointly or revalidate after each accepted replacement. |
| Algorithm changes | Prove or refuse rolling sums under the actual arithmetic policy, including saturation, traps and aliasing. Compare work, scratch space and runtime on hidden inputs. |
| Compiler responsiveness | Compare full edit paths with and without reuse. Verify accelerated hash and origin lookup against scalar references. Profile remaining costs before widening the cache. |
| Incremental compilation | Preserve per-declaration semantic results and relocatable code. Check transitive invalidation after body, signature, effect, layout, import, compiler and target changes against clean authoritative builds. |
| Script and agent experience | Surface inferred decisions and unresolved requirements. Require a reversible path to explicit code. Test model-independent correctness, failed edits and time to first verified solution. |
| CPU and GPU placement | Check artifacts, timing, storage and identity changes. Execute real workloads on eligible devices. Verify results and fallback after cache eviction, target migration and driver changes. |
| Native correctness | Exercise every integer width, signed and unsigned text conversion, semantic conformance, ABI and memory contracts. Rebuild through a byte-identical fixpoint. |
| Real projects | Repeat CAD, streaming, text, numerical and systems workloads with reference outputs. Record time distributions, memory and unsupported cases alongside independent controls. |
| Release | Run the full target and Script suites on the projected merge. Resolve duplicate, conflicting and unrelated changes. Preserve unique commits. Only then reconcile remote branches and publish an evidence-backed scope. |

A local proof for one expression family says nothing about optimal speed on every machine. A passing synthetic selector cannot certify a driver. A passing host bootstrap does not qualify another operating system.
