# Rattle vs. Zag Reproducible Head-to-Head Benchmark Suite

This directory provides a self-contained, fair, reproducible benchmark suite for comparing **Zag (`znc`) — Before vs. After Freedom (`--no-freedom` vs. default Freedom-ON)** against **C++ (`g++` / `clang++ -O3 -march=native`)**, optional **Rust (`rustc -C opt-level=3 -C target-cpu=native`)**, optional **Zig (`zig c++ -O3 -march=native`)**, and **real Anthropic Rattle & AnTT built from pinned upstream source** on identical Linux x86-64 hardware.

> **Evidence boundary**: Do **not** conflate Rattle's published preliminary README claims (from `anthropics/rattle` @ `3237c1496bb7566637d2bacf51c67d8c984d4e56`) with measurements produced by this suite. Every table emitted by `run_head_to_head.sh` and `build_rattle_from_source.sh` contains only numbers directly measured on the active host after independent output-checksum verification. If a host lacks the hardware required for full Rattle bootstrapping (`>=32 GiB` RAM, `>=100 GB` free disk), the suite reports the exact measured shortfall cleanly and **never fabricates numbers**.

---

## Real Rattle & AnTT Source Build Automation (`build_rattle_from_source.sh`)

To satisfy **Founder Directive #4** (*obtain and build actual Rattle implementations rather than relying solely on an unset `RATTLE_BIN_DIR` hook*), `build_rattle_from_source.sh` fetches `https://github.com/anthropics/rattle.git` pinned to commit `3237c1496bb7566637d2bacf51c67d8c984d4e56` into an external working directory (`${RATTLE_WORK_DIR:-/tmp/zag_rattle_src}`, strictly outside `zag-poc/`) and executes two real, fail-closed build tiers:

### Tier 1 (`--antt-only`, or automatic on 16 GiB Ubuntu runners)
- **Host preflight**: x86-64 Linux, `git`, `cargo`, `rustc`, `gcc` (for `mimalloc`), `>=8 GiB` RAM, `>=8 GB` free disk.
- **Real build**: Runs `cargo build --release -p antt` from live `anthropics/rattle/antt` source (fits in 16 GiB RAM on standard `ubuntu-24.04` runners) under `/usr/bin/time -v` (recording exact wall ms, peak RSS KiB, binary bytes, and SHA-256).
- **Real proof-engine head-to-head**: Benchmarks real AnTT proof checking (fresh `ANTT_CACHE_DIR` per run, matching upstream `antt/bench/measure.sh`) on:
  - `antt nf bench/nat-rec.core.antt n64k` and `n64kR`
  - `antt check bench/memo-shared.core.antt`
  - `antt check bench/heavy-cap.core.antt` and `bench/hit-cover.core.antt`
  - `rattle/examples/zlib/format/proofs/Adler32.antt` (reports honestly when `RattleGenerated.Prelude` requires Tier 2 Bazel codegen)
  directly against Zag's compiled native proof engines on the exact same host:
  - `tests/freedom_derive_test.zag` (31 held-out 64-bit constant-mul linear certificates + all 256 3-var Boolean Bit-Slice theorems + 9 Carry-DFA bisimulations + 10 affine loop vectorization proofs; 0 supplied rewrite rules)
  - `tests/freedom_spec_synth_test.zag` (compact 9-rule trusted proof kernel + 15 forged certificate rejections + Adler-32 `N_max=5552` / SIMD synthesis + Ray-Sphere SoA/AVX2/Vulkan synthesis + held-out Fletcher-32 / Rolling Hash / Particle Filter)
  - `znc freedom-laws --verify` (35 discovered laws + sealed O(1) `ZFL1` table verification)

### Tier 2 (`--full`, or automatic on `>=32 GiB` RAM / `>=100 GB` disk AVX2 hosts)
- **Fail-closed host preflight**: Verifies x86-64 Linux, `avx2` in `/proc/cpuinfo`, Bash `>=4.4`, `rustup` (`x86_64-unknown-linux-musl`), `bazel`/`bazelisk`, `gcc`, `>=32 GiB` RAM, and `>=100 GB` free disk — printing exact measured host RAM/disk and refusing to OOM-crash if a runner only has 16 GiB.
- **Real 5-stage compiler bootstrap**:
  ```bash
  (cd antt && rustup target add x86_64-unknown-linux-musl)
  (cd rattle && ./bootstrap.sh)
  ```
- **Real verified Bazel targets**:
  - `bazel build //examples/zlib:programs --define=variant=lean-zip`
  - `bazel build //examples/zlib:programs --define=variant=faster`
  - `bazel build //examples/zlib:programs --define=variant=assembly` *(automatically enabled when `/proc/cpuinfo` reports both `avx512vbmi2` and `avx512_vnni`, matching `rattle/examples/zlib/processor.bzl`)*
  - `bazel build //examples/ray_tracer/demo:demo //examples/ray_tracer/claim:claim --define=kernel=avx2` *(plus `--define=kernel=avx512` on AVX-512 hosts)*
  - `bazel build //examples/zlib/format/...` *(completes full Bazel proof verification of `Adler32.antt`)*
- **Outputs**: Installs all built native binaries into `${RATTLE_OUT_DIR}/bin/` with `manifest.sha256`, `build_metrics.csv`, `proof_engine_results.csv`, `host_preflight.env`, and `rattle_build_status.env`.

---

## Fairness & Measurement Methodology

The suite combines the best discipline from Anthropic's `rattle/examples/zlib/benchmark/{measure.js,codecs.js,run.sh}`, `antt/bench/measure.sh`, and Zag's `zag-poc/benchmarks/{README.md,run_pair.sh}`:

1. **Before vs. After Zag Freedom A/B comparison**:
   - Every Zag workload is compiled **twice**: once with `--no-freedom` (`zag-no-freedom`) and once with default Freedom-ON (`zag`).
   - Both binaries execute in the same core-pinned, order-rotated, checksum-verified loop alongside `g++`, `clang++`, `rust`, `zig-cpp`, and `rattle`, with a dedicated Freedom Impact table and geometric-mean speedup in `report.md`.
2. **Independent output correctness verification (fail-closed)**:
   - Every executable is run as a separate process (no shared libraries, no FFI, no C ABI linking).
   - For every workload and every timed repeat, stdout, stderr, and exit status (`0`) are hashed (`sha256sum`) and required to match the reference C++ binary byte-for-byte. Any mismatch aborts the campaign immediately so corrupted or partial results are never published.
   - `adler32_lz_bench` also executes a mandatory corrupted-trailer rejection self-check (flipping 1 bit of the big-endian Adler-32 trailer and asserting decoder rejection), mirroring Rattle `measure.js`'s rule against skipping checksums.
   - When Tier 2 upstream Rattle `zlib` binaries are built, `run_head_to_head.sh` verifies lossless compress/decompress roundtrip SHA-256 parity on the generated station dataset.
3. **Warm vs. Fresh process regimes**:
   - **Fresh runs** launch a new process on a fresh input seed per sample (critical for small-buffer 4 KiB performance where Rattle's own preliminary benchmark showed 0.13×–0.21× vs `libdeflate`).
   - **Warm runs** perform an untimed warm-up pass on a distinct seed/input before timing the measured seeds (never coding the exact same seed twice in one timing round, preventing branch-predictor memorization).
   - Execution order rotates/alternates across compilers on every repeat (`taskset -c "$BENCH_CORE"` when available).
4. **Robust statistics (median-of-medians + geometric mean)**:
   - Each repeat collects `INNER_REPS` samples (default `3`, `REPEATS=5` → 15 samples per workload/compiler; configurable via env vars).
   - Per-workload latency is the **median over repeats of each repeat's median** (plus min/max range), and the suite-wide summary computes the **geometric mean** of relative speedups vs. C++ (`g++ -O3 -march=native`).
5. **Full toolchain, proof & resource accounting (not just runtime)**:
   - **Cold compile latency (ms)** (`zag-no-freedom`, `zag` Freedom-ON, `g++`, `clang++`, `rust`, `zig-cpp`, plus real `antt` / `rattle` build wall times).
   - **Verification / analysis overhead (ms)** (Zag with full semantic + leak/effect analysis enabled vs. `--no-analyze`, plus real AnTT vs. Zag proof-engine timings).
   - **Incremental 1-line edit-to-binary latency (ms)** (edits one constant line and times `znc batch` foreground session reuse vs. fresh `znc` / `g++` / `clang++` rebuilds).
   - **Compiler, proof-checker, and runtime peak RSS (KiB)** via `/usr/bin/time -v` (`Maximum resident set size`).
   - **Emitted binary size (bytes)** (`stat -c%s`).
6. **Report losses openly**:
   - `report.md` explicitly lists every workload where Zag (Freedom-ON) trails any active comparator (`zag-no-freedom`, `g++`, `clang++`, `rust`, `zig-cpp`, or `rattle`).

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

## Pure-Tree Compliance & Isolation Guard

`zag-poc/tests/check_pure_zag_tree.sh` forbids `.rs`, `.zig`, `.py`, `.c`, `.h`, `.js`, `Cargo.toml`, and `Cargo.lock` files inside `zag-poc/`. This suite stays 100% compliant:
- Only `.zag`, `.sh`, `.md`, and `ref_cpp/*.cpp` files live in this directory.
- `build_rattle_from_source.sh` enforces a **fail-closed containment guard** refusing to execute if `RATTLE_WORK_DIR` or `RATTLE_OUT_DIR` resolves inside `zag-poc/`, keeping all upstream Rust/Bazel/AnTT build trees strictly in `/tmp/zag_rattle_*` (or another user-chosen external directory).
- Optional comparator hooks (`hooks/run_optional_rust.sh`, `hooks/run_optional_zig.sh`, `hooks/run_optional_rattle.sh`) are pure Bash scripts that compile/store external artifacts outside `zag-poc/`.

---

## Quick Start

From `zag-poc/`:

```bash
# 1. Full head-to-head run with automatic Rattle/AnTT source build:
#    - Runs Zag (--no-freedom) vs. Zag (Freedom-ON) vs. g++ / clang++ / Rust / Zig
#    - Automatically builds real AnTT (Tier 1) on 16 GiB runners or full Rattle
#      + verified zlib & ray_tracer (Tier 2) on >=32 GiB / >=100 GB AVX2 hosts
bash benchmarks/rattle-head-to-head/run_head_to_head.sh

# 2. Fast smoke run (fewer repeats / 100k station rows)
QUICK=1 REPEATS=3 INNER_REPS=1 bash benchmarks/rattle-head-to-head/run_head_to_head.sh

# 3. Inspect host Tier 1 / Tier 2 eligibility without cloning or building
bash benchmarks/rattle-head-to-head/build_rattle_from_source.sh --check-only

# 4. Explicitly build Tier 1 (real AnTT proof checker + AnTT vs. Zag proof H2H)
bash benchmarks/rattle-head-to-head/build_rattle_from_source.sh --antt-only

# 5. Explicitly build Tier 2 (full Rattle bootstrap.sh + verified zlib & ray_tracer)
#    (Requires >=32 GiB RAM, >=100 GB free disk, AVX2, rustup, bazel, gcc; fails closed otherwise)
bash benchmarks/rattle-head-to-head/build_rattle_from_source.sh --full

# 6. Run head-to-head with prebuilt Rattle binaries or skip Rattle build
RATTLE_BUILD_MODE=prebuilt RATTLE_BIN_DIR=/path/to/rattle-bins bash benchmarks/rattle-head-to-head/run_head_to_head.sh
RATTLE_BUILD_MODE=skip bash benchmarks/rattle-head-to-head/run_head_to_head.sh
```

### Environment Variables

| Variable | Default | Purpose |
|---|---|---|
| `ZNC` | `zag-poc/znc` | Path to the built `znc` compiler binary |
| `OUT_DIR` | `zag-poc/benchmarks/rattle-head-to-head/results` | Output directory for `results.csv`, `report.md`, and `machine.txt` |
| `REPEATS` | `5` (`3` when `QUICK=1`) | Number of outer measurement rounds |
| `INNER_REPS` | `3` (`1` when `QUICK=1`) | Timed invocations per outer round (median taken per round, then median across rounds) |
| `PROOF_REPEATS` | `$REPEATS` | Number of repeats for real AnTT vs. Zag proof-engine benchmarks |
| `BENCH_CORE` | `0` (if `taskset` available) | CPU core to pin execution on |
| `STATION_ROWS` | `1000000` (`100000` when `QUICK=1`) | Number of generated rows for `station_agg_bench` |
| `ENABLE_FREEDOM_AB` | `1` | Set `1` to compile and benchmark both `--no-freedom` and default Freedom-ON Zag binaries |
| `ENABLE_RUST` | `auto` | Set `1` to force or `0` to skip `hooks/run_optional_rust.sh` |
| `ENABLE_ZIG` | `auto` | Set `1` to force or `0` to skip `hooks/run_optional_zig.sh` |
| `RATTLE_BUILD_MODE` | `auto` | `auto` (use cache or build Tier 1 on 16 GiB / Tier 2 on `>=32 GiB`), `antt` (force Tier 1), `full` (force Tier 2, fail-closed), `prebuilt` (require `RATTLE_BIN_DIR`), or `skip` |
| `RATTLE_WORK_DIR` | `/tmp/zag_rattle_src` | External git checkout path for pinned `anthropics/rattle` source (must be outside `zag-poc/`) |
| `RATTLE_OUT_DIR` | `/tmp/zag_rattle_out` | External output directory for built `antt`/`rattle`/`zlib`/`ray_tracer` binaries, `manifest.sha256`, and CSV metrics (must be outside `zag-poc/`) |
| `RATTLE_COMMIT` | `3237c1496bb7566637d2bacf51c67d8c984d4e56` | Pinned `anthropics/rattle` commit SHA |
| `RATTLE_REPO_URL` | `https://github.com/anthropics/rattle.git` | Upstream Rattle repository URL |
| `RATTLE_BIN_DIR` | *(unset)* | Optional folder containing prebuilt `adler32_lz_bench`, `ray_sphere_bench`, `station_agg_bench`, `stencil_2d_bench` Rattle binaries |
| `RATTLE_FORCE_REBUILD` | `0` | Set `1` to ignore cached binaries in `RATTLE_OUT_DIR` and rebuild from source |
| `MIN_FULL_RAM_GIB` | `32` | Minimum host RAM (GiB) required before allowing Tier 2 `bootstrap.sh` |
| `MIN_FULL_DISK_GB` | `100` | Minimum free disk (GB) required before allowing Tier 2 `bootstrap.sh` + Bazel builds |
| `ANTT_LOW_MEM_LINK` | `0` | Set `1` to disable fat LTO during Tier 1 `cargo build --release -p antt` on tight-RAM runners |
