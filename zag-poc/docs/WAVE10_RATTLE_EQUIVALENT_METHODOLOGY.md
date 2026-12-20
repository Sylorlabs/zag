# Wave 10C: Equivalent-Workload Rattle vs. Zag Benchmarking Methodology

## 1. Why Earlier Comparisons Were Scientifically Invalid

Earlier exploratory timings measured Anthropic's **AnTT** proof checker (`anthropics/rattle@3237c1496bb7566637d2bacf51c67d8c984d4e56`) checking bundled dependent-type libraries against unrelated Zag proof modules. That comparison suffered from four fatal confounds:

1. **Different mathematical problems**: Checking higher inductive types or Mathlib ports in AnTT performs completely different work than checking algebraic/bit-vector proof certificates in Zag.
2. **No shared input/output witness**: Without an identical deterministic input corpus and bit-exact verified output checksum, runtime timings cannot prove that both executables computed the same function.
3. **Conflated phases**: Mixing compile time, proof verification time, optimization overhead, and executable runtime into a single wall-clock number hides whether a speedup comes from faster verification, skipping optimization, or faster emitted machine code.
4. **Build automation ≠ head-to-head victory**: Having a pinned source-build script (`build_rattle_from_source.sh`) or quoting Rattle's published README targets is not a head-to-head measurement.

Wave 10C eliminates all four confounds by pinning **three 100% equivalent computational and verification workloads** with identical inputs, identical bit-exact outputs, and explicitly separated measurement phases.

---

## 2. Equivalent Workload Suite & Bit-Exact Ground Truth

All three workloads live under `benchmarks/rattle-head-to-head/equivalent_workloads/` and are implemented identically in pure Zag (`.zag`, zero-import native `znc` syntax) and C++ (`.cpp`, compiled at both `-O0` and `-O3`), with matching AnTT proof obligation specs (`.antt`) for Tier 1 Rattle source builds.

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

## 3. Independent Measurement Protocol (`run_equivalent_head_to_head.sh`)

The harness measures and reports **four independent axes** in both Markdown and machine-readable TSV:

| Axis | How It Is Isolated | What It Proves |
|---|---|---|
| **1. Verification Time & RSS** | `--verify` mode (Zag / C++) vs. `antt check --no-cache` (Rattle Tier 1) | Cost of checking the exact same obligations without benchmark loop noise |
| **2. Optimization Overhead** | `znc --no-freedom` vs. `znc` (Freedom-ON); `g++ -O0` vs. `g++ -O3`; Rattle `--unproved`/`-O0` vs. `-O3` | Exact compile-time delta, RSS delta, binary size delta, and **ELF differing byte count** (`cmp -l` + SHA-256) |
| **3. Compilation Cost** | Cold compile (`--no-foreground-cache`) + warm/incremental compile + peak RSS (`/usr/bin/time -v`) + binary size | Foreground developer iteration speed and toolchain memory footprint |
| **4. Executable Performance** | Untimed warm-up + `RUNS` timed repetitions of `--bench <N>` with mandatory golden checksum assertion on every run | Real native throughput (`MiB/s`, `Mrays/s`, `suites/s`) after proving output equivalence |

---

## 4. Honest Comparison of Verification Strength & Trade-Offs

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
- **Unified Freedom-Space Optimization**: Freedom-ON explores permitted implementations automatically under explicit programmer constraints (`F(S,C,H)`), with `--no-freedom` vs. Freedom-ON diffs measurable directly in `run_equivalent_head_to_head.sh`.
- **Honest Gap to Close in Zag**: Zag's current `--verify` obligations in this suite rely on **constructive finite-domain exhaustion** (complete over bounded domains such as all `1,481,281` Adler-32 `s1` values and all `131,072` frame-0 ray-sphere AABB pairs) plus structured boundary witnesses, rather than a general dependent-type kernel proving universal $\forall x : \mathbb{N}$ theorems and machine-code refinement down to an ISA model. Closing that symbolic-proof generality gap via universal compositional proof certificates (without sacrificing Zag's sub-second zero-dependency compilation) is a primary Wave 10+ research objective.

---

## 5. Strict Non-Fabrication & Reproducibility Rules

1. **Zero fabricated Rattle numbers**: On runners without a real source-built `antt` / `rattle` toolchain (such as offline sandboxes or <16 GiB CI runners), `run_equivalent_head_to_head.sh` emits `UNMEASURED (Rattle binary not built on this runner; run build_rattle_from_source.sh on a 16+ GiB online Linux host)`.
2. **Never substitute README targets**: Rattle's published README performance claims (e.g. zlib vs. libdeflate on Zen 5, ray tracer vs. Embree on Ice Lake) are NOT measured on our equivalent workloads or host hardware and MUST NEVER appear in benchmark result tables.
3. **Fail-closed on AnTT adapter mismatch**: If a real `antt` build rejects any syntax detail in `adler32_roundtrip.antt`, the runner records `FAILED_ADAPTER` with the exact exit code and stderr log rather than silently treating it as passed.
4. **No victory without dual execution**: Head-to-head claims require both Zag (`znc`) and source-built Rattle executables running the exact same workloads on the exact same machine with 100% matching golden checksums.
