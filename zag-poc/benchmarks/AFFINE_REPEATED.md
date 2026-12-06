# Repeated affine recurrence comparison

This program calls the recurrence repeatedly within one process so that
startup is a smaller part of the comparison. Each call uses the previous
result to choose its seed and trip count. The two source files take
`SEED BASE_TRIPS ROUNDS`, validate the same decimal inputs, perform the same
updates, and print the final state. The Zag source always spells the inner
recurrence as ordinary statements. The C source builds an iterative control
by default and a handwritten affine-power version with `-DAFFINE=1`.

For the commands below, the iterative control computes `10943007`.
Each of the 200,000 calls executes between 8,192 and 8,447 source recurrence
steps. From `zag-poc/` after rebuilding the experimental compiler:

```sh
dir=$(mktemp -d)
src=benchmarks/cases/loop_chain_repeated
./znc "$src.zag" -o "$dir/zag-affine" --cpu native \
  --no-zagd --no-analyze --experimental-affine-loops
gcc -O3 -march=native "$src.c" -o "$dir/gcc-iterative"
gcc -O3 -march=native -DAFFINE=1 "$src.c" -o "$dir/gcc-affine"
gcc -O3 -march=native -DAFFINE=1 -static "$src.c" -o "$dir/gcc-static-affine"
zig cc -O3 -march=native -DAFFINE=1 "$src.c" -o "$dir/clang-affine"
test "$("$dir/gcc-iterative" 441334 8192 200000)" = 10943007
```

The experiment used Python's monotonic nanosecond timer for the shorter
same-algorithm runs. The recorder checks the raw stdout, stderr, and exit
status on every run. It randomizes the order of competitors within each
iteration. CPU 5 was online on the measurement machine.

```sh
mkdir -p benchmarks/results
taskset -c 5 python3 - "$dir" > benchmarks/results/affine-repeated.csv <<'PY'
import csv
from pathlib import Path
import random
import subprocess
import sys
import time

directory = Path(sys.argv[1])
names = ["zag-affine", "gcc-affine", "clang-affine", "gcc-static-affine"]
args = ["441334", "8192", "200000"]
rng = random.Random(2146945)
writer = csv.writer(sys.stdout)
writer.writerow(["iteration", "position", "implementation", "elapsed_ns"])

def measure(name):
    start = time.perf_counter_ns()
    result = subprocess.run([directory / name, *args], capture_output=True, check=False)
    elapsed = time.perf_counter_ns() - start
    if (result.returncode, result.stdout, result.stderr) != (0, b"10943007\n", b""):
        raise RuntimeError(f"{name} failed the output witness")
    return elapsed

for name in names:
    measure(name)
for iteration in range(1, 31):
    order = names.copy()
    rng.shuffle(order)
    for position, name in enumerate(order, 1):
        writer.writerow([iteration, position, name, measure(name)])
PY
```

Recorded on Linux 6.18.64 x86-64, AMD EPYC 9V74, with GCC 14.2.0 and Zig
0.17.1 providing Clang 22.1.8. The Zag executable came from the opt-in
parser-to-x86 bridge experiment. Repeating the build through verified ZIR
and the experiment's supported bridge entry produced identical machine bytes.

| Implementation | Runs | Median (ms) | Minimum (ms) | Maximum (ms) |
| --- | ---: | ---: | ---: | ---: |
| GCC static C, hand fast-forward | 30 | 3.342 | 3.253 | 3.586 |
| GCC dynamic C, hand fast-forward | 30 | 3.520 | 3.454 | 3.731 |
| Zag, compiler-inferred fast-forward | 30 | 4.716 | 4.590 | 5.457 |
| Clang C, hand fast-forward | 30 | 5.371 | 5.237 | 5.636 |

In a second campaign with 10,000 calls per run, ordinary Zag took a median
486.852 ms (474.947–551.839 ms) and affine Zag took 0.608 ms
(0.421–1.301 ms). The GCC iterative control took 71.770 ms (70.184–93.189 ms)
and its handwritten affine variant took 1.061 ms (0.867–4.872 ms). Each row
used 30 runs, and the independent iterative witness for those inputs was
`14209615`. The 200,000-call comparison better resolves the cost of the
generated code once both languages use the same algorithm.
