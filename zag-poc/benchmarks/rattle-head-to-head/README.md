# Rattle vs. Zag Reproducible Head-to-Head Benchmark Suite

This directory provides a self-contained, fair, reproducible benchmark suite for comparing **Zag (`znc`)** against **C++ (`g++` / `clang++ -O3 -march=native`)**, optional **Rust (`rustc -C opt-level=3 -C target-cpu=native`)**, optional **Zig (`zig build-exe -OReleaseFast`)**, and optional **Rattle** executables on identical Linux x86-64 hardware.

> **Evidence boundary**: Do **not** conflate Rattle's published preliminary README claims (from `anthropics/rattle` @ `3237c1496bb7566637d2bacf51c67d8c984d4e56`) with measurements produced by this suite. Every table emitted by `run_head_to_head.sh` contains only numbers directly measured on the active host after independent output-checksum verification.

---

## Fairness & Measurement Methodology

The suite combines the best discipline from Anthropic's `rattle/examples/zlib/benchmark/{measure.js,codecs.js,run.sh}` and Zag's `zag-poc/benchmarks/{README.md,run_pair.sh}`:

1. **Independent output correctness verification (fail-closed)**:
   - Every executable is run as a separate process (no shared libraries, no FFI, no C ABI linking).
   - For every workload and every timed repeat, stdout, stderr, and exit status (`0`) are hashed (`sha256sum`) and required to match the reference C++ binary byte-for-byte. Any mismatch aborts the campaign immediately so corrupted or partial results are never published.
   - `adler32_lz_bench` also executes a mandatory corrupted-trailer rejection self-check (flipping 1 bit of the big-endian Adler-32 trailer and asserting decoder rejection), mirroring Rattle `measure.js`'s rule against skipping checksums.
2. **Warm vs. Fresh process regimes**:
   - **Fresh runs** launch a new process on a fresh input seed per sample (critical for small-buffer 4 KiB performance where Rattle's own preliminary benchmark showed 0.13×–0.21× vs `libdeflate`).
   - **Warm runs** perform an untimed warm-up pass on a distinct seed/input before timing the measured seeds (never coding the exact same seed twice in one timing round, preventing branch-predictor memorization).
   - Execution order rotates/alternates across compilers on every repeat (`taskset -c "$BENCH_CORE"` when available).
3. **Robust statistics (median-of-medians + geometric mean)**:
   - Each repeat collects `INNER_REPS` samples (default `3`, `REPEATS=5` → 15 samples per workload/compiler; configurable via env vars).
   - Per-workload latency is the **median over repeats of each repeat's median** (plus min/max range), and the suite-wide summary computes the **geometric mean** of relative speedups vs. C++ (`g++ -O3 -march=native`).
4. **Full toolchain & resource accounting (not just runtime)**:
   - **Cold compile latency (ms)** (`--no-zagd --no-foreground-cache --no-analyze` for Zag; fresh output path for all compilers).
   - **Verification / analysis overhead (ms)** (Zag with full semantic + leak/effect analysis enabled vs. `--no-analyze`).
   - **Incremental 1-line edit-to-binary latency (ms)** (edits one return/constant line and times `znc batch` foreground session reuse vs. fresh `znc` / `g++` / `clang++` rebuilds).
   - **Compiler peak RSS (KiB)** via `/usr/bin/time -v` (`Maximum resident set size`).
   - **Emitted binary size (bytes)** (`stat -c%s`).
   - **Runtime peak RSS (KiB)** via `/usr/bin/time -v`.
5. **Report losses openly**:
   - `report.md` explicitly lists every workload where Zag is slower than `g++`/`clang++`/Rust/Zig/Rattle (mirroring Rattle's `"Beaten"` column and Zag's `IMPLEMENTATION_CHOICE.md` Decision #8).

---

## Workloads

| Workload | Source (Zag / C++) | Domain & What It Mirrors | Default CI Regimes |
|---|---|---|---|
| `adler32_lz_bench` | `workloads/adler32_lz_bench.zag` / `ref_cpp/adler32_lz_bench.cpp` | Chunked RFC 1950 Adler-32 + LZ77/RLE block compress/decompress roundtrip (`@noalloc` kernels) + bad-trailer rejection. Mirrors Rattle's `zlib` benchmark across 4 KiB fresh, 32 KiB, and multi-MiB regimes. | `4096 1` (fresh 4 KiB), `32768 64` (32 KiB), `4194304 4` (multi-MiB) |
| `ray_sphere_bench` | `workloads/ray_sphere_bench.zag` / `ref_cpp/ray_sphere_bench.cpp` | Batch ray-AABB slab culling (8 spheres/cluster) + quadratic ray-sphere intersection + `sqrt` + Lambertian/sky shading (`@realtime` kernels) + RGB image checksum. Mirrors Rattle's `ray_tracer`. | `256 256 64 1337` |
| `station_agg_bench` | `workloads/station_agg_bench.zag` / `ref_cpp/station_agg_bench.cpp` | 1M-row semicolon-delimited station temperature parser, open-addressed 8192-slot hash table (identical algorithm in C++, not `std::unordered_map`), lexicographic sort, half-away-from-zero mean, FNV-1a checksum. Extends Zag PR `#81`. | `1,000,000` rows (`stations_1m.txt`, deterministic seed) |
| `stencil_2d_bench` | `workloads/stencil_2d_bench.zag` / `ref_cpp/stencil_2d_bench.cpp` | 2D 5-point Jacobi PDE stencil over IEEE-754 `f64` grids with exact dyadic weights (`0.5`, `0.125`), `@realtime` sweep kernel, quantized integer checksum. Stresses FP throughput, cache bandwidth, and loop vectorization. | `256 256 200` |

> **Floating-point parity note**: C++ references are compiled with `-O3 -march=native -ffp-contract=off` so IEEE-754 `double` operations do not silently fuse `a*b+c` into FMA with 1-ULP rounding divergence against Zag's SSE2 `mulsd`+`addsd` instructions.

---

## Pure-Tree Compliance & Optional Comparator Hooks

`zag-poc/tests/check_pure_zag_tree.sh` forbids `.rs`, `.zig`, `.py`, `.c`, `.h`, and `.js` source files inside `zag-poc/`. This suite stays 100% compliant:
- Only `.zag`, `.sh`, `.md`, and `ref_cpp/*.cpp` files live in this directory.
- Optional comparator hooks (`hooks/run_optional_rust.sh`, `hooks/run_optional_zig.sh`, `hooks/run_optional_rattle.sh`) are pure Bash scripts that either compile ephemeral sources into a temporary directory outside `zag-poc/` (cleaned up on exit) or invoke user-supplied prebuilt Rattle binaries via `RATTLE_BIN_DIR`.

---

## Quick Start

From `zag-poc/`:

```bash
# Full head-to-head run (uses ./znc, g++, clang++ if present, plus optional Rust/Zig/Rattle hooks)
bash benchmarks/rattle-head-to-head/run_head_to_head.sh

# Fast smoke run (fewer repeats / 100k station rows)
QUICK=1 REPEATS=3 INNER_REPS=1 bash benchmarks/rattle-head-to-head/run_head_to_head.sh

# Include prebuilt Rattle binaries matching the 4 workload CLI contracts
RATTLE_BIN_DIR=/path/to/rattle-bench-bins bash benchmarks/rattle-head-to-head/run_head_to_head.sh
```

### Environment Variables

| Variable | Default | Purpose |
|---|---|---|
| `ZNC` | `zag-poc/znc` | Path to the built `znc` compiler binary |
| `OUT_DIR` | `zag-poc/benchmarks/rattle-head-to-head/results` | Output directory for `results.csv`, `report.md`, and `machine.txt` |
| `REPEATS` | `5` | Number of outer measurement rounds |
| `INNER_REPS` | `3` | Timed invocations per outer round (median taken per round, then median across rounds) |
| `BENCH_CORE` | `0` (if `taskset` available) | CPU core to pin execution on |
| `STATION_ROWS` | `1000000` (`100000` when `QUICK=1`) | Number of generated rows for `station_agg_bench` |
| `ENABLE_RUST` | `auto` | Set `1` to force or `0` to skip `hooks/run_optional_rust.sh` |
| `ENABLE_ZIG` | `auto` | Set `1` to force or `0` to skip `hooks/run_optional_zig.sh` |
| `RATTLE_BIN_DIR` | *(unset)* | Optional folder containing prebuilt `adler32_lz_bench`, `ray_sphere_bench`, `station_agg_bench`, `stencil_2d_bench` Rattle binaries |
| `RATTLE_BIN` | *(unset)* | Optional path to a `rattle` compiler binary to also record compiler version metadata |
