# Wave 10C-v2: Equivalent-Workload Rattle vs. Zag Benchmarking Methodology

## 1. Why Earlier Comparisons Were Scientifically Invalid

Earlier exploratory timings measured Anthropic's **AnTT** proof checker (`anthropics/rattle@3237c1496bb7566637d2bacf51c67d8c984d4e56`) checking bundled dependent-type libraries against unrelated Zag proof modules. That comparison suffered from four fatal confounds:

1. **Different mathematical problems**: Checking higher inductive types or Mathlib ports in AnTT performs completely different work than checking algebraic/bit-vector proof certificates in Zag.
2. **No shared input/output witness**: Without an identical deterministic input corpus and bit-exact verified output checksum, runtime timings cannot prove that both executables computed the same function.
3. **Conflated phases**: Mixing compile time, proof verification time, optimization overhead, and executable runtime into a single wall-clock number hides whether a speedup comes from faster verification, skipping optimization, or faster emitted machine code.
4. **Build automation ≠ head-to-head victory**: Having a pinned source-build script (`build_rattle_from_source.sh`) or quoting Rattle's published README targets is not a head-to-head measurement.

Wave 10C-v2 eliminates all four confounds by pinning **three 100% equivalent computational and verification workloads** with identical inputs, identical bit-exact outputs, live CI auto-build execution of pinned upstream `anthropics/rattle`, and a fail-closed `COMPETITIVE_VERDICT=INCOMPLETE` guard that makes fake or premature victories impossible.

---

## 2. Equivalent Workload Suite & Bit-Exact Ground Truth

All three workloads live under `benchmarks/rattle-head-to-head/equivalent_workloads/` and are implemented identically in pure Zag (`.zag`, zero-import native `znc` syntax) and C++ (`.cpp`, compiled at both `-O0` and `-O3`), with matching AnTT proof obligation specs (`adler32_roundtrip.antt`) for Tier 1 Rattle source builds and automatic hook discovery for Tier 2 Rattle binaries (`<workload>_rattle` or `<workload>.rtt`).

### Workload 1: Verified RFC 1950 Adler-32 + Lossless RFC 1951 Stored-Block Round-Trip (`adler32_roundtrip`)

- **Why this workload**: Directly mirrors Rattle's flagship verified `examples/zlib` (`adler32` + stored-block round-trip `decode(encode(x)) == x`).
- **Deterministic corpus**: Continuous 32-bit LCG (`s = (s * 1664525 + 1013904223) & 0xFFFFFFFF`, `SEED_0 = 0x12345678`, `byte[i] = (s >> 16) & 0xFF`), `65,536` bytes × `iters` iterations. Advancing `s` continuously across iterations prevents dead-code or loop-invariant hoisting by aggressive optimizers (`g++ -O3`, Rattle O3, Zag Freedom-ON).
- **Wire format**: Emits a valid **65,562-byte RFC 1950 / RFC 1951 zlib stored-block stream** (`[0x78, 0x01]` + 4 × 16,384-byte stored blocks with `LEN ^ NLEN == 0xFFFF` + 4-byte big-endian Adler-32 trailer). Verified wire-compatible with standard `zlib.decompress` and Rattle's `examples/zlib` decompressor.
- **Exact golden RFC 1950 checksums**:
  - `iters = 1` (`65,536` B): `CHECKSUM=2040763344` (`0x79a393d0`)
  - `iters = 64` (`4,194,304` B): `CHECKSUM=4167149232` (`0xf861a6b0`)
  - `iters = 128` (`8,388,608` B): `CHECKSUM=50600257` (`0x03041941`)
- **4 shared verification obligations** (`--verify` and `adler32_roundtrip.antt`):
  1. Buffer and stored-block framing bounds safety ($0 \le i < N$, $65562 \le 65600$)
  2. Modular invariant $0 \le s_1 < 65521 \land 0 \le s_2 < 65521$
  3. Exact equivalence of folded Barrett reduction (`65536 ≡ 15 mod 65521`) and deferred `NMAX = 5552` chunking with per-byte `% 65521`
  4. Lossless round-trip `decode(encode(x)) == x` and rejection of corrupted `NLEN` or Adler-32 trailers

### Workload 2: Verified Bit-Exact Q16.16 3D Ray-Sphere & AABB Scene Tracer (`ray_tracer`)

- **Why this workload**: Directly parallels Rattle's flagship verified `examples/ray_tracer` (ray-sphere intersection, bounding-box acceleration, closest-hit selection, Lambertian shading).
- **Eliminating floating-point drift**: Uses **signed 64-bit Q16.16 fixed-point integer arithmetic** with explicit sign-magnitude truncation (`p >= 0 ? p >> 16 : -((-p) >> 16)`) and exact restoring binary `isqrt64`. Every ISA (x86-64, ARM64) and every compiler MUST produce the exact same `HITS` and 48-bit `CHECKSUM` with zero FMA/rounding tolerance loopholes.
- **Scene**: `128 × 128` primary rays (`16,384` rays/frame) against 8 spheres with padded conservative AABBs (`pad = 8` Q16.16 units) and deterministic per-frame camera motion.
- **Exact golden outputs**:
  - `frames = 1` (`16,384` rays): `HITS=3395`, `CHECKSUM=150732844647733`
  - `frames = 16` (`262,144` rays): `HITS=54989`, `CHECKSUM=269135627447925`
  - `frames = 32` (`524,288` rays): `HITS=109993`, `CHECKSUM=44920340713474`
- **4 shared verification obligations** (`--verify`):
  1. Ray-sphere discriminant non-negativity and `isqrt64` floor exactness ($r^2 \le n < (r + 1)^2$)
  2. Closest-hit distance monotonicity (`0 < t < best_t`)
  3. Exhaustive AABB containment invariant across all `131,072` ray-sphere pairs on frame 0 (`0` false negatives)
  4. Sphere index, radius positivity, and RGB `[0, 255]` channel bounds safety

### Workload 3: Equivalent Proof-Checking & Algebraic Verification Suite (`equiv_verify`)

- **Why this workload**: Isolates verification of six core compiler/systems algebraic obligations:
  1. Commutativity & associativity of modular addition (`mod 251` exhaustive + `mod 65521` strided)
  2. Distributivity & constant-multiply shift-add equivalence (`x * 13 == (x << 3) + (x << 2) + x`)
  3. Bitwise absorption & involution (`(x ^ y) ^ y == x`, `x & (x | y) == x`, `x | (x & y) == x`)
  4. Overflow-free midpoint identity (`(a & b) + ((a ^ b) >> 1) == floor((a + b) / 2)`, including overflow boundary `2^62 - 1`)
  5. Complete finite-domain Barrett `mod 65521` equivalence over all `1,481,281` values in `[0, 1481280]`
  6. Loop-invariant bounds safety & strict termination measure for linear buffer scans
- **Exact golden output**: `WORKLOAD=equiv_verify OBLIGATIONS=6/6 VERIFIED=1 DIGEST=31920043327567`.

---

## 3. Live Rattle Auto-Build & Execution Protocol on CI Runners

`benchmarks/rattle-head-to-head/run_equivalent_head_to_head.sh` implements an automated, bounded, non-hanging live build and execution path invoked by `tests/run_freedom_ci_gate.sh` (`wave10c_rattle_equiv`):

```bash
ZAG_AUTO_BUILD_RATTLE=${ZAG_AUTO_BUILD_RATTLE:-1} \
  bash benchmarks/rattle-head-to-head/run_equivalent_head_to_head.sh \
  --znc "$ZNC" \
  --runs "${WAVE10C_RUNS:-3}" \
  --out-dir "$TMP_DIR/wave10c"
```

### Step-by-Step Auto-Build State Machine

1. **Pre-Supplied Binary Precedence**: If `--rattle-bin-dir` / `RATTLE_BIN_DIR` is explicitly provided, the harness uses those binaries directly and skips network auto-build (`build_state=prebuilt_bin_dir`).
2. **Cache Reuse (Outside `zag-poc/`)**: When `ZAG_AUTO_BUILD_RATTLE=1` (or `--auto-build-rattle`), the harness verifies `${RATTLE_BUILD_CACHE:-/tmp/rattle-pinned-build}` is strictly outside `zag-poc/` (preserving pure-Zag tree hygiene) and checks whether `${RATTLE_BUILD_CACHE}/out/bin/antt` + `${RATTLE_BUILD_CACHE}/src/.git` already match exact pinned commit `3237c1496bb7566637d2bacf51c67d8c984d4e56`. If cached, it reuses the verified binaries immediately without network traffic.
3. **Fast Fail-Closed Preflight (Zero Hang in Offline Sandboxes)**:
   - Verifies host is `Linux` `x86_64` (upstream Rattle/AnTT requirement).
   - Verifies both `cargo` and `git` are installed on `$PATH`.
   - Executes a bounded reachability probe with terminal prompts disabled:
     ```bash
     GIT_TERMINAL_PROMPT=0 timeout 10 git ls-remote --heads https://github.com/anthropics/rattle.git
     ```
   - If any check fails (offline sandbox, missing Rust/Cargo, or non-x86-64 host), auto-build exits cleanly in `<10s` with an exact reason string (`github_unreachable_or_offline_sandbox`, `missing_toolchain`, or `unsupported_host_arch_*`) and proceeds to measure Zag and C++.
4. **Bounded Real Source Build (`build_rattle_from_source.sh`)**:
   - On online Linux x86-64 CI runners (e.g., GitHub Actions Ubuntu 24.04 with Rust/Cargo + internet), invokes:
     ```bash
     RATTLE_COMMIT=3237c1496bb7566637d2bacf51c67d8c984d4e56 \
     ANTT_LOW_MEM_LINK=<1 if RAM < 24 GiB else 0> \
     timeout "${RATTLE_BUILD_TIMEOUT:-600}" \
       bash benchmarks/rattle-head-to-head/build_rattle_from_source.sh \
       --auto --no-proof-bench \
       --work-dir "$RATTLE_BUILD_CACHE/src" \
       --out-dir "$RATTLE_BUILD_CACHE/out"
     ```
   - **Tier 1 (16 GiB CI runners)**: Compiles the real Rust `antt` proof checker from pinned source (`--no-proof-bench` avoids wasting budget on unrelated AnTT fixtures; `ANTT_LOW_MEM_LINK=1` prevents fat-LTO OOM on 16 GiB hosts).
   - **Tier 2 (>=32 GiB RAM, >=100 GB disk, AVX2, Bazel)**: Also runs the full 5-stage Rattle bootstrap (`rattle/bootstrap.sh`) and Bazel `zlib`/`ray_tracer` builds.
   - Records exact build wall-clock ms and peak RSS KiB via `/usr/bin/time -v`.
5. **Actual Equivalent Workload Execution**:
   - **Tier 1 AnTT (`adler32_roundtrip.antt`)**: Generates `antt-project.json` mounting `std` → `<rattle>/antt/lib` and `native` → `<rattle>/antt/lib/native`, then runs `$RUNS` measured cold checks with an isolated `ANTT_CACHE_DIR=$(mktemp -d)` per repetition (`env ANTT_CACHE_DIR="$fresh_cache" "$ANTT_BIN" check "$antt_proj/src"`). Records real median verification wall-clock ms and peak RSS KiB. Any non-zero exit fails closed as `UNMEASURED (antt check exited <rc>)`.
   - **Tier 2 Native Rattle Binaries (`<workload>_rattle` or `<workload>.rtt`)**: Compiles `<workload>.rtt` if present with built `rattle` (recording real compile ms and RSS), executes `--verify` and `--bench <N>` across `$RUNS` repetitions, and enforces **100% golden stdout checksum equality** against Zag and `g++ -O3` via `assert_witness`.

---

## 4. Fail-Closed `COMPETITIVE_VERDICT=INCOMPLETE` Guard (Brutal Honesty Rule)

To permanently prevent fabricated numbers, partial-build victory claims, or README-target substitutions, `run_equivalent_head_to_head.sh` and `tests/run_freedom_ci_gate.sh` enforce a strict binary verdict contract:

1. **Per-Workload Status**: Each workload emits:
   ```text
   WORKLOAD_RATTLE_STATUS workload=<name> rattle_status=<MEASURED|UNMEASURED> verify_measured=<0|1> bench_measured=<0|1> reason=<exact_reason>
   ```
   A workload reaches `rattle_status=MEASURED` **if and only if** an actual source-built Rattle binary executed `--bench` on the exact equivalent workload AND passed `assert_witness` matching the exact independent golden checksum. Tier-1 AnTT proof verification alone is reported honestly as `MEASURED_VERIFY_ONLY` in the matrix while keeping `rattle_status=UNMEASURED` for native execution with the exact Tier-2 shortfall reason.
2. **Global Competitive Verdict**:
   - If **ANY** Rattle workload binary could not be built or executed (or if Zag was not executed), the harness MUST emit:
     ```text
     rattle_status=UNMEASURED measured_workloads=<K>/3 build_state=<state> reason=<exact_reason>
     COMPETITIVE_VERDICT=INCOMPLETE (actual equivalent Rattle execution required before declaring victory)
     ```
   - The harness emits:
     ```text
     COMPETITIVE_VERDICT=MEASURED_HEAD_TO_HEAD (both Zag and actual Rattle executed all 3/3 equivalent workloads with 100% checksum match)
     ```
     **ONLY** when BOTH Zag (`znc` Freedom-ON) AND actual Rattle binaries executed ALL 3 equivalent workloads on the same host and matched every independent golden checksum bit-for-bit.
3. **CI Gate Enforcement**: `tests/run_freedom_ci_gate.sh` (`wave10c_rattle_equiv`) programmatically asserts that `COMPETITIVE_VERDICT=MEASURED_HEAD_TO_HEAD` can **never** appear whenever any `rattle_status=UNMEASURED` line is present, and verifies that both Markdown and TSV reports were written.

---

## 5. Exact Parity Matrix: Zag vs. Rattle vs. C++ (`g++ -O3`)

### 5.1 Per-Workload Equivalence & Execution Matrix

| Dimension | Zag (`znc --no-freedom` & Freedom-ON) | Anthropic Rattle (`anthropics/rattle@3237c149`) | C++ Reference (`g++ -std=c++17 -O0` & `-O3`) |
|---|---|---|---|
| **Workload 1 (`adler32_roundtrip`)** | `adler32_roundtrip.zag` (`--verify` + `--bench N`), native ELF | Tier 1: `adler32_roundtrip.antt` (`antt check`, fresh `ANTT_CACHE_DIR`); Tier 2: `adler32_roundtrip_rattle` / `.rtt` (RFC 1950/1951 wire-compatible with `examples/zlib`) | `adler32_roundtrip.cpp` (`--verify` + `--bench N`), native ELF |
| **Workload 2 (`ray_tracer`)** | `ray_tracer.zag` (Q16.16 bit-exact, `--verify` + `--bench N`) | Tier 2: `ray_tracer_rattle` / `.rtt` (must match exact Q16.16 `HITS` & 48-bit `CHECKSUM`; `UNMEASURED` until Tier-2 binary executes) | `ray_tracer.cpp` (Q16.16 bit-exact, `--verify` + `--bench N`) |
| **Workload 3 (`equiv_verify`)** | `equiv_verify.zag` (6 algebraic/bit-vector/bounds obligations, `--verify` + `--bench N`) | Tier 2: `equiv_verify_rattle` / `.rtt` (must match `OBLIGATIONS=6/6 VERIFIED=1 DIGEST=31920043327567`; `UNMEASURED` until built) | `equiv_verify.cpp` (identical 6 obligations, `--verify` + `--bench N`) |
| **Correctness Gate** | Exit `0` + `VERIFIED=1` + exact golden checksum/digest match | Tier 1: `antt check` exit `0` (fail-closed on rejection); Tier 2: Exit `0` + `VERIFIED=1` + exact golden checksum match | Exit `0` + `VERIFIED=1` + exact golden checksum/digest match |
| **Compile & Opt Overhead** | Cold (`--no-foreground-cache`) + warm compile ms, RSS, ELF size, SHA-256 & `cmp -l` byte diff (`--no-freedom` vs Freedom-ON) | Source build wall ms & peak RSS (`build_rattle_from_source.sh`), plus per-workload compile ms & RSS when Tier-2 `rattle` builds `.rtt` | Cold compile ms, RSS, binary size (`-O0` vs `-O3`) |
| **Verification Measurement** | Median `--verify` wall ms & peak RSS across `RUNS` repetitions | Median `antt check` wall ms & peak RSS across `RUNS` cold-cache repetitions (Tier 1) / `--verify` (Tier 2) | Median `--verify` wall ms & peak RSS across `RUNS` repetitions |
| **Runtime Measurement** | 1 untimed warmup + median `--bench N` wall ms, peak RSS, throughput (`MiB/s`, `Mrays/s`, `suites/s`) | 1 untimed warmup + median `--bench N` wall ms, peak RSS, throughput (Tier 2 only; `UNMEASURED` on Tier-1-only runners) | 1 untimed warmup + median `--bench N` wall ms, peak RSS, throughput |
| **Offline Sandbox Status** | `MEASURED` (when `znc` present) | `UNMEASURED` (`github_unreachable_or_offline_sandbox`) → `COMPETITIVE_VERDICT=INCOMPLETE` | `MEASURED` (when `g++` present) |
| **16 GiB Online Linux x86-64 CI Runner** | `MEASURED` | Tier 1 `adler32_roundtrip.antt`: `MEASURED_VERIFY_ONLY`; Tier 2 runtime: `UNMEASURED` (<32 GiB RAM / Bazel) → `COMPETITIVE_VERDICT=INCOMPLETE` | `MEASURED` |
| **32+ GiB / 100+ GB AVX2 Online Host** | `MEASURED` | Tier 1 + Tier 2 buildable (`--auto`); `MEASURED_HEAD_TO_HEAD` unlocked ONLY once all 3 equivalent Rattle binaries execute & match checksums | `MEASURED` |

### 5.2 Independent Measurement Axes (`run_equivalent_head_to_head.sh`)

| Axis | How It Is Isolated | What It Proves |
|---|---|---|
| **1. Verification Time & RSS** | `--verify` mode (Zag / C++) vs. cold-cache `antt check` (Rattle Tier 1) | Cost of checking the exact same obligations without benchmark loop noise |
| **2. Optimization Overhead** | `znc --no-freedom` vs. `znc` (Freedom-ON); `g++ -O0` vs. `g++ -O3`; Rattle `-O0` vs. `-O3` | Exact compile-time delta, RSS delta, binary size delta, and **ELF differing byte count** (`cmp -l` + SHA-256) |
| **3. Compilation Cost** | Cold compile (`--no-foreground-cache`) + warm/incremental compile + peak RSS (`/usr/bin/time -v`) + binary size | Foreground developer iteration speed and toolchain memory footprint |
| **4. Executable Performance** | Untimed warm-up + `RUNS` timed repetitions of `--bench <N>` with mandatory golden checksum assertion on every run | Real native throughput (`MiB/s`, `Mrays/s`, `suites/s`) after proving output equivalence |

---

## 6. Honest Comparison of Verification Strength & Trade-Offs

A rigorous engineering comparison must never blur **what** each system proves. Zag and Rattle currently occupy distinct points on the verification-vs.-toolchain-weight frontier:

### Where Anthropic's Rattle / AnTT Currently Has Stronger Formal Generality

- **Full Cartesian Cubical Dependent Type Theory**: AnTT supports arbitrary universally quantified theorems ($\forall x : \mathbb{N}$), indexed/higher inductive types, and automated linear arithmetic (`omega`) checked by a small kernel (`antt-core` slow kernel modeled in Lean). For example, `adler32_roundtrip.antt` proves `fold16 x % 65521 ≡ x % 65521` symbolically for *all* natural numbers $x \in \mathbb{N}$, not only over a finite tested range.
- **End-to-End Verified Compiler Backend**: Rattle proves MIR-to-x86-64 refinement down to a formal x86-TSO processor and Linux syscall model (including verified inline AVX2/AVX-512 assembly kernels in `examples/zlib` and `examples/ray_tracer`).
- **Known Rattle Limitations (from `anthropics/rattle` README & Threat Model)**:
  - Heavy bootstrap cost: ~15 min / 9 GiB RAM for Tier 1 (`antt` via Rust nightly + C compiler for `mimalloc`), and **4–6 hours / 32 GiB RAM / 100 GB disk** for full Tier 2 5-stage bootstrap + Bazel tests.
  - x86-64 Linux with AVX2 only (no ARM64, no macOS, no freestanding/glibc-independent multi-target matrix).
  - Unverified surface-to-MIR frontend and unverified `rattle` host executable linking AnTT + musl; stack/heap overflow aborts remain outside the termination guarantee.

### Where Zag Currently Leads (and What Remains to Close)

- **Zero-Dependency Self-Hosted Compilation**: `znc` compiles directly to native static/dynamic/object ELF executables with no mandatory Rust, Cargo, Bazel, LLVM, or C toolchain dependency, and bootstraps to a byte-identical fixpoint in seconds rather than hours.
- **Multi-Target Reach & Effect/Resource Safety**: Native backends for x86-64 Linux, AArch64 Linux, and i686 Linux, with compile-time effect propagation (`@pure`, `@noalloc`, `@realtime`, `@io`) and ownership/borrow checking integrated into ordinary compilation.
- **Unified Freedom-Space Optimization & Precise Telemetry**: Freedom-ON explores permitted implementations automatically under explicit programmer constraints (`F(S,C,H)`), emitting verifiable telemetry (`invoked=`, `zir_invoked=`, `zir_verified=`, `rewrites=`, `rejected=`, `native_invoked=`, `native_derived=`, `native_effect=`, `proof_ok=`) gated in `tests/run_freedom_ci_gate.sh` alongside Wave 10A-v2 (20-problem ablation, Barrett signed max `8587968514`, unsound-sampling rejection, hardware timing) and Wave 10B-v2 (all 32 pillar combinations + hardware timing).
- **Honest Gap to Close in Zag**: Zag's current `--verify` obligations in this suite rely on **constructive finite-domain exhaustion** (complete over bounded domains such as all `1,481,281` Adler-32 `s1` values and all `131,072` frame-0 ray-sphere AABB pairs) plus structured boundary witnesses, rather than a general dependent-type kernel proving universal $\forall x : \mathbb{N}$ theorems and machine-code refinement down to an ISA model. Closing that symbolic-proof generality gap via universal compositional proof certificates (without sacrificing Zag's sub-second zero-dependency compilation) remains a primary ongoing research objective.

---

## 7. Strict Non-Fabrication & Reproducibility Rules

1. **Zero fabricated Rattle numbers**: On runners without a real source-built `antt` / `rattle` toolchain (such as offline sandboxes or <32 GiB CI runners for Tier 2), `run_equivalent_head_to_head.sh` emits `rattle_status=UNMEASURED` with the exact root cause and prints `COMPETITIVE_VERDICT=INCOMPLETE (actual equivalent Rattle execution required before declaring victory)`.
2. **Never substitute README targets**: Rattle's published README performance claims (e.g. zlib vs. libdeflate on Zen 5, ray tracer vs. Embree on Ice Lake) are NOT measured on our equivalent workloads or host hardware and MUST NEVER appear in benchmark result tables.
3. **Fail-closed on AnTT adapter mismatch**: If a real `antt` build rejects any syntax detail in `adler32_roundtrip.antt`, the runner records `UNMEASURED (antt check exited <rc>)` with the stderr log rather than silently treating it as passed.
4. **No victory without dual execution**: Head-to-head speedup verdicts require BOTH Zag (`znc`) AND actual source-built Rattle executables running the exact same equivalent workloads on the exact same machine with 100% matching golden checksums.
