# Wave 10B: Unified 5-Pillar Synergy Architecture & Integrated Working Programs

## 1. Scientific Mandate & Core Thesis

Wave 10B directly tests the founder's core hypothesis for Zag:

> *Combine implementation freedom, hardware cost modeling, effect verification, constructive synthesis, and reusable mathematical discoveries. Test these systems individually and together. Determine whether their combination creates capabilities that the individual components cannot demonstrate. Demonstrate the resulting capabilities in working, integrated programs while maintaining the performance-first objective, correctness, and explicit programmer constraints.*

Formally, Zag's unified optimization problem over a specification $S$, hard programmer effect/WCET contract $C$, target microarchitecture $H$, and verified lemma bank $\mathcal{L}$ is:

$$P^* = \arg\min_{P \in \mathcal{F}(S, C, \mathcal{L})} \text{Cost}_{\mu\text{arch}}(P, H)$$

where the permitted freedom space is constructed jointly by:
1. **Pillar 1 — Implementation Freedom (`FUS_P_FREEDOM`)**: Algorithmic and representation equivalence classes (e.g., deferred block reduction, lookup tables, caller-owned ring buffers, hoisted reciprocals).
2. **Pillar 2 — Microarchitectural Hardware Cost Model (`FUS_P_MICROARCH`)**: Target-specific hardware models (`x86-64-baseline-sse2`, `x86-64-avx2`, `x86-64-avx512`, `arm64-apple-silicon`, `arm64-neoverse-v2`) scoring non-pipelined 64-bit division stalls, ALU critical path vs. superscalar ILP/unrolling, branch misprediction penalty, L1D-to-L2 cache-spill cliffs, and SIMD throughput width.
3. **Pillar 3 — Effect & WCET Verification (`FUS_P_EFFECTS`)**: Hard contract enforcement for Zag's compiler-checked `@noalloc`, `@realtime`, and `@pure` capabilities plus worst-case execution cycle (WCET) bounds.
4. **Pillar 4 — Constructive Proof-Carrying Synthesis (`FUS_P_SYNTH`)**: Constructive derivation and witness verification of superior implementations not present in the naive baseline, emitting deterministic proof digests.
5. **Pillar 5 — Reusable Mathematical Discoveries (`FUS_P_REUSE`)**: Cross-kernel verified lemma bank that amortizes derivation cost to zero on downstream kernels.

---

## 2. Constructively Derived & Reused Mathematical Lemmas

Every mathematical transform used in the three integrated Zag binaries is constructively derived, verified inside `selfhost/freedom_unified_synergy.zag`, and independently verified over the full operating domain:

### Lemma #1 — Exact Division-Free Barrett mod-65521 (`LEMMA_BARRETT_MOD_65521`)
For RFC 1950 Adler-32 with deferred block size $\text{NMAX} = 5552$, starting from $0 \le s_1, s_2 < 65521$ and worst-case byte value $255$:
- $s_{1,\max} = 65520 + 5552 \cdot 255 = 1{,}481{,}280$
- $s_{2,\max} = 65520 + 5552 \cdot 65520 + 255 \cdot \frac{5552 \cdot 5553}{2} = 4{,}294{,}694{,}160 < 2^{32}$

Choose shift $s = 46$ and multiplier $m = \lfloor 2^{46} / 65521 \rfloor = 1{,}073{,}987{,}640$, with remainder $\varepsilon = 2^{46} - 65521m = 17{,}224$:
- **Zero signed `i64` overflow**: $x \cdot m \le (2^{63} - 1)$ for all $0 \le x \le 8{,}587{,}968{,}514$ (over $2\times$ the worst-case $s_{2,\max}$). Note that $s = 47, m = 2{,}147{,}975{,}281$ would overflow signed `i64` at $s_{2,\max}$ ($9.2249 \times 10^{18} > 2^{63}-1$), so constructive interval checking is essential!
- **Exact single-correction proof**: Let $q = \lfloor x m / 2^{46} \rfloor$ and $r = x - 65521 q$. Since $m / 2^{46} < 1 / 65521$, $r \ge 0$ always. Since $q > xm / 2^{46} - 1$, $r < x \varepsilon / 2^{46} + 65521 < 2 \cdot 65521$ for all $x \le 267{,}686{,}396{,}148{,}670$. Therefore a single `if (r >= 65521) { r = r - 65521; }` yields exact $x \bmod 65521$ with **zero hardware `idiv` instructions**.

### Lemma #2 — Branchless Signed `i64` Min/Max (`LEMMA_BRANCHLESS_MINMAX_I64`)
Zag's native backends guarantee arithmetic right shift on signed `i64` (`tests/run_shift_signedness.sh`). For $|a|, |b| < 2^{62}$:
- $d = a - b$, $\text{mask} = d \gg 63 \in \{0, -1\}$
- $\min(a, b) = b + (d \mathbin{\&} \text{mask})$
- $\max(a, b) = a - (d \mathbin{\&} \text{mask})$

Eliminates all 9 data-dependent slab swap/clamp branches per AABB test in Program #2 and is reused directly for match-length clamping in Program #3.

### Lemma #3 — Exact Shift-Add Constant Multiplication (`LEMMA_SHIFTADD_MUL_65599`)
For SDBM hash multiplier $C = 65599 = 2^{16} + 2^{6} - 1$:
- $k \cdot 65599 \equiv (k \ll 16) + (k \ll 6) - k$

Replaces both `imul` and prime `% 4093` division with 3 single-cycle ALU operations plus power-of-2 bitmask `& 4095`.

---

## 3. Individual vs. Combined 7-Mode Ablation Matrix

Executed deterministically by `tests/freedom_unified_synergy_test.zag` across all three real workload specs (`ADLER32_REALTIME_STREAM`, `RAY_AABB_PACKET_3D`, `LZ77_HASH_CHAIN_PIPELINE`) on `x86-64-avx2` (and cross-checked on `arm64-apple-silicon`):

| # | Configuration Mode | Active Pillars | Total Cycles (x86-64 AVX2) | Speedup vs. Baseline | Effects Valid (`@noalloc`/`@realtime`) | WCET Valid | Proofs Verified | Cross-Kernel Reuse Hits | Derivation Ops Saved | Emergent All-Pass |
|---|---|---|---:|---:|:---:|:---:|:---:|---:|---:|:---:|
| 1 | `BASELINE_ONLY` | None | `344,681` | `1.00x` | NO | NO | NO | `0` | `0` | **NO** |
| 2 | `FREEDOM_ONLY` | Freedom | `107,755` | `3.20x` | **NO** (heap LUT/cache) | NO | NO | `0` | `0` | **NO** |
| 3 | `MICROARCH_ONLY` | Microarch | `344,681` | `1.00x` | NO | NO | NO | `0` | `0` | **NO** |
| 4 | `EFFECTS_ONLY` | Effects | `344,681` | `1.00x` | NO | NO | NO | `0` | `0` | **NO** |
| 5 | `SYNTH_ONLY` | Synth | `73,619` | `4.68x` | **NO** (heap memo) | NO | YES | `0` | `0` | **NO** |
| 6 | `REUSE_WITHOUT_SYNTH` | Freedom+Microarch+Effects+Reuse | `29,264` | `11.78x` | YES | NO | NO | `0` (empty bank) | `0` | **NO** |
| 7 | **`UNIFIED_5_PILLAR`** | **All 5 Pillars Jointly** | **`9,900`** | **`34.82x`** | **YES** | **YES** | **YES** | **`2`** | **`2,360`** | **YES** |

### Why No Individual Component Can Replicate the Unified Result
- **Without Synthesis (`REUSE_WITHOUT_SYNTH`)**: Even with 4 of 5 pillars active, the lemma bank remains empty and the compiler is trapped at `29,264` cycles (`2.96x` slower than unified, missing WCET bounds and carrying zero constructive proofs).
- **Without Effects (`FREEDOM_ONLY`, `SYNTH_ONLY`)**: Pure cost/op-count search gets lured by heap-allocated lookup tables, BVH caches, and dynamic memo buffers that violate `@noalloc @realtime` and spill L1D cache.
- **Without Microarch Cost Modeling (`FREEDOM_ONLY`, `SYNTH_ONLY`)**: Naive op-count ranking ignores 28-cycle `idiv` stalls, L1D cache cliffs, branch mispredict penalties, and unroll/SIMD throughput.
- **Without Reuse (`SYNTH_ONLY`)**: Downstream kernels (`LZ77_HASH_CHAIN_PIPELINE`) pay full re-derivation cost instead of reusing Lemma #1 (`Barrett mod-65521`) and Lemma #2 (`Branchless min/max`) from upstream kernels (`2,360` derivation ops saved in `UNIFIED_5_PILLAR`).
- **Hardware-Adaptive Proof**: Running the exact same matrix on `arm64-apple-silicon` adjusts cycle totals (`184,266 -> 13,003`, `14.17x`, reflecting Apple Silicon's lower 14-cycle `udiv` latency and 128-bit NEON width) while still proving that **only** `UNIFIED_5_PILLAR` passes all four emergence criteria.

---

## 4. Integrated End-to-End Working Programs

All three programs compile to standalone native ELF executables via `znc`, enforce genuine Zag `@noalloc @realtime` annotations on their hot compute kernels, verify bit-exact mathematical equivalence, and support `--mode verify | naive | unified`:

1. **`examples/wave10_realtime_adler_stream.zag`** — RFC 1950 Adler-32 Streaming Checksum & Zero-Allocation Packet Framer
   - Workload: 64 KiB deterministic payload across 7 edge-case lengths (`0, 1, 5551, 5552, 5553, 16384, 65536`) for verification; 200 iterations (`13,107,200` bytes) for wall-clock A/B benchmarking.
   - Expected RFC 1950 checksum (matches `zlib.adler32`): `1278969714`.
2. **`examples/wave10_branchless_ray_packet.zag`** — 3D Ray-AABB & Ray-Sphere Packet Intersection Engine
   - Workload: `64 x 64 x 8 = 32,768` rays against `16` bounded spheres/AABBs using exact fixed-point reciprocal scale `SCALE = 720720 = LCM(1..16)` (zero division rounding drift); 8 packets (`262,144` rays / `4,194,304` intersection tests) for wall-clock A/B benchmarking.
   - Verified exact hit count: `2098` per packet with bit-identical distance hash across naive and unified kernels.
3. **`examples/wave10_lz_hash_pipeline.zag`** — LZ77 Hash-Chain Lossless Compressor + Decompressor + Adler-32 Integrity Pipeline
   - Workload: 32 KiB structured telemetry stream compressed (`32768 -> 3768` bytes, `8.70x` lossless ratio), decompressed byte-for-byte identically, and integrity-checked via reused Barrett Adler-32 (`868675876`); 20 full pipeline iterations (`655,360` bytes) for wall-clock A/B benchmarking.
   - Directly demonstrates **Pillar 5 cross-kernel reuse**: integrates Lemma #1 (from Program #1), Lemma #2 (from Program #2), and Lemma #3 (newly synthesized shift-add 65599) in one `@noalloc @realtime` pipeline.

---

## 5. Exact Reproduction Commands

From the `zag-poc/` root directory (with native `znc` built):

```bash
# Run the complete Wave 10B gate:
#   1. 7-mode Individual-vs-Combined synergy matrix (x86-64 AVX2 + ARM64 Apple Silicon)
#   2. Program #1 Adler-32 verify + wall-clock naive vs unified benchmark
#   3. Program #2 3D Ray Packet verify + wall-clock naive vs unified benchmark
#   4. Program #3 LZ77 Lossless Pipeline verify + wall-clock naive vs unified benchmark
#   5. Negative @noalloc @realtime compiler rejection proof
bash tests/run_wave10_synergy.sh
```

To run any individual deliverable directly:

```bash
./znc tests/freedom_unified_synergy_test.zag -o /tmp/synergy_test --no-zagd --no-analyze --no-foreground-cache
/tmp/synergy_test

./znc examples/wave10_realtime_adler_stream.zag -o /tmp/adler_stream --no-zagd --no-analyze --no-foreground-cache
/tmp/adler_stream --mode verify
/tmp/adler_stream --mode naive
/tmp/adler_stream --mode unified

./znc examples/wave10_branchless_ray_packet.zag -o /tmp/ray_packet --no-zagd --no-analyze --no-foreground-cache
/tmp/ray_packet --mode verify
/tmp/ray_packet --mode naive
/tmp/ray_packet --mode unified

./znc examples/wave10_lz_hash_pipeline.zag -o /tmp/lz_pipeline --no-zagd --no-analyze --no-foreground-cache
/tmp/lz_pipeline --mode verify
/tmp/lz_pipeline --mode naive
/tmp/lz_pipeline --mode unified
```
