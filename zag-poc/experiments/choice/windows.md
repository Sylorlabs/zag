# Sliding sums

`direct` recomputes each complete window. `rolling` sums the first window once, then removes the departing sample and adds the entering sample. Both return zero outputs for widths outside 1 through n. The caller supplies n readable samples and sufficient output storage. This experiment restricts n to 0 through 64 and each sample to [-1000, 1000].

For width w and start s, define S(s) = sum(x[s+j], j=0..w-1). Cancelling the shared w-1 terms gives S(s+1) = S(s) - x[s] + x[s+w]. The initial sum is identical, so induction proves equality at every valid start. Each sum has magnitude at most 64,000. Even the intermediate subtraction is bounded conservatively by 65,000, well inside signed 32-bit range. Indices and loop counters are also bounded by small constants under the stated preconditions.

For m = n-w+1 valid windows, direct takes O(mw) additions and rolling takes O(w+m) arithmetic operations, using O(1) extra working space beyond output. Output storage is supplied by the caller.

The executable checks all n from 0 through 64 and widths from -1 through n+1 for five deterministic input patterns, including both extremes, alternating extremes, a ramp and mixed signed values. Every output is compared against both the other implementation and an independent prefix-sum difference. It checks output counts and a sentinel immediately after the expected output where storage permits.

Saturation breaks the cancellation argument. With signed 8-bit saturation, the first window [100, 100] clamps to 127. Rolling to [100, -100] gives (127-100)-100 = -73, while direct summation gives 0. The executable checks these values.

Run `bash run_windows.sh` from this directory. The runner compiles with background planning, profile metadata and foreground cache disabled, uses a temporary executable and checks the test output.
