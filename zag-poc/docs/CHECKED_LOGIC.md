# Checked choices in ordinary Zag and Script

Use a rebuilt compiler. Both modes are opt-in. No background planner is required. To see how a caller can make a cheaper implementation legal, save this as vote.zag.

```zag
fn voter(x: i32, y: i32, z: i32) i32 {
    let v: i32 = ((x & y) | (x & z)) | (y & z);
    return v & (x ^ y);
}
fn main() i32 { return voter(170,204,240); }
```

```bash
./znc check vote.zag --strict --advise-logic
./znc vote.zag --optimize-logic --logic-only=voter -o vote
```

When x and y differ, z decides the vote. When they agree, the final AND hides it. The compiler can therefore use `z` for the local v and retain the rest of the computation. Both builds exit with 96. Change the return to just v and the permission disappears. The full vote still admits a four-gate implementation.

## Control and evidence

Advice leaves the source alone. A build applies the selected expressions in memory for that invocation. Omit the optimization flag to compile the original implementation. To take over a choice, copy the reported `expression` into the named initializer, return expression or entire body. For `binding=body`, replace the body with a single return of that expression. Recheck after edits. An initializer recommendation can depend on all of its uses.

Use `--logic-only=NAME` with either flag to require exactly one improvement in the named root function. An unknown or ineligible name fails the command. Without a selector the compiler considers every eligible root function. Imported definitions stay untouched. The same flags work for a Script module starting with `script;`. Omit `--strict` for Script. Ordinary builds retain their default behavior.

Read the final `suggestions` or `replacements` count. Candidate lines include the name, declaration line, region, original and chosen tables, care mask, source operator count, minimum gate count, recipe, expression and verified function output table. Table bit i describes row x + 2y + 4z in parameter order for one bit position. Wire 0 is zero, wire 1 is reserved, and wires 2 through 4 are the parameters. Gate k produces wire 5 + k. Each recipe number is 100 × operation + 10 × left + right for AND (0), OR (1) and XOR (2). Operator count alone cannot predict CPU latency.

## What is proved

The grammar admits three distinct named i32 parameters, an i32 return, no type parameters or captures, up to 16 distinct initialized i32 locals and a final return. Expressions admit those identifiers, zero and bitwise AND, OR and XOR with bounded nesting. Calls, effects in expressions, shadowing, casts, arithmetic, assignment and control flow are outside the grammar.

All eight input rows characterize each output bit for every i32 triple. For a single local the compiler forces every use to zero and then every use to one. XOR of the resulting output tables gives the exact care mask. This minimizes the initializer with the consumer fixed. With two or more locals the compiler evaluates them in order and minimizes the entire function as a single region. It checks the final observed value jointly. A direct return also uses a full mask.

Every admitted operation preserves zero, so exactly 128 truth tables are possible. The offline [tree generator](../experiments/choice/trees.awk) combines lower-cost trees in order of total cost. The [independent check](../experiments/choice/verify.awk) explores sets of available wires, allowing shared intermediates. All 128 minima agree. Four tables need zero gates, nine need one, 27 need two, 67 need three and 21 need four. This is a complete result for this three-input basis with literal zero. The [separate 256-function experiment](../experiments/choice/README.md) also allows all-ones.

Each candidate scans at most 128 precomputed records in increasing cost order, replays the witness and reconstructed AST, checks the observed result and requires a strict gate-count improvement. The compiler checks original types, effects and enabled diagnostics before substitution, repeats typed validation after a change, then builds and verifies ZIR. Opt-in builds bypass the machine-code cache and require an edition-2026 Linux x86-64 executable. Other target, object, dynamic, evidence, affine, checked-memory and foreground-transform modes are excluded.

## Run the checks

```bash
bash tests/run_logic.sh
bash tests/run_origin_index.sh
bash tests/run_hash_steps.sh
bash tests/run_unsigned_format.sh
bash tests/run_unsigned_format.sh arm64
bash experiments/choice/gpu/run.sh
bash experiments/choice/edits/run.sh
bash experiments/choice/temperatures/run.sh
```

The logic suite constructs each source function independently in algebraic normal form, requires the compiler to rewrite all 128, then executes the result. The ARM64 command requires native AArch64 Linux or qemu-aarch64. The GPU check verifies compiler artifacts and selection. Physical device dispatch needs separate qualification.
