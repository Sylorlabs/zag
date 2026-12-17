# Can a caller make a four-gate function free?

Yes, for a specific observable contract. Take three votes x, y, z. A majority voter takes four gates in our model. Now suppose the caller uses the vote only when x and y agree. On every row where the result matters, the answer is x. Return x directly. A second caller that can see disagreement removes this freedom for a shared implementation.

These experiments run outside the compiler. They do not recognize arbitrary source or change generated code by default. The first runner actually synthesizes recipes, emits Zag functions, invokes the native compiler and runs them. The supplied caller is modeled by truth tables. Deriving those tables from the compiler's typed IR remains work.

## Reproduce

Run from this directory on Linux x86-64 using Bash, awk and standard shell utilities. Use the compiler built for [PR 57](https://github.com/Sylorlabs/zag/pull/57) in `../../znc`. The reference run used [CI run 49404926221](https://github.com/Sylorlabs/zag/actions/runs/49404926221), Linux artifact 16835351018, ZIP SHA-256 `7cd44d09bfb6d4c2ab38f274af30969376ef78dba059f74129d4c92848121ae5`. The compiler binary hashed to `2aa275e264790b87595c4d7d513465c9185b8270b08c4effb72cf08ee34ffe74`.

```bash
bash run_choice.sh
bash run_windows.sh
bash run_placement.sh
bash run_edits.sh
# Optional external workload
bash run_prism.sh /path/to/PrismStudio
```

To inspect the emitted code without a search or a resident service, run these commands with the checked recipe file.

```bash
awk -v want=232 -v care=255 -f emit.awk recipes.txt
awk -v want=232 -v care=153 -f emit.awk recipes.txt
```

Each input is a byte stored in an i32. The eight bit lanes run independent Boolean computations. Row index is x + 2y + 4z using one bit per input. Bit i of want gives the answer for row i. A clear bit in care explicitly permits either answer on that row. Never supply a smaller mask on a hunch. All eight rows matter by default in an unrestricted use. Verify any regenerated catalog before use.

## Exact minimum

Free wires are false, true, x, y and z. A gate computes two-input AND, OR or XOR at unit cost. Reuse costs zero. There is one output and no memory, effects, branches, hidden inversions or fused instructions. A recipe row gives the output truth table, gate count and one integer per gate. Code 100·op + 10·a + b reads earlier wires a and b, with op 0, 1 or 2 respectively. The first new wire is 5. A zero-gate output names a free wire by truth table.

The generator enumerates programs by increasing length. Every acyclic circuit has a topological order. Swapping commutative operands does not matter. Recomputing an available value cannot improve a minimum, and same-input gates return an existing wire or zero. Thus pruning those cases preserves a shortest program. A five-gate ceiling would be inconclusive on a missing row. The generator rejects an incomplete catalog.

The independent checker uses a different state space. It expands unordered sets of available values breadth first through four gates. Equal sets have exactly the same possible successors because use is free. It verifies each recipe and requires its length to match the first reachable level. For a five-gate witness, absence at every cheaper level supplies the lower bound. Damage tests change an operation, reference an invalid wire and inflate a length.

| Gates | 0 | 1 | 2 | 3 | 4 | 5 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Functions | 5 | 12 | 42 | 112 | 73 | 12 |

The native test executes every function on x=170, y=204, z=240. Those bytes cover all eight rows in parallel. The shipped text recipe file is 4,376 bytes and stays with the experiment. Target applications need only their selected expression. This proof covers the stated basis. A CPU instruction supporting three-input truth tables would change the cost model.

## Deriving freedom

Let R be the reachable rows. Force a pure internal bit to 0 or 1 and observe the caller's output tables A and B. The rows on which the bit matters are

```text
M = R & (A XOR B)
legal(candidate) = ((candidate XOR reference) & M) == 0
```

On each reachable row, a change matters exactly when the two possible observations differ. Combine masks by OR across observable bits and callers. This requires the same forced value at all uses of the bit within one execution. Unknown observers require full preservation. Traps, timing contracts, memory traffic, effects and nontermination require their own arguments. Do not infer their absence from a bit table.

For majority, the reference is 232. The example caller returns (x == y) AND majority. It produces A=0 and B=153. The emitted function returns x, with zero extra gates for the inner operation. The caller still pays for its observation. Adding an unrestricted use restores M=255. The test compares the mask rule to direct execution for 256 × 256 caller table pairs and 256 replacements of this fixed reference, or 16,777,216 checks.

Each of eight rows can require zero, require one or allow both. There are 3^8 = 6,561 partial contracts. Splitting one free row gives two disjoint sets of completions. Their minimum costs combine by taking the smaller. The Zag runner compares that recursion to scanning the ordered catalog for the first matching entry. Across this entire finite family, 4,277 contracts beat assigning zero to every free row, by 7,612 gates in aggregate. Zero-fill is a deliberately simple baseline. This distribution is unrelated to the frequency of patterns in real applications.

## Other experiments

- [Sliding sums](windows.md) checks an algorithm substitution and a counterexample for saturating arithmetic.
- [Device placement](placement.md) models break-even, proof, identity and storage constraints. No physical GPU is used.
- [Edit measurements](edits.md) record the cost of cache hits and misses, including the negative result.
- [CAD workload](prism.md) exercises a separate application's existing native scale test.

For language policy and proposed integration, read [Implementation choices](../../docs/IMPLEMENTATION_CHOICE.md). Exact Boolean synthesis has prior art, including [Percy](https://si2.epfl.ch/~demichel/graduates/theses/winston.pdf#page=146). The purpose here is a reproducible Zag experiment.
