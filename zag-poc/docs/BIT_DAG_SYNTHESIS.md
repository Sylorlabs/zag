# Bit DAG synthesis

The x86-64 register optimizer searches a finite grammar for two adjacent
AND, OR or XOR operations with the same distinct destination and source.
RSP is excluded. Each bit of a register is independent for these operations,
so the four rows (destination, source) = (0,0), (1,0), (0,1), (1,1)
establish equality for all 64-bit register values.

The candidate grammar contains the original destination, source copy, zero,
all ones, AND, OR and XOR. Cost is the number of instructions, with identity
costing zero and every other candidate costing one. A certificate records the
original operations, completed table, selected candidate and cost. The
verifier recomputes the table and checks the candidate and cost before the
compiler emits a rewrite. If no candidate matches, the original pair remains.
The search is optimal only in this grammar. It makes no claims about latency,
encoding size, other registers or longer sequences.

A partial specification uses a four-bit care mask. Unselected rows are free.
The search reports every minimum-cost candidate and the distinct resulting
tables as bitsets. Its verifier checks every grammar member for a cheaper
solution and checks the reported sets for completeness. For example, with
care = 2 and want = 0, identity fails, and copy, zero and AND are distinct
minimum-cost completions. The chosen candidate is the first in grammar order.

The first operation's flags cannot be observed between adjacent instructions.
The pass also requires a definite flag overwrite after the second operation,
with only known flag-preserving instructions in between. A flag reader,
unknown instruction, control boundary or end of stream blocks the rewrite.
The normal x86-64 optimizer runs this pass before constant folding and DCE.

Run `bash tests/run_bit_dag.sh` from zag-poc. Set `ZNC` to use a specific
compiler. The oracle checks all 256 want/care combinations, all nine operation
pairs, emitted instruction semantics on every row, forged certificates and
flag barriers.
