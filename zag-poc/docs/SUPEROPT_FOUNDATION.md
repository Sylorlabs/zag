# Proof-Checked Native Superoptimizer Foundation

`zag-poc/selfhost/native/superopt.zag` implements a bounded, proof-checked
x86-64 native optimization pass integrated into `optimize.zag` (before and
after `opt_fold_pass`, prior to `opt_dce`).

## Verification Model

Every candidate rewrite is represented as an explicit `SuperoptCert` and must
pass `superopt_verify(prog, pos, cert)` before emission:

1. **Exact Site Binding**: `prog[pos .. pos + in_len]` must match the
   certificate's input instruction witnesses (`kind`, `dst`, `src`, `imm`,
   `disp == 0`, `lbl == NOLBL()`).
2. **Register & Stack-Pointer Safety**: All registers must be physical GPRs
   `0..15`, and `R_RSP()` is excluded from every rewritten operand.
3. **Strict Cost Progress**: The verifier recomputes `cost_before` and
   `cost_after` in the pass's bounded cost model and requires
   `cost_after < cost_before`. This certifies progress within this finite
   rewrite model only; it makes no claim of global optimality for latency,
   throughput, encoding size, or longer instruction sequences.
4. **Dead-Flag Witness Verification**: Every flag-affecting rule must set
   `needs_dead_flags = 1` and supply `flag_kill_idx` pointing to a definite
   full-flag overwriter (`ADD`, `SUB`, `CMP`, `AND`, `OR`, `XOR`, `NEG`)
   reachable through only known flag-preserving instructions (`MOV`, `MOVSXD`,
   `ZEXT32`, `LOAD*`, `STORE*`, `LEA`, `PUSH`, `POP`, `BSWAP`). Any flag
   reader (`SETCC`, `Jcc`), `LABEL`, `CALL`, `JMP`, `RET`, `SYSCALL`,
   partial/undefined flag writer (`IMUL`, `IDIV`, `UDIV`, shifts), unknown
   instruction, or end-of-stream blocks the rewrite.
5. **Dual Semantic Equivalence Check**: The verifier checks exact universal
   algebraic/encoding preconditions (e.g., `d != s` non-aliasing, signed
   32-bit immediate bounds, `c1 + c2 < 64` for combined shifts, `INT32_MIN`
   negation guard for `LEA`) AND independently simulates both the original and
   replacement slices on a 64-bit reference interpreter over a 10x10 boundary
   input basis.

## Verified Rule Set

- Flag-neutral redundant move: `mov d, d -> ()`
- Single-instruction algebraic identities & zero-idioms: `add/sub d, 0 -> ()`,
  `and d, -1 -> ()`, `and d, 0 -> xor d, d`, `shr/sar d, 0 -> ()`,
  `and/or d, d -> ()`, `sub d, d -> xor d, d`
- Two-instruction algebraic cancellations: `neg d ; neg d -> ()`,
  `add/sub d, s ; sub/add d, s -> ()`, `xor d, s ; xor d, s -> ()`,
  `and/or d, s ; same d, s -> single`, `(xor|sub) d, d ; (add|or|xor) d, s -> mov d, s`
- Immediate & shift combining: `(add|sub) d, c1 ; (add|sub) d, c2`,
  `and d, m1 ; and d, m2`, `(shr|sar) d, c1 ; same d, c2` (`c1 + c2 < 64`)
- Constant-folded register-pair & strength reduction: `mov d, s ; add/sub d, c -> lea d, [s +/- c]`,
  `mov d, c ; (neg|add_ri|sub_ri|and_ri) d -> mov d, folded`,
  `mov d, k ; op d, s` identities, and `mov s, k ; imul d, s` (`k in {0, 1, 2, -1}`)
  strength reduction (whose dead `mov s, k` is then reclaimed by `opt_dce`).

## Verification

Run from `zag-poc/`:

```bash
bash tests/run_superopt_foundation.sh
```
