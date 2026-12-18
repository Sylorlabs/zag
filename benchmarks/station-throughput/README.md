# Station throughput

This standalone benchmark exercises the station aggregation program in
`zag-poc/experiments/choice/temperatures` with independently generated inputs.
It uses synthetic station names, including UTF-8, and signed tenths with
station-specific climate and seasonal variation. Three quarters of rows
come from 64 hot stations, with a further skew toward the first stations.
The remaining rows are spread across 3,072 stations. The prefix profile
adds a shared network prefix to stress comparisons and parsing.

Run on Linux x86-64 with a compatible Zag compiler, g++, Python 3 and Node.js.

```sh
ZNC=/absolute/path/to/znc bash benchmarks/station-throughput/run.sh
ZNC=/absolute/path/to/znc bash benchmarks/station-throughput/run.sh --seed 17391 --rows 123457 --runs 3
```

Without `ZNC`, the script uses `zag-poc/znc`. The default is one million rows,
seed 84219 and seven timed runs. The seed can be changed to generate a fresh
workload. The script compiles the Zag and C++ programs before timing and
runs each implementation once as a correctness check and warm-up. Each
timed invocation includes process startup, file reading, aggregation, sorting
and stdout capture. The order rotates between rounds. Output is compared
byte for byte against an independent Python oracle after timing. Reported
rates include all of those costs. Temporary files are removed on exit.

The edge suite covers empty input, missing final newline, signed rounding
ties, names of varying lengths and UTF-8, malformed fields, control bytes,
and the station and row limits. The oracle rounds ties toward positive
infinity, matching the station program.

## Local evidence

A Linux x86-64 run used the station source at
`359f7c5b78fef805f6efacad1a656120b888d8fd`, a local prebuilt
`znc 2026.07.0-dev`, GCC 14.2.0 with `-O3`, Python 3.12.16 and Node
24.24.0. The compiler was not rebuilt from that revision. Five timed runs
per implementation used seed 84219 and one million rows per profile.
All outputs matched the oracle and all edge checks passed.

| Profile | Input bytes | Zag median ms | C++ median ms | Python median ms | Node median ms |
| --- | ---: | ---: | ---: | ---: | ---: |
| City | 24,371,611 | 338.804 | 163.629 | 1211.895 | 405.577 |
| Prefix | 56,371,611 | 559.334 | 182.498 | 1322.629 | 606.258 |

C++ was faster on both profiles. Zag was faster than the included Python
and Node implementations in these medians. The shared local host showed
substantial variation, including a 108–290 ms range for city C++ and a
483–653 ms range for prefix Zag. These results do not establish a general
language ranking. The references use different data structures and the
prefix profile intentionally favors implementations with fast string
comparisons.

Input SHA-256 values were
`3110ed3624dd6aa294e78d1c7d7e36b732af856df7e4fc1f7428bc63f550c450`
for city and
`3b1b0bb14b3edd4cf365caca1160ccd72955553c51238cb9f2696510599359a1`
for prefix. A second run with seed 17391 and 123,457 rows also passed.
