# Wave 10B (v2): Unified 5-Pillar Synergy Architecture, Complete 32-Configuration ($2^5$) Truth Table & Real Hardware Benchmarking

## 1. Scientific Mandate & Core Thesis

Wave 10B tests the foundational systems hypothesis of Zag:

> *Combine implementation freedom, hardware cost modeling, effect verification, constructive synthesis, and reusable mathematical discoveries. Test these systems individually and together across the complete combinatorial configuration space. Prove that every single pillar is strictly necessary—and that their combination creates verified, effect-safe, hardware-optimal capabilities that no subset of four or fewer pillars can achieve. Validate on real native executables with honest wall-clock hardware benchmarking.*

Formally, Zag solves the constrained joint optimization problem over a functional specification $S$, hard programmer effect/WCET contract $C$, target microarchitecture $H$, and cross-kernel verified lemma bank $\mathcal{L}$:

$$P^* = \arg\min_{P \in \mathcal{F}(S, C, \mathcal{L})} \text{Cost}_{\mu\text{arch}}(P, H)$$

Across all five binary compilation pillars:

| Bit | Value | Pillar Constant | Role in Joint Optimization |
|---:|---:|---|---|
| 0 | `1` | `P1_FREEDOM` | Equivalence-class / algorithmic & representation freedom space (NMAX=5552 deferral, hoisted reciprocals, power-of-2 hash-chain ring buffer) |
| 1 | `2` | `P2_MICROARCH` | Target microarchitectural cost model in milli-cycles (`mcyc`): 64-bit `idiv` stalls, `imul` Port-1 contention vs multi-port ALU `shl+add`, superscalar ILP/unrolling, branch mispredict pipeline flushes, L1D/L2 cache cliffs, SIMD width |
| 2 | `4` | `P3_EFFECTS` | Hard compile-time effect & safety contract verification (`@noalloc`, `@realtime`, `@pure`, bounded tail jitter) |
| 3 | `8` | `P4_SYNTHESIS` | Constructive proof-carrying mathematical synthesis with independent witness verification and deterministic proof digests |
| 4 | `16` | `P5_REUSE` | Cross-kernel verified mathematical law cache amortizing derivation & proof time across downstream kernels |

---

## 2. Constructively Derived & Reused Mathematical Lemmas

Every mathematical transform used in the three integrated Zag workloads is constructively synthesized and witness-verified inside `selfhost/freedom_unified_synergy.zag`:

### Lemma #1 — Exact Division-Free Barrett mod-65521 (`LEMMA_BARRETT_MOD_65521`)
For RFC 1950 Adler-32 with deferred block size $\text{NMAX} = 5552$, starting from $0 \le s_1, s_2 < 65521$ and worst-case byte value $255$:
- $s_{1,\max} = 65520 + 5552 \cdot 255 = 1{,}481{,}280$
- $s_{2,\max} = 65520 + 5552 \cdot 65520 + 255 \cdot \frac{5552 \cdot 5553}{2} = 4{,}294{,}694{,}160 < 2^{32}$

Choose shift $s = 46$ and multiplier $m = \lfloor 2^{46} / 65521 \rfloor = 1{,}073{,}987{,}640$, with remainder $\varepsilon = 2^{46} - 65521m = 17{,}224$:
- **Overflow-free in signed `i64`**: $x \cdot m \le 2^{63} - 1$ for all $0 \le x \le 8{,}587{,}968{,}514$ (over $2\times$ worst-case $s_{2,\max}$). By contrast, $s = 47$ overflows signed `i64` at $s_{2,\max}$.
- **Single-correction exactness**: $q = \lfloor xm / 2^{46} \rfloor$, $r = x - 65521q \in [0, 2 \cdot 65521)$ across $[0, 2.67 \times 10^{14}]$, so one conditional subtraction yields exact $x \bmod 65521$ with zero `idiv` instructions (`513` witnesses checked, `1,400` derivation ops).

### Lemma #2 — Branchless Signed `i64` Min/Max (`LEMMA_BRANCHLESS_MINMAX_I64`)
Using Zag's guaranteed arithmetic right shift on signed `i64` (`|a|, |b| < 2^{62}`):
- $d = a - b$, $\text{mask} = d \gg 63 \in \{0, -1\}$
- $\min(a, b) = b + (d \mathbin{\&} \text{mask})$, $\max(a, b) = a - (d \mathbin{\&} \text{mask})$

Eliminates all data-dependent slab swap/clamp branches in Program #2 and is reused directly for match-length clamping in Program #3 (`256` witnesses checked, `960` derivation ops).

### Lemma #3 — Exact Shift-Add Constant Multiplication (`LEMMA_SHIFTADD_MUL_65599`)
For SDBM hash multiplier $C = 65599 = 2^{16} + 2^{6} - 1$:
- $k \cdot 65599 \equiv (k \ll 16) + (k \ll 6) - k$

Eliminates single-port `imul` contention and prime `% 4093` division (`256` witnesses checked, `780` derivation ops).

---

## 3. Complete 32-Configuration ($2^5$) Truth Table (Modeled Microarch Costs)

> **Epistemic Clarity**: The table below reports **deterministic modeled metrics** computed by `selfhost/freedom_unified_synergy.zag` and verified by `tests/freedom_unified_synergy_test.zag` across all 3 workload specifications (`ADLER32_REALTIME_STREAM`, `RAY_AABB_PACKET_3D`, `LZ77_HASH_CHAIN_PIPELINE`) on `x86-64-avx2`. Real hardware wall-clock measurements are reported separately in Section 6.

Bit ordering in the 5-bit vector is `(P5 P4 P3 P2 P1)` = `(REUSE, SYNTHESIS, EFFECTS, MICROARCH, FREEDOM)`:

| Mask | Bits (`P5..P1`) | `valid_safe` | `wcet_valid` | `proved_correct` | `optimal_cost_mcyc` | `discoveries_applied` | `eq_rewrites` | `reuse_hits` | `total_compile_us_model` | `overall_pass` | Configuration Role |
|---:|:---:|:---:|:---:|:---:|---:|---:|---:|---:|---:|:---:|---|
| `0` | `00000` | `0` | `0` | `0` | `344,776,082` | `0` | `0` | `0` | `150` | **`0`** | `BASELINE_NONE` |
| `1` | `00001` | `0` | `1` | `0` | `9,163,174` | `0` | `3` | `0` | `225` | **`0`** | `SOLO_P1_FREEDOM` (illegal heap traps) |
| `2` | `00010` | `0` | `0` | `0` | `344,776,082` | `0` | `0` | `0` | `195` | **`0`** | `SOLO_P2_MICROARCH` |
| `3` | `00011` | `0` | `1` | `0` | `9,163,174` | `0` | `3` | `0` | `270` | **`0`** | `PARTIAL_SUBSET` (`P1+P2`, unsafe) |
| `4` | `00100` | `0` | `0` | `0` | `344,776,082` | `0` | `0` | `0` | `180` | **`0`** | `SOLO_P3_EFFECTS` (baseline jitter fails) |
| `5` | `00101` | `1` | `0` | `0` | `29,364,440` | `0` | `3` | `0` | `255` | **`0`** | `PARTIAL_SUBSET` (`P1+P3`) |
| `6` | `00110` | `0` | `0` | `0` | `344,776,082` | `0` | `0` | `0` | `225` | **`0`** | `PARTIAL_SUBSET` (`P2+P3`) |
| `7` | `00111` | `1` | `0` | `0` | `29,364,440` | `0` | `3` | `0` | `300` | **`0`** | `PARTIAL_SUBSET` (`P1+P2+P3`) |
| `8` | `01000` | `0` | `0` | `1` | `62,181,825` | `2` | `0` | `0` | `4,870` | **`0`** | `SOLO_P4_SYNTHESIS` (illegal local heap) |
| `9` | `01001` | `0` | `1` | `0` | `5,812,569` | `1` | `3` | `0` | `1,625` | **`0`** | `PARTIAL_SUBSET` (`P1+P4`, unsafe) |
| `10` | `01010` | `0` | `0` | `1` | `62,181,825` | `2` | `0` | `0` | `4,915` | **`0`** | `PARTIAL_SUBSET` (`P2+P4`, unsafe) |
| `11` | `01011` | `0` | `1` | `1` | `5,505,381` | `3` | `3` | `0` | `5,770` | **`0`** | `PARTIAL_SUBSET` (`P1+P2+P4`, unsafe) |
| `12` | `01100` | `1` | `0` | `0` | `343,405,493` | `2` | `0` | `0` | `3,500` | **`0`** | `PARTIAL_SUBSET` (`P3+P4`) |
| `13` | `01101` | `1` | `0` | `1` | `24,582,220` | `2` | `3` | `0` | `4,975` | **`0`** | `PARTIAL_SUBSET` (`P1+P3+P4`) |
| `14` | `01110` | `1` | `0` | `1` | `126,921,325` | `2` | `0` | `0` | `4,945` | **`0`** | `PARTIAL_SUBSET` (`P2+P3+P4`) |
| **`15`** | **`01111`** | **`1`** | **`1`** | **`1`** | **`9,934,815`** | **`3`** | **`3`** | **`0`** | **`5,800`** | **`0`** | **`LOO_NO_P5_REUSE`** |
| `16` | `10000` | `0` | `0` | `0` | `344,776,082` | `0` | `0` | `0` | `150` | **`0`** | `SOLO_P5_REUSE` (empty bank) |
| `17` | `10001` | `0` | `1` | `0` | `9,163,174` | `0` | `3` | `0` | `225` | **`0`** | `PARTIAL_SUBSET` (`P1+P5`, unsafe) |
| `18` | `10010` | `0` | `0` | `0` | `344,776,082` | `0` | `0` | `0` | `195` | **`0`** | `PARTIAL_SUBSET` (`P2+P5`) |
| `19` | `10011` | `0` | `1` | `0` | `9,163,174` | `0` | `3` | `0` | `270` | **`0`** | `PARTIAL_SUBSET` (`P1+P2+P5`, unsafe) |
| `20` | `10100` | `0` | `0` | `0` | `344,776,082` | `0` | `0` | `0` | `180` | **`0`** | `PARTIAL_SUBSET` (`P3+P5`) |
| `21` | `10101` | `1` | `0` | `0` | `29,364,440` | `0` | `3` | `0` | `255` | **`0`** | `PARTIAL_SUBSET` (`P1+P3+P5`) |
| `22` | `10110` | `0` | `0` | `0` | `344,776,082` | `0` | `0` | `0` | `225` | **`0`** | `PARTIAL_SUBSET` (`P2+P3+P5`) |
| **`23`** | **`10111`** | **`1`** | **`0`** | **`0`** | **`29,364,440`** | **`0`** | **`3`** | **`0`** | **`300`** | **`0`** | **`LOO_NO_P4_SYNTHESIS`** |
| `24` | `11000` | `0` | `0` | `1` | `62,181,825` | `2` | `0` | `2` | `2,518` | **`0`** | `PARTIAL_SUBSET` (`P4+P5`, unsafe) |
| `25` | `11001` | `0` | `1` | `0` | `5,812,569` | `1` | `3` | `0` | `1,625` | **`0`** | `PARTIAL_SUBSET` (`P1+P4+P5`, unsafe) |
| `26` | `11010` | `0` | `0` | `1` | `62,181,825` | `2` | `0` | `2` | `2,563` | **`0`** | `PARTIAL_SUBSET` (`P2+P4+P5`, unsafe) |
| **`27`** | **`11011`** | **`0`** | **`1`** | **`1`** | **`5,505,381`** | **`3`** | **`3`** | **`2`** | **`3,418`** | **`0`** | **`LOO_NO_P3_EFFECTS`** |
| `28` | `11100` | `1` | `0` | `0` | `343,405,493` | `2` | `0` | `1` | `2,544` | **`0`** | `PARTIAL_SUBSET` (`P3+P4+P5`) |
| **`29`** | **`11101`** | **`1`** | **`0`** | **`1`** | **`24,582,220`** | **`2`** | **`3`** | **`2`** | **`2,623`** | **`0`** | **`LOO_NO_P2_MICROARCH`** |
| **`30`** | **`11110`** | **`1`** | **`0`** | **`1`** | **`126,921,325`** | **`2`** | **`0`** | **`2`** | **`2,593`** | **`0`** | **`LOO_NO_P1_FREEDOM`** |
| **`31`** | **`11111`** | **`1`** | **`1`** | **`1`** | **`9,934,815`** | **`3`** | **`3`** | **`2`** | **`3,448`** | **`1`** | **`UNIFIED_ALL_5_PILLARS` (UNIQUE PASS)** |

**Half-Space Invariants Verified Across All 32 Configurations**:
- **All 16 configurations with `P3_EFFECTS = 0`** (`mask & 4 == 0`): `valid_safe == 0` (100% fail safety/effect boundaries).
- **All 16 configurations with `P4_SYNTHESIS = 0`** (`mask & 8 == 0`): `discoveries_applied == 0`, `proved_correct == 0`, `reuse_hits == 0`.
- **All 16 configurations with `P5_REUSE = 0`** (`mask & 16 == 0`): `reuse_hits == 0`, `derivation_ops_saved == 0`.
- **All 16 configurations with `P1_FREEDOM = 0`** (`mask & 1 == 0`): `eq_rewrites_applied == 0`, `wcet_valid == 0`.
- **Uniqueness**: Exactly **1 of 32** configurations (`mask = 31`) achieves `overall_pass == 1`.

---

## 4. Formal Single-Pillar Necessity Proofs (5 Leave-One-Out Ablations vs. `mask = 31`)

Every single pillar is strictly necessary: turning OFF any one pillar while leaving the other four ON strictly degrades a core metric and forces `overall_pass = 0`:

| Ablation | Missing Pillar | Selected Candidates (WL0 / WL1 / WL2) | Primary Degraded Metric vs. `mask = 31` | Verdict |
|---|---|---|---|---|
| **`mask = 30`** (`11110`) | **`P1_FREEDOM`** | `synth_local_per_byte_barrett` / `synth_local_branchless_idiv` / `synth_local_linear_barrett_reuse` | Misses all 3 equivalence-class rewrites (`eq_rewrites = 0` vs `3`), loses Lemma #3 (`disc = 2` vs `3`), modeled cost explodes **`12.78x`** (`126,921,325` vs `9,934,815` mcyc), fails WCET. | **NECESSARY** |
| **`mask = 29`** (`11101`) | **`P2_MICROARCH`** | `synth_barrett_nmax5552_u1_compact` / `synth_recip_branching_lowops` / `synth_imul_pow2_barrett_reuse` | Naive op-count picks compact scalar `u1`, branching slabs (25% mispredict cliff), and single-port **`imul`** (`56` ops) instead of multi-port **`shl+shl+sub`** (`74` ops) -> modeled cost degrades **`2.47x`** (`24,582,220` vs `9,934,815` mcyc), fails WCET. | **NECESSARY** |
| **`mask = 27`** (`11011`) | **`P3_EFFECTS`** | `synth_barrett_heap_memo_fast` / `synth_branchless_bvh_heap_hot` / `synth_shiftadd_heap_dict_fast` | Effect-blind microarch optimizer selects L1-resident heap-allocating/non-realtime trap candidates (`5,505,381` mcyc average-case!) that violate `@noalloc @realtime` -> **`valid_safe = 0`**. | **NECESSARY** |
| **`mask = 23`** (`10111`) | **`P4_SYNTHESIS`** | `deferred_nmax5552_idiv` / `hoisted_recip_branching` / `fixed_ring_imul_prime_mod` | Cannot constructively derive Barrett/branchless/shift-add lemmas -> **`discoveries_applied = 0`**, **`proved_correct = 0`**, empty reuse bank (`reuse_hits = 0`), modeled cost degrades **`2.96x`** (`29,364,440` vs `9,934,815` mcyc), fails WCET. | **NECESSARY** |
| **`mask = 15`** (`01111`) | **`P5_REUSE`** | Same optimal runtime candidates as `mask = 31` | Re-synthesizes Lemma #1 and Lemma #2 from scratch in WL2 -> **`reuse_hits = 0`** (vs `2`), **`0` derivation ops saved** (vs `2,360`), modeled compile time increases **`1.68x`** (`5,800 us` vs `3,448 us`, `+2,352 us` overhead). | **NECESSARY** |

---

## 5. Cross-Target Hardware Adaptation (5 Targets × 32 Masks = 160 Configurations)

`tests/freedom_unified_synergy_test.zag` executes the complete 32-configuration truth table across all 5 hardware profiles and verifies `fus_verify_32_uniqueness == 1`, `fus_verify_single_pillar_necessity == 1`, and all 4 half-space invariants on every target:

| Target Microarchitecture | `mask = 0` Baseline (`mcyc`) | `mask = 31` Unified (`mcyc`) | Modeled Speedup | Unique Pass (`1/32`) | All 5 LOO Proofs Pass |
|---|---:|---:|---:|:---:|:---:|
| `x86-64-baseline-sse2` | `502,225,042` | `15,905,907` | `31.57x` | YES (`mask=31`) | YES |
| `x86-64-avx2` | `344,776,082` | `9,934,815` | `34.70x` | YES (`mask=31`) | YES |
| `x86-64-avx512` | `299,664,722` | `7,225,320` | `41.47x` | YES (`mask=31`) | YES |
| `arm64-apple-silicon` | `184,343,122` | `13,045,507` | `14.13x` | YES (`mask=31`) | YES |
| `arm64-neoverse-v2` | `232,071,762` | `9,928,440` | `23.37x` | YES (`mask=31`) | YES |

---

## 6. Real Hardware Wall-Clock Performance vs. Modeled Cycles

### Strict Epistemic Separation: Modeled vs. Measured
- **Sections 3–5 above are modeled microarchitectural costs (`mcyc` and `compile_us_model`)** produced by `selfhost/freedom_unified_synergy.zag`. Modeled cycles are useful for compiler candidate ranking and ablation proofs, **not** a substitute for real wall-clock execution measurements on physical silicon.
- **`tests/run_wave10_synergy.sh` performs real hardware wall-clock benchmarking** (`date +%s%N`, 1 warmup + `WAVE10_BENCH_REPS=5` timed runs, median reported) across all three real Zag programs:
  1. `examples/wave10_realtime_adler_stream.zag` (`13,107,200` bytes; expected RFC 1950 checksum `1278969714`)
  2. `examples/wave10_branchless_ray_packet.zag` (`262,144` rays / `4,194,304` intersection tests; expected `hits=16784`, `dist_hash=556996073`)
  3. `examples/wave10_lz_hash_pipeline.zag` (`655,360` bytes lossless round-trip; `8.70x` compression ratio; expected `adler32=868675876`)

For every program and kernel (`naive` and `unified`), `tests/run_wave10_synergy.sh` compiles and benchmarks **three native binaries** on the exact same machine and enforces bit-exact checksum/exit-code parity across all three:
1. **Zag (`--no-freedom`)**: native `znc` binary with the Freedom-Space ZIR & native derivation pass explicitly disabled.
2. **Zag (Freedom ON)**: native `znc` binary with default Freedom-Space optimization enabled.
3. **C++ (`g++ -O3 -std=c++17`)**: bit-exact equivalent C++17 reference generated strictly inside `$tmp` at runtime (gracefully skipped if `g++` is not installed on the runner), with an explicit compiler memory barrier (`asm volatile("" ... : "memory")`) inside each outer benchmark loop to prevent GCC IPA loop-hoisting across identical-input iterations.

### What Has Been Measured vs. What Requires Target Hardware `znc` Runs

| Workload | Kernel | Zag (`--no-freedom`) | Zag (Freedom ON) | C++ (`g++ -O3`, Linux x86-64 Sandbox Reference) | Bit-Exact Checksum |
|---|---|---:|---:|---:|---|
| Adler-32 (`13.11 MB`) | `naive` | *Run `run_wave10_synergy.sh` on `znc` host* | *Run `run_wave10_synergy.sh` on `znc` host* | `63.46 ms` (`206.54 MB/s`) | `1278969714` |
| Adler-32 (`13.11 MB`) | `unified` | *Run `run_wave10_synergy.sh` on `znc` host* | *Run `run_wave10_synergy.sh` on `znc` host* | `11.50 ms` (`1,139.76 MB/s`, **`5.52x`** vs C++ naive) | `1278969714` |
| Ray-Packet-3D (`262,144` rays) | `naive` | *Run `run_wave10_synergy.sh` on `znc` host* | *Run `run_wave10_synergy.sh` on `znc` host* | `62.44 ms` (`4.20 Mrays/s`) | `556996073` (`2098` hits/pkt) |
| Ray-Packet-3D (`262,144` rays) | `unified` | *Run `run_wave10_synergy.sh` on `znc` host* | *Run `run_wave10_synergy.sh` on `znc` host* | `30.30 ms` (`8.65 Mrays/s`, **`2.06x`** vs C++ naive) | `556996073` (`2098` hits/pkt) |
| LZ77-Pipeline (`655.36 KB`) | `naive` | *Run `run_wave10_synergy.sh` on `znc` host* | *Run `run_wave10_synergy.sh` on `znc` host* | `52.17 ms` (`12.56 MB/s`) | `868675876` (`comp=3768`) |
| LZ77-Pipeline (`655.36 KB`) | `unified` | *Run `run_wave10_synergy.sh` on `znc` host* | *Run `run_wave10_synergy.sh` on `znc` host* | `10.21 ms` (`64.19 MB/s`, **`5.11x`** vs C++ naive) | `868675876` (`comp=3768`) |

**Honest Reporting Standard**:
- Native `znc` wall-clock columns are intentionally **not fabricated** prior to execution on a runner with a built `znc` binary.
- When `tests/run_wave10_synergy.sh` executes on CI or target hardware, `cmp_verdict` prints an explicit, unvarnished verdict using a `2%` noise dead-band—openly reporting `TIE (within 2%)` if Zag `--no-freedom` and Freedom ON tie (for example, on already-hand-lowered `unified` kernels where the Barrett/branchless/shift-add transforms are already written out in source) and openly reporting `g++ -O3 faster (Nx)` wherever GCC's mature register allocator / auto-vectorizer beats Zag's native codegen.
- Notice also from the C++ reference measurement above: even under `g++ -O3` (which already replaces `% 65521` with magic multiply-shift!), the unified 5-pillar algorithms still achieve **`5.52x`** (Adler-32), **`2.06x`** (Ray-Packet-3D), and **`5.11x`** (LZ77-Pipeline) real hardware wall-clock speedups over the naive algorithms—confirming that the algorithmic + constructive-lemma gains are physically real, not artifacts of an unoptimized baseline compiler.

---

## 7. Exact Reproduction Commands

From the `zag-poc/` root directory (with native `znc` built):

```bash
# Run the complete Wave 10B (v2) gate:
#   1. Exhaustive 32-configuration (2^5) truth table + 5 leave-one-out proofs across 5 HW targets
#   2. Adler-32 real wall-clock benchmark: Zag (--no-freedom) vs Zag (Freedom ON) vs g++ -O3
#   3. Ray-Packet-3D real wall-clock benchmark: Zag (--no-freedom) vs Zag (Freedom ON) vs g++ -O3
#   4. LZ77-Pipeline real wall-clock benchmark: Zag (--no-freedom) vs Zag (Freedom ON) vs g++ -O3
#   5. Negative @noalloc @realtime compiler effect-rejection proof
bash tests/run_wave10_synergy.sh

# Optionally increase benchmark repetitions (default: 5 timed runs + 1 warmup):
WAVE10_BENCH_REPS=9 bash tests/run_wave10_synergy.sh
```

To run the 32-configuration synergy matrix test standalone:

```bash
./znc tests/freedom_unified_synergy_test.zag -o /tmp/synergy_test --no-zagd --no-analyze --no-foreground-cache
/tmp/synergy_test
```
