# Explicit logic completion

The compiler can construct an entire implementation when the caller specifies
the behavior of a three-input bitwise function and leaves other behavior open.

```zag
fn main() i32 {
    // Require zero when the corresponding bit of x is zero.
    // Rows 1, 3, 5 and 7 may be chosen by the compiler.
    return logic_complete_i32("0?0?0?0?", 42, 7, 3);
}
```

```sh
znc check example.zag --complete-logic
znc example.zag --complete-logic -o example
znc synthesize-logic '01010101'
```

The eight characters are rows indexed by x + 2y + 4z of each bit of
the three i32 arguments. A 0 or 1 is a strict requirement, and ? permits
either result. The same circuit runs on all 32 bits. For example, the pattern
`01010101` requires the result to be x, and the compiler emits a function
returning x. The pattern `0?0?0?0?` permits the constant zero. Every
argument is evaluated once, in accordance with normal Zag call semantics.

The standalone command emits ordinary Zag, including shared intermediate
bindings where helpful. Users can retain and edit that source. The explicit
source marker requires the completion flag in ordinary Zag and Script.
The marker is reserved for the invocation, and a shadowing declaration
is an error. A valid ordinary definition with the same spelling remains
legal when the completion flag is absent.

The implementation chooses the first compatible record in a complete,
ascending-cost table of 256 functions over AND, OR and XOR. Constants zero
and all ones are free inputs. The independent breadth-first verifier
establishes the minimum number of gates even when intermediates may be
shared. It checks every recipe. The compiler replays the selected recipe,
checks the required rows, constructs one local per gate, and parses the
generated source. The normal arity, type and effect authorities run on
the actual generated functions before codegen. There are only 256
records and at most five gates per record, so a search needs no daemon.

The proof objective is minimal gate count in this closed bitwise basis.
CPU throughput, latency, register allocation and energy are different
objectives. Arbitrary arithmetic, memory, effects, algorithms and GPU
execution are outside this completion contract. There is no inference
about unspecified intent outside the explicit question-mark rows.
The source pipeline currently targets ordinary Linux x86-64 executables
and checking. Build evidence, promotion, hot reload, other targets and
combining existing speculative transforms are excluded.

Run `bash tests/run_logic_completion.sh` with a current compiler to
verify all 6,561 partial specifications, all 256 native functions and
negative controls. The library-level unit can be compiled with the
previous compiler before building the new CLI.
