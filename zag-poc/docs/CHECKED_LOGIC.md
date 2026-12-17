# Checked choices in ordinary Zag

This is an opt-in compiler feature under qualification. Run the rebuilt compiler. The older seed predates these flags. Always check the `logic-v1` summary before relying on them.

```zag
fn voter(x: i32, y: i32, z: i32) i32 {
    let v: i32 = ((x & y) | (x & z)) | (y & z);
    return v & (x ^ y);
}
fn main() i32 { return voter(170,204,240); }
```

Save as `vote.zag`. From the compiler root run

```bash
./znc check vote.zag --strict --advise-logic
./znc vote.zag --optimize-logic -o vote
```

The first command leaves the source alone. The second opts into substitution in the compiler's memory. Neither flag needs the background planner. The executable exits with 96 in either build. When x and y differ, z decides the vote. When x and y agree, the final AND hides the result. Thus the local v can be replaced by z, retaining the rest of the computation. Changing the return statement to just v revokes this permission. The full vote can still use a four-gate implementation.

## Reading the evidence

Each candidate line identifies the function, its declaration line, the local or return expression, the reference table, observable rows, selected table, source operator count, minimum circuit cost, output wire and gate recipe. There is one root module. Table bit i describes row x + 2y + 4z for each bit position of the three parameters in declaration order. Wire 0 is zero, 1 is all bits set, 2 through 4 are the parameters. Each recipe number is 100 × operation + 10 × left + right. Operations 0, 1 and 2 are AND, OR and XOR. The first generated wire is 5. Shared intermediates cost one gate. The [catalog proof and independent checker](../experiments/choice/README.md) cover exactly this model.

An agent must distinguish a suggested circuit from an applied one. Read the final `suggestions` or `replacements` count. Source operator count includes repeated syntax. The minimum refers to a Boolean circuit in this basis. No cycle count or wall-time improvement follows from the count alone.

## Eligibility and proof

The pass admits regular, import-free modules. It inspects functions with exactly three distinct named i32 arguments, an i32 return, no type parameters or captures, and either one return expression or one explicitly typed i32 local followed by a return. It accepts identifiers, literal zero and bitwise AND, OR and XOR with bounded nesting. Other expressions, effects, casts, arithmetic, assignment and calls cannot enter a candidate. It does not assume anything about which combinations of inputs occur at runtime.

The expressions are total per-bit functions. All eight inputs therefore characterize every bit of every i32 triple. For a local used any number of times, evaluate its entire return expression with every use forced to zero, and again with all uses forced to one. XOR of these results gives the exact care mask. For a direct return all rows matter. After selection, independently replay the candidate gates and compare the original and substituted return observations. Replace only after replaying the constructed AST too. A consumer outside this restricted grammar prevents the transformation.

The catalog is generated offline. Each compilation scans at most 256 rows per candidate. Full compiler integration presently declines recipes requiring an all-ones literal or more operations after expansion into a tree. This keeps the applied tree in the admitted language and avoids duplicating shared evaluation. The original expression remains in place on a miss. A source check may recommend more than the native builder can currently apply.

The original name, type, effect and analyzer checks run before substitution. The native path repeats typed validation on change, constructs ZIR and runs the usual verifier. The machine-code cache is bypassed for the opt-in build. Default builds and source files are unchanged. The opt-in output path is limited to regular Linux x86-64 executable builds in edition 2026. Do not combine it with evidence, checked/sanitized memory builds, other foreground transforms, dynamic linking or object output.

## Tests

```bash
bash tests/run_logic.sh
bash tests/run_origin_index.sh
bash tests/run_hash_steps.sh
bash tests/run_unsigned_format.sh
bash tests/run_unsigned_format.sh arm64
bash experiments/choice/gpu/run.sh
```

The ARM64 command requires native AArch64 Linux or qemu-aarch64. The GPU test validates compiler artifacts and selection only. Physical device dispatch is a separate gate.
