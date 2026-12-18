# Three-input logic preferences

With `--complete-logic`, Zag and ZagScript accept
`logic_complete_prefer_i32(pattern, preference, x, y, z)`.
Both strings must be literals of eight characters. Rows are ordered by
`x + 2*y + 4*z` for each bit position. The pattern uses `0`, `1` and
`?` for required zero, required one and free output. The preference uses
`0`, `1` or `?` for preferred zero, preferred one and no preference.
A required row must have `?` in the preference.

The compiler minimizes binary AND, OR and XOR gate count first, then the
number of preferred rows that disagree. Catalog order resolves remaining
ties. Preferences can therefore remain unsatisfied when satisfying them
would require more gates. Put an output in the pattern to require it.

For example, `logic_complete_prefer_i32("????????", "01010101", x, y, z)`
selects `x` with zero gates. Arguments retain ordinary evaluation behavior.
The existing `logic_complete_i32` and `logic_complete4_i32` are unchanged.

Use `znc synthesize-logic-prefer PATTERN PREFERENCE` to emit the same
three-input circuit as a standalone pure function. Quote strings in shells
that expand question marks.
