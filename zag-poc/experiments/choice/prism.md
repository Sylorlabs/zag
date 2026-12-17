# External CAD workload

Use a disposable [PrismStudio checkout](https://github.com/Sylorlabs/PrismStudio/tree/8ac0e7d716052c501fd72b8ac8505077b4c8c137) and run `bash run_prism.sh /path/to/checkout` here. The source belongs to the application and is unmodified. The compiler may leave metadata inside the checkout.

The initial run used the 35 source files reachable from the upstream scale probe at that revision. Compile once, run ten times. Linux x86-64 on a shared Xeon Platinum 8573C host, compiler and flags as in the runner. This is an end-to-end smoke test. The counts and route status cannot certify the rendered pixels or simulation output.

The build took 163.495 seconds wall time, with one L0012 diagnostic in the probe's print helper. Every process reported 5,120 components, 3,072 guides, zero failed routes and a successful long route. The table reports timing fields from the application. Its frame numbers are per-process integer averages over ten frames except the first frame.

| Work in the application | Min ms | Median ms | Max ms |
| --- | ---: | ---: | ---: |
| Construct scene | 1521 | 1628.5 | 1827 |
| Compile simulation | 97 | 109.5 | 125 |
| Run 100 simulation steps | 74 | 82.5 | 102 |
| Long route | 6 | 6.5 | 9 |
| Patch simulation | 0 | 1 | 1 |
| First frame | 234 | 303 | 457 |
| Cached frame | 22 | 24.5 | 34 |
| Playing frame | 28 | 30.5 | 33 |

The simulation patch time measures the application's own update. It says nothing about compiler incremental rebuild speed. Other tasks shared the host. These results establish a workload for future comparisons, with no baseline language ranking.
