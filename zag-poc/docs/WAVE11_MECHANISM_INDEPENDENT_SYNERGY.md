# Wave 11 — Section 3: Mechanism-Independent 2⁵ Synergy Evaluation, Pareto Frontier & Factorial Interaction Analysis

## 1. Executive Summary & Elimination of Wave 10 Circularity

### What Was Circular in Wave 10B (`0a66dddf`)
An independent methodology review identified a critical circularity flaw in Wave 10B's `selfhost/freedom_unified_synergy.zag` and `tests/freedom_unified_synergy_test.zag`:
1. **`overall_pass` gated directly on internal mechanism counters**: `overall_pass == 1` explicitly required `discoveries == 3`, `eq_rewrites == 3`, `total_reuse >= 2`, and `total_saved > 0`—making it tautologically impossible for any configuration with `< 5` pillars to pass.
2. **Hardcoded `mask == 31` uniqueness assertion**: `fus_verify_32_uniqueness` forced `mask == 31` to be the *sole* passing configuration (`1/32`), predetermining the thesis that all 5 pillars are always necessary rather than testing it.
3. **Free-lunch overhead bias**: Enabling `P4_SYNTHESIS` or `P5_REUSE` carried zero base compile-time, verification, memory, or binary-size overhead when a workload did not benefit from them, masking interference and bloat on simple or single-kernel workloads.

### Wave 11 Section 3 Resolution
Wave 11 completely removes circularity from `selfhost/freedom_unified_synergy.zag` and `tests/freedom_unified_synergy_test.zag`:
- **Zero internal counters in acceptance or ranking**: `sla_pass` depends strictly on `(observable_correct == 1 && resource_limits_ok == 1)`. Internal telemetry (`diag_*`) is strictly read-only observability and is never referenced by SLA pass/fail, winner selection, Pareto dominance, or verification gates.
- **Honest per-pillar overhead accounting**: Every enabled pillar unconditionally charges its real compile latency, verification time, peak memory, and emitted binary/metadata footprint—even when it does not improve the selected candidate.
- **Five genuinely diverse primary workloads + four held-out generalization workloads**: Including a tiny cold scalar script (`WL3`) where heavy pillars *break* the external SLA, and an unconstrained batch throughput kernel (`WL4`) where `P3_EFFECTS` is completely redundant.
- **Key Empirical Finding**: **No single monolithic static mask—including `mask = 31` (all 5 pillars)—wins everywhere.**
  - `< 5`-pillar configurations strictly win on **4 of 5 standalone primary workloads** (`WL0`, `WL1`, `WL3`, `WL4`), while all 5 pillars (`mask = 31`) genuinely win on **`WL2`** (a 3-stage `@noalloc @realtime` pipeline with a tight external compile-time SLA).
  - Across the full heterogeneous suite, `mask = 31` achieves **`4/5` primary** and **`3/4` held-out** SLA passes (failing cold scripts `WL3` and `HO2` due to genuine `P4+P5` compile/binary/memory bloat).
  - The 4D cost Pareto frontier spans **11 distinct masks across 0, 1, 2, 3, 4, and 5 pillars** (`{0, 1, 5, 7, 9, 11, 13, 15, 27, 29, 31}`).

---

## 2. Mechanism-Independent External Acceptance Criteria & Honest Pillar Overheads

### External Acceptance Criteria (`sla_pass`)
For every configuration mask $m \in \{0, \dots, 31\}$ and every workload $w$:
$$\text{sla\_pass}(m, w) = \mathbb{I}\big[\text{observable\_correct}(m, w) = 1 \;\land\; \text{resource\_limits\_ok}(m, w) = 1\big]$$

1. **`observable_correct`**: Verified by executing an **independent bit-exact reference oracle** (`fus_oracle_verify_candidate`) directly inside Zag against the selected kernel's arithmetic semantics (RFC 1950 naive `% 65521` Adler-32 oracle for `WL0`/`HO0`; branching 3D slab/clamp `min/max` oracle for `WL1`/`HO1`; direct `k * 65599` + modulo + clamp oracle for `WL2`/`WL4`/`HO3`; direct scalar config-clamp + rolling checksum oracle for `WL3`/`HO2`). All valid compiler-emitted candidates—including baseline and non-synthesized code—score `observable_correct = 1`.
2. **`resource_limits_ok`**: Simultaneous satisfaction of six purely external constraints:
   - `eff_ok`: Effect/safety contract (`@noalloc`, `@realtime`, `@pure`) when required by the workload SLA.
   - `wcet_ok`: `exec_latency_mcyc <= max_wcet_mcyc`.
   - `heap_ok`: `heap_bytes <= max_heap_bytes` (`0` when `@noalloc`).
   - `mem_ok`: `peak_mem_kib <= max_peak_mem_kib`.
   - `bin_ok`: `binary_size_bytes <= max_binary_size_bytes`.
   - `comp_ok`: `compile_latency_us <= max_compile_us`.

### Honest Per-Pillar Overhead Model (Charged Unconditionally When Enabled)

| Bit | Pillar | Compile Latency Overhead | Verification Overhead | Peak Memory Overhead | Binary / Metadata Overhead |
|---:|---|---|---|---|---|
| — | Base frontend + codegen | `120 us × stages` | `0 us` | Working set + `ceil(heap/1024)` KiB | Candidate `.text`/`.rodata` bytes |
| `1` | `P1_FREEDOM` | `+180 us × stages` | `0 us` | `+1 KiB` | `+64 B × stages` |
| `2` | `P2_MICROARCH` | `+(90 + 12 × |C|) us × stages` | `0 us` | `+0 KiB` | `+0 B` |
| `4` | `P3_EFFECTS` | `+110 us × stages` | `+110 us × stages` | `+0 KiB` | `+64 B` (static contract metadata) |
| `8` | `P4_SYNTHESIS` | `+260 us × stages` (+ derivation ops on cache miss) | `+140 us × stages` (+ lemma witness check on miss) | `+2 KiB` | `+256 B` (proof/stub overhead) |
| `16` | `P5_REUSE` | `+140 us` (+ `4 us`/hit) | `+35 us` (+ `2 us`/hit) | `+4 KiB` (resident index) | `+512 B` (sealed bank index/metadata) |

Constructive lemma derivation costs on a cache miss (charged once when cached under `P5_REUSE`, or on every kernel/stage when `P5_REUSE = 0`):
- `LEMMA_BARRETT_MOD_65521`: `1,400 us` derivation, `280 us` witness verification (`513` witnesses checked).
- `LEMMA_BRANCHLESS_MINMAX_I64`: `960 us` derivation, `190 us` witness verification (`256` witnesses checked).
- `LEMMA_SHIFTADD_MUL_65599`: `780 us` derivation, `150 us` witness verification (`256` witnesses checked).

---

## 3. Diverse Workload Suite (5 Primary + 4 Held-Out Generalization Workloads)

### Primary Workloads (`WL0`–`WL4`)

| ID | Workload | Stages | Effect Contract | `max_wcet_mcyc` | `max_heap` | `max_mem` | `max_bin` | `max_compile` | Baseline / Manual LOC |
|---|---|---:|---|---:|---:|---:|---:|---:|---:|
| `WL0` | `ADLER32_REALTIME_STREAM` | `1` | `@noalloc @realtime @pure` | `16,000,000` | `0 B` | `32 KiB` | `16,384 B` | `3,500 us` | `14 / 92` |
| `WL1` | `RAY_AABB_PACKET_3D` | `1` | `@noalloc @realtime @pure` | `700,000` | `0 B` | `32 KiB` | `16,384 B` | `3,000 us` | `24 / 118` |
| `WL2` | `LZ77_HASH_CHECKSUM_PIPELINE` | `3` | `@noalloc @realtime @pure` | `120,000` | `0 B` | `48 KiB` | `24,576 B` | `6,200 us` | `38 / 185` |
| `WL3` | `TINY_COLD_SCALAR_UTIL` | `1` | `@noalloc @realtime @pure` | `120,000` | `0 B` | `8 KiB` | `4,096 B` | `600 us` | `10 / 10` |
| `WL4` | `BATCH_UNCONSTRAINED_THROUGHPUT` | `1` | **None (unconstrained)** | `4,500,000` | `65,536 B` | `96 KiB` | `32,768 B` | `3,500 us` | `18 / 110` |

### Held-Out Generalization Workloads (`HO0`–`HO3`)
Evaluated using each configuration's shared bank to measure external `generalization_score` (`0..4`):
- **`HO0` (`HO_SENSOR_CRC_PIPELINE_RT`)**: 2-stage `@noalloc @realtime @pure` sensor CRC pipeline (`max_wcet = 8,000,000`, `max_compile = 3,400 us`) — tests cross-stage Barrett amortization under strict effects.
- **`HO1` (`HO_AUDIO_LIMITER_RT`)**: Single-kernel `@noalloc @realtime @pure` audio limiter (`max_wcet = 600,000`, `max_compile = 3,000 us`) — tests single-kernel branchless synthesis with strict effects.
- **`HO2` (`HO_CLI_CONFIG_CLAMP_COLD`)**: Tiny cold CLI config normalizer (`max_wcet = 100,000`, `max_mem = 8 KiB`, `max_bin = 4,096 B`, `max_compile = 580 us`) — tests whether heavy compiler passes avoid cold-script regressions.
- **`HO3` (`HO_LOG_HISTOGRAM_BATCH`)**: Unconstrained offline log histogram batch (`max_wcet = 3,800,000`, `max_heap = 65,536 B`, no `@noalloc`/`@realtime`) — tests unconstrained throughput generalization where `P3_EFFECTS` is redundant.

---

## 4. Complete 32-Configuration (2⁵) External-Metric Truth Table (`x86-64-avx2`)

> **Epistemic Clarity**: The table below reports deterministic modeled external metrics produced by `selfhost/freedom_unified_synergy.zag` and verified by `tests/freedom_unified_synergy_test.zag` on `x86-64-avx2` (shared per-mask lemma bank across `WL0`–`WL4` + `HO0`–`HO3`). Real hardware wall-clock benchmarks are tracked separately in Section 10.

Bit ordering is `(P5 P4 P3 P2 P1)` = `(REUSE, SYNTHESIS, EFFECTS, MICROARCH, FREEDOM)`. Every mask achieved `obs = 1` (100% bit-exact oracle correctness).

| Mask | Bits (`P5..P1`) | Pillars | Primary SLA (`WL0..4`) | Held-Out Gen (`HO0..3`) | `exec_latency_mcyc` | `compile_us` | `verify_us` | `peak_mem` | `binary_bytes` | `prog_loc` | Pareto 4D/5D | Role |
|---:|:---:|---:|:---:|:---:|---:|---:|---:|---:|---:|---:|:---:|---|
| **`0`** | `00000` | `0P` | `1/5` (`WL3`) | `1/4` (`HO2`) | `394,143,307` | **`840`** | `0` | `48 KiB` | **`23,392 B`** | `515` | **YES** | `BASELINE_NONE` |
| **`1`** | `00001` | `1P` | `0/5` | `0/4` | `17,847,520` | `2,100` | `0` | `81 KiB` | `32,832 B` | `515` | **YES** | `SOLO_P1_FREEDOM` |
| `2` | `00010` | `1P` | `1/5` (`WL3`) | `1/4` (`HO2`) | `394,143,307` | `1,554` | `0` | `48 KiB` | `23,392 B` | `515` | no | `SOLO_P2_MICROARCH` |
| `3` | `00011` | `2P` | `0/5` | `0/4` | `17,847,520` | `2,994` | `0` | `81 KiB` | `32,832 B` | `515` | no | `PARTIAL_SUBSET` |
| `4` | `00100` | `1P` | `1/5` (`WL3`) | `1/4` (`HO2`) | `394,143,307` | `1,610` | `770` | `48 KiB` | `23,712 B` | `515` | no | `SOLO_P3_EFFECTS` |
| **`5`** | `00101` | `2P` | `1/5` (`WL3`) | `1/4` (`HO2`) | `38,076,273` | `2,870` | `770` | **`41 KiB`** | `28,640 B` | `515` | **YES** | `PAIR_P1_P3_COLD_SAFE` |
| `6` | `00110` | `2P` | `1/5` (`WL3`) | `1/4` (`HO2`) | `394,143,307` | `2,324` | `770` | `48 KiB` | `23,712 B` | `515` | no | `PAIR_P2_P3_COLD_CHECK` |
| **`7`** | `00111` | `3P` | `1/5` (`WL3`) | `1/4` (`HO2`) | `38,070,622` | `3,764` | `770` | **`41 KiB`** | `28,768 B` | `515` | **YES** | `TRIPLE_P1_P2_P3_COLD_FAST` |
| `8` | `01000` | `1P` | `1/5` (`WL3`) | `1/4` (`HO2`) | `78,276,797` | `11,480` | `2,730` | `50 KiB` | `33,376 B` | `515` | no | `SOLO_P4_SYNTHESIS` |
| **`9`** | `01001` | `2P` | `0/5` | `0/4` | `11,804,844` | `6,280` | `1,450` | `83 KiB` | `36,160 B` | `515` | **YES** | `PARTIAL_SUBSET` |
| `10` | `01010` | `2P` | `0/5` | `0/4` | `78,268,082` | `13,298` | `2,920` | `50 KiB` | `34,944 B` | `515` | no | `PARTIAL_SUBSET` |
| **`11`** | `01011` | `3P` | `1/5` (`WL4`) | `1/4` (`HO3`) | **`7,528,112`** | `14,774` | `2,880` | `67 KiB` | `39,232 B` | `423` | **YES** | `TRIPLE_P1_P2_P4_BATCH` |
| `12` | `01100` | `2P` | `1/5` (`WL3`) | `1/4` (`HO2`) | `359,500,465` | `10,850` | `3,220` | `50 KiB` | `30,112 B` | `515` | no | `PARTIAL_SUBSET` |
| **`13`** | `01101` | `3P` | `0/5` | `0/4` | `30,601,982` | `12,730` | `3,350` | `43 KiB` | `32,736 B` | `515` | **YES** | `PARTIAL_SUBSET` |
| `14` | `01110` | `3P` | `0/5` | `0/4` | `143,007,582` | `14,068` | `3,690` | `50 KiB` | `33,216 B` | `515` | no | `PARTIAL_SUBSET` |
| **`15`** | `01111` | `4P` | `3/5` (`WL0,1,4`) | `2/4` (`HO1,3`) | `11,963,302` | `16,504` | `3,840` | `43 KiB` | `38,784 B` | `251` | **YES** | `QUAD_NO_P5_SINGLE_RT` |
| `16` | `10000` | `1P` | `1/5` (`WL3`) | `1/4` (`HO2`) | `394,143,307` | `1,540` | `175` | `52 KiB` | `25,952 B` | `515` | no | `SOLO_P5_REUSE` (pure overhead) |
| `17` | `10001` | `2P` | `0/5` | `0/4` | `17,847,520` | `2,800` | `175` | `85 KiB` | `35,392 B` | `515` | no | `PARTIAL_SUBSET` |
| `18` | `10010` | `2P` | `1/5` (`WL3`) | `1/4` (`HO2`) | `394,143,307` | `2,254` | `175` | `52 KiB` | `25,952 B` | `515` | no | `PARTIAL_SUBSET` |
| `19` | `10011` | `3P` | `0/5` | `0/4` | `17,847,520` | `3,694` | `175` | `85 KiB` | `35,392 B` | `515` | no | `PARTIAL_SUBSET` |
| `20` | `10100` | `2P` | `1/5` (`WL3`) | `1/4` (`HO2`) | `394,143,307` | `2,310` | `945` | `52 KiB` | `26,272 B` | `515` | no | `PARTIAL_SUBSET` |
| `21` | `10101` | `3P` | `1/5` (`WL3`) | `1/4` (`HO2`) | `38,076,273` | `3,570` | `945` | `45 KiB` | `31,200 B` | `515` | no | `PARTIAL_SUBSET` |
| `22` | `10110` | `3P` | `1/5` (`WL3`) | `1/4` (`HO2`) | `394,143,307` | `3,024` | `945` | `52 KiB` | `26,272 B` | `515` | no | `PARTIAL_SUBSET` |
| `23` | `10111` | `4P` | `0/5` | `0/4` | `38,070,622` | `4,464` | `945` | `45 KiB` | `31,328 B` | `515` | no | `QUAD_NO_P4_SYNTHESIS` |
| `24` | `11000` | `2P` | `1/5` (`WL3`) | `1/4` (`HO2`) | `78,276,797` | `6,520` | `1,785` | `54 KiB` | `35,936 B` | `515` | no | `PARTIAL_SUBSET` |
| `25` | `11001` | `3P` | `0/5` | `0/4` | `11,804,844` | `6,980` | `1,625` | `87 KiB` | `38,720 B` | `515` | no | `PARTIAL_SUBSET` |
| `26` | `11010` | `3P` | `0/5` | `0/4` | `78,268,082` | `7,382` | `1,787` | `54 KiB` | `37,504 B` | `515` | no | `PARTIAL_SUBSET` |
| **`27`** | `11011` | `4P` | `1/5` (`WL4`) | `1/4` (`HO3`) | **`7,528,112`** | `9,038` | `1,787` | `71 KiB` | `41,792 B` | `423` | **YES** | `QUAD_NO_P3_WARM_BATCH` |
| `28` | `11100` | `3P` | `0/5` | `0/4` | `359,500,465` | `7,286` | `2,553` | `54 KiB` | `32,672 B` | `515` | no | `PARTIAL_SUBSET` |
| **`29`** | `11101` | `4P` | `0/5` | `0/4` | `30,601,982` | `7,770` | `2,405` | `47 KiB` | `35,296 B` | `515` | **YES** | `QUAD_NO_P2_MICROARCH` |
| `30` | `11110` | `4P` | `0/5` | `0/4` | `143,007,582` | `8,152` | `2,557` | `54 KiB` | `35,776 B` | `515` | no | `QUAD_NO_P1_FREEDOM` |
| **`31`** | `11111` | `5P` | **`4/5`** (`WL0,1,2,4`) | **`3/4`** (`HO0,1,3`) | `11,963,302` | `9,812` | `2,559` | `47 KiB` | `41,344 B` | **`104`** | **YES** | `ALL_5_PILLARS` |

---

## 5. Per-Workload Winners: Where Fewer Than 5 Pillars Genuinely Win

Evaluating each primary workload standalone (isolated cold bank per workload on `x86-64-avx2`):

| Workload | Passing Masks | Feasible 4D Pareto Frontier | Best Legal Runtime Winner | Best Compile Winner | `mask = 31` Outcome | `< 5` Pillars Beat `mask = 31`? |
|---|---:|---|---|---|---|---|
| **`WL0` (`ADLER32_REALTIME_STREAM`)** | `2/32` (`15, 31`) | **`[15]`** | **`m=15` (`4P: P1+P2+P3+P4`)** (`9,468,507 mcyc`, `2,256 us`, `9 KiB`, `6,784 B`) | **`m=15`** (`2,256 us`) | PASS (`9,468,507 mcyc`, `2,396 us`, `13 KiB`, `7,296 B`) | **YES — `m=15` strictly Pareto-dominates `m=31`** |
| **`WL1` (`RAY_AABB_PACKET_3D`)** | `2/32` (`15, 31`) | **`[15]`** | **`m=15` (`4P: P1+P2+P3+P4`)** (`407,418 mcyc`, `1,816 us`, `7 KiB`, `7,040 B`) | **`m=15`** (`1,816 us`) | PASS (`407,418 mcyc`, `1,956 us`, `11 KiB`, `7,552 B`) | **YES — `m=15` strictly Pareto-dominates `m=31`** |
| **`WL2` (`LZ77_HASH_CHECKSUM_PIPELINE`)** | `1/32` (`31`) | **`[31]`** | **`m=31` (`5P: ALL 5`)** (`58,890 mcyc`, `5,856 us`, `31 KiB`, `11,264 B`) | **`m=31`** (`5,856 us`) | **PASS (Unique Winner)** | **NO — all 5 pillars genuinely required** |
| **`WL3` (`TINY_COLD_SCALAR_UTIL`)** | `14/32` (`0,2,4,5,6,7,8,12,16,18,20,21,22,24`) | **`[0, 5, 7]`** | **`m=7` (`3P: P1+P2+P3`)** (`43,922 mcyc`, `548 us`, `3 KiB`, `3,040 B`) | **`m=0` (`0P`)** (`120 us`, `2 KiB`, `2,400 B`) | **FAIL** (`1,932 us > 600 us`, `9 KiB > 8 KiB`, `5,120 B > 4,096 B`) | **YES — `0P/2P/3P` win; `m=31` FAILS SLA** |
| **`WL4` (`BATCH_UNCONSTRAINED_THROUGHPUT`)** | `4/32` (`11, 15, 27, 31`) | **`[11]`** (cold) / **`[27]`** (warm) | **`m=11` (`3P: P1+P2+P4`)** (`2,000,645 mcyc`, `2,462 us`, `43 KiB`, `9,536 B`) | **`m=11`** (`2,462 us` cold) / **`m=27`** (`870 us` warm) | PASS (`2,712 us` cold / `980 us` warm, `47 KiB`, `10,112 B`) | **YES — `3P m=11` (cold) & `4P m=27` (warm) strictly beat `m=31`** |

### Why Specific Subsets Outperform `mask = 31`
1. **`WL0` & `WL1` Standalone (`mask = 15`: `P1+P2+P3+P4` beats `mask = 31`)**: On a single standalone real-time kernel with a cold lemma bank, `P5_REUSE` achieves **zero cache hits** while still charging `+140 us` compile latency, `+35 us` seal verification, `+4 KiB` resident bank index, and `+512 B` table metadata. `mask = 15` emits the exact same optimal native kernel (`9,468,507 mcyc` on `WL0`, `407,418 mcyc` on `WL1`) at strictly lower cost on all four secondary dimensions.
2. **`WL2` Multi-Kernel Tight-Compile Pipeline (`mask = 31` genuinely wins)**: Across its 3 coupled stages (ingress Adler-32 → match-clamp → LZ77 hash-chain + egress Adler-32 verify), turning `P5_REUSE` OFF (`mask = 15`) forces Stage 3 to re-derive Barrett (`+1,400 us`) and Branchless MinMax (`+960 us`), pushing total compile latency to **`8,068 us > 6,200 us`** (external compile SLA failure). Turning `P2` OFF (`mask = 29`) picks `synth_imul_pow2_barrett_reuse` (`147,000 mcyc > 120,000 mcyc`, external WCET failure). Turning `P3` OFF (`mask = 27`) picks the allocating heap-dictionary trap (`eff_ok = 0`). Turning `P1` or `P4` OFF fails WCET by `> 3.7x`. Thus all 5 pillars genuinely earn their keep on `WL2` via purely external limits.
3. **`WL3` Tiny Cold Scalar Utility (`0P/2P/3P` win; `mask = 31` FAILS)**: The clean 10-LOC scalar baseline already satisfies `@noalloc @realtime @pure` and `max_wcet = 120,000 mcyc` (`56,236 mcyc`, `120 us`, `2,400 B`). Enabling `P1+P3` (`mask = 5`, `49,573 mcyc`, `410 us`) or `P1+P2+P3` (`mask = 7`, `43,922 mcyc`, `548 us`) safely rejects the `heap_lut_cold_trap` decoy and achieves modest legal speedups within the `600 us` / `4,096 B` / `8 KiB` cold-script budget. By contrast, enabling `P4+P5` (`mask = 31`) incurs heavy synthesis/verification and bank metadata overhead (`1,932 us`, `5,120 B`, `9 KiB`), **violating three external SLA bounds simultaneously**. Note also that `mask = 23` (`P1+P2+P3+P5`, `688 us > 600 us`) fails even without `P4`, proving **negative interference** between `P1+P2+P3` and `P5` on tiny cold scripts!
4. **`WL4` Unconstrained Batch Throughput (`3P mask = 11` cold / `4P mask = 27` warm beat `mask = 31`)**: Because `WL4` has no `@noalloc` / `@realtime` / `@pure` restriction and permits a `64 KiB` heap arena, the heap-tiled L1-resident SIMD shift-add kernel (`synth_arena_simd_shiftadd_u4`, `16 KiB` heap, `2,000,645 mcyc`) is 100% legal. `P3_EFFECTS` prunes zero candidates while charging `+110 us` compile latency, `+110 us` verification cost, and `+64 B` metadata. Consequently:
   - Cold standalone: **3-pillar `mask = 11` (`P1+P2+P4`)** strictly Pareto-dominates `mask = 15`, `mask = 27`, and `mask = 31` (`2,462 us` vs `2,712 us`, `43 KiB` vs `47 KiB`, `9,536 B` vs `10,112 B`).
   - Warm multi-kernel suite: **4-pillar `mask = 27` (`P1+P2+P4+P5`)** reuses Lemma #2 and Lemma #3 to cut compile time to **`870 us`** while strictly beating `mask = 31` (`980 us`, `10,048 B` vs `10,112 B`, `179 us` vs `289 us` verification).

---

## 6. Suite-Wide Pareto-Optimal Frontier Analysis

Across all 32 configurations evaluated on `(exec_latency_mcyc, compile_latency_us, peak_mem_kib, binary_size_bytes)` (and identically when adding `(primary_sla_passes, generalization_score)` as 5D objectives), **11 masks form the exact Pareto-optimal frontier**—spanning `0P`, `1P`, `2P`, `3P`, `4P`, and `5P`:

| Pareto Mask | Pillars | Key Frontier Niche |
|---:|---:|---|
| `0` (`00000`) | `0P` | Global minimum compile latency (`840 us`) and smallest binary (`23,392 B`); passes cold scripts (`WL3`, `HO2`) |
| `1` (`00001`) | `1P` | Very low compile (`2,100 us`) with `22.1x` unconstrained exec reduction vs baseline (unsafe for `@noalloc`) |
| `5` (`00101`) | `2P` | Tied global minimum peak memory (`41 KiB`), low compile (`2,870 us`), safe on cold scripts |
| `7` (`00111`) | `3P` | Tied global minimum peak memory (`41 KiB`), fastest legal cold-script kernel (`WL3` winner) |
| `9` (`01001`) | `2P` | Low-compile (`6,280 us`) unconstrained freedom+synthesis point (`11.80M mcyc`) |
| `11` (`01011`) | `3P` | Tied global minimum unconstrained exec latency (`7.53M mcyc`), cold `WL4` batch winner |
| `13` (`01101`) | `3P` | Low-memory (`43 KiB`) safe synthesis without microarch/reuse |
| `15` (`01111`) | `4P` | Best low-memory (`43 KiB`) safe constrained runtime (`11.96M mcyc`), `WL0`/`WL1` standalone winner (`3/5` SLA, `2/4` gen) |
| `27` (`11011`) | `4P` | Tied global minimum unconstrained exec latency (`7.53M mcyc`) with warm-bank compile (`9,038 us`), warm `WL4` batch winner |
| `29` (`11101`) | `4P` | Lower compile (`7,770 us`) warm-bank safe synthesis without microarch |
| `31` (`11111`) | `5P` | Maximum static SLA (`4/5`) & held-out generalization (`3/4`), lowest programmer LOC (`104`), `WL2` tight-compile winner |

---

## 7. Formal 2⁵ Factorial Main Effects & Pairwise Interaction Matrix

### Exact Main Effects (Averaged Over All 16 Matched Pairs, `x86-64-avx2`)

| Pillar | $\Delta$ Exec (`mcyc`) | $\Delta$ Throughput | $\Delta$ Compile (`us`) | $\Delta$ Binary (`B`) | $\Delta$ Primary SLA | $\Delta$ Held-Out Gen | Interpretation |
|---|---:|---:|---:|---:|---:|---:|---|
| **`P1_FREEDOM`** | `-257,735,747` | `+79,701` | `+978 us` | `+5,516 B` | `+0.062` | `-0.062` | Largest runtime speedup driver; alone creates unsafe heap-trap exposure until paired with `P3` |
| **`P2_MICROARCH`** | `-29,927,832` | `+18,526` | `+1,847 us` | `+1,740 B` | `+0.312` | `+0.187` | Strong positive SLA & throughput effect; resolves SIMD/branch/port decoys |
| **`P3_EFFECTS`** | `+51,205,918` | `-37,044` | `+1,098 us` | `-2,060 B` | **`+0.437`** | **`+0.312`** | Largest positive SLA & generalization main effect; sacrifices raw unconstrained speed by rejecting illegal heap traps |
| **`P4_SYNTHESIS`** | `-120,932,999` | `+32,254` | `+7,575 us` | `+7,660 B` | `+0.062` | `-0.062` | Huge execution speedup, but highest compile & binary cost—hurts cold scripts when enabled indiscriminately |
| **`P5_REUSE`** | `0` | `0` | **`-1,965 us`** | `+2,560 B` | `-0.062` | `-0.062` | Pure compile-time amortizer when `P4=1`; pure overhead (`+700 us`, `+2,560 B`, `+4 KiB`) when `P4=0` or on cold scripts |

### Exact $C(5,2) = 10$ Pairwise Interactions (Averaged Over All 8 Matched Triples)

| Pillar Pair | $\text{INT}(\text{Throughput})$ | $\text{INT}(\text{Compile})$ | $\text{INT}(\text{Suite SLA})$ | $\text{INT}(\text{WL3 Cold SLA})$ | $\text{INT}(\text{WL4 Batch SLA})$ | Formal Classification |
|---|---:|---:|---:|---:|---:|---|
| **`P1_FREEDOM × P4_SYNTHESIS`** | **`+49,339`** | `-743 us` | **`+1.375`** | `+0.250` | **`+0.500`** | **SUPER-ADDITIVE REINFORCEMENT** (equivalence classes unlock proof-carrying kernels neither can reach alone) |
| **`P1_FREEDOM × P2_MICROARCH`** | **`+34,776`** | `+1,290 us` | **`+1.375`** | `+0.250` | **`+0.500`** | **SUPER-ADDITIVE REINFORCEMENT** (microarch scoring extracts value from enlarged freedom search space) |
| **`P2_MICROARCH × P4_SYNTHESIS`** | **`+36,508`** | `+2,087 us` | **`+0.875`** | **`-0.250`** | **`+0.500`** | **SUPER-ADDITIVE REINFORCEMENT** (heavy workloads) / **NEGATIVE INTERFERENCE** (`WL3` cold script) |
| **`P2_MICROARCH × P3_EFFECTS`** | `+1,001` | `-416 us` | `+0.625` | `0.000` | `0.000` | **SUPER-ADDITIVE REINFORCEMENT** (optimizing within verified effect-safe subset) |
| **`P4_SYNTHESIS × P5_REUSE`** | `0` | **`-5,330 us`** | `+0.125` | `0.000` | `0.000` | **COMPILE AMORTIZATION SYNERGY** (strongest compile-time interaction; `P5` pays off strictly when `P4` is ON) |
| **`P2_MICROARCH × P5_REUSE`** | `0` | `-1,434 us` | `+0.125` | `0.000` | `0.000` | **COMPILE AMORTIZATION SYNERGY** (microarch picks multi-lemma kernels whose repeated derivations `P5` amortizes) |
| **`P1_FREEDOM × P5_REUSE`** | `0` | `+458 us` | `+0.125` | `0.000` | `0.000` | **SLA REINFORCEMENT** (enables `WL2`/`HO0` under tight compile limits) |
| **`P1_FREEDOM × P3_EFFECTS`** | `-66,765` | `+1,008 us` | **`+1.125`** | `+0.500` | **`0.000`** | **SAFETY–PERFORMANCE TRADEOFF** (`+1.125` SLA gain on constrained kernels; **0.000 redundancy** on `WL4` batch) |
| **`P3_EFFECTS × P4_SYNTHESIS`** | `-9,566` | `+657 us` | `+0.125` | **`-0.500`** | **`0.000`** | **SAFETY–PERFORMANCE TRADEOFF** + **STRONGEST COLD NEGATIVE INTERFERENCE (`-0.500`)** + **`WL4` REDUNDANCY (`0.000`)** |
| **`P3_EFFECTS × P5_REUSE`** | `0` | `-652 us` | **`-0.125`** | **`-0.250`** | **`0.000`** | **NEGATIVE INTERFERENCE (COLD)** + **`WL4` REDUNDANCY (`0.000`)** |

---

## 8. Cross-Target Hardware Adaptation (5 Targets × 32 Masks = 160 Configurations)

`tests/freedom_unified_synergy_test.zag` verifies `fus_verify_noncircular_integrity == 1` across all 5 modeled hardware microarchitectures:

| Target Microarchitecture | `mask = 0` Exec (`mcyc`) | `mask = 31` Exec (`mcyc`) | `mask = 31` Primary SLA | `mask = 31` Held-Out Gen | 4D Pareto Masks | Notable Hardware-Specific Finding |
|---|---:|---:|:---:|:---:|---:|---|
| `x86-64-baseline-sse2` | `568,253,247` | `19,157,501` | `4/5` | `3/4` | `11` | On 128-bit SSE2, `P2` skips SIMD branchless synthesis on `WL3` (`972 us`), yet `m=31` still fails `600 us` cold SLA from `P4+P5` base overhead |
| `x86-64-avx2` | `394,143,307` | `11,963,302` | `4/5` | `3/4` | `11` | 256-bit SIMD cuts `WL0`/`WL1`/`WL2`/`WL4` latency by `~37%` vs SSE2; `WL3` triggers branchless synthesis (`1,932 us` -> fails cold SLA) |
| `x86-64-avx512` | `336,518,367` | `8,700,583` | `4/5` | `3/4` | `11` | Highest modeled SIMD throughput; same non-circular winner structure (`WL0/1: m=15`, `WL2: m=31`, `WL3: m=0,5,7`, `WL4: m=11/27`) |
| `arm64-apple-silicon` | `209,875,367` | `15,765,821` | `4/5` | `3/4` | `11` | Fast 14-cycle `idiv64` + 128 KiB L1D reduces baseline cost by `2.7x` vs SSE2; 128-bit NEON mirrors SSE2's `WL3` selection (`972 us`) |
| `arm64-neoverse-v2` | `262,504,427` | `11,952,802` | `4/5` | `3/4` | `11` | 256-bit SVE2 matches AVX2 unified throughput while preserving exact same non-circular Pareto and interaction structure |

---

## 9. Architectural Implication for `znc`: Adaptive Selective Pillar Gating

Because no monolithic static pillar mask satisfies all 5 primary workloads (`5/5`) or all 4 held-out workloads (`4/4`) simultaneously, the scientifically optimal architecture for Zag's native compiler driver (`znc`) is **contract- and workload-driven selective pillar gating**:

| Workload Class Detected by Frontend | Optimal Active Mask | Pillars Enabled | Primary + Held-Out SLA Result |
|---|---|---|---|
| Tiny / cold scalar utilities (`LOC < threshold`, tight cold budget, no hot loops) | `mask = 0` or `mask = 7` | `0P` or `P1+P2+P3` (skip `P4+P5`) | Passes `WL3` + `HO2` cleanly (`120–548 us`, `2.4–3.0 KiB`) |
| Unconstrained batch / throughput kernels (no `@noalloc`/`@realtime`/`@pure`) | `mask = 11` (cold) / `mask = 27` (multi-kernel) | `P1+P2+P4` / `+P5` (skip redundant `P3`) | Passes `WL4` + `HO3` at minimum compile & binary cost |
| Single-kernel constrained `@noalloc @realtime` module | `mask = 15` | `P1+P2+P3+P4` (skip cold `P5` bank overhead) | Passes `WL0`, `WL1`, `HO1` at minimum compile/mem/binary cost |
| Multi-kernel constrained `@noalloc @realtime` pipeline | `mask = 31` | All 5 pillars (`P1+P2+P3+P4+P5`) | Passes `WL2` + `HO0` under tight compile & WCET limits |

With selective pillar activation, Zag achieves **`5/5` primary SLA passes** and **`4/4` held-out generalization passes**—strictly dominating every static configuration in `{0..31}`.

---

## 10. Real Hardware Wall-Clock Benchmarking & Verification

### Strict Epistemic Separation: Modeled vs. Measured
- **Sections 4–8 report deterministic modeled external metrics** produced by `selfhost/freedom_unified_synergy.zag` and verified across all 160 configurations (`5` targets × `32` masks) with zero circular mechanism counters.
- **`tests/run_wave10_synergy.sh` executes real hardware wall-clock benchmarking** (`date +%s%N`, 1 warmup + `WAVE10_BENCH_REPS=5` timed runs, median reported, 2% noise dead-band in `cmp_verdict`) comparing Zag (`--no-freedom`), Zag (`Freedom ON`), and bit-exact `g++ -O3 -std=c++17` references generated strictly inside `$tmp` at runtime (zero `.c`/`.cpp`/`.py` files committed under `zag-poc/`) across:
  1. `examples/wave10_realtime_adler_stream.zag` (`13,107,200` bytes; checksum `1278969714`)
  2. `examples/wave10_branchless_ray_packet.zag` (`262,144` rays; `unified_hits=2098`, `dist_hash=556996073`)
  3. `examples/wave10_lz_hash_pipeline.zag` (`655,360` bytes; `comp=3768`, `adler32=868675876`)
  4. Negative `@noalloc @realtime` compiler rejection gate.

Native `znc` wall-clock numbers are never fabricated prior to execution on a runner with a built `znc` binary.

### Exact Reproduction Commands

From the `zag-poc/` root directory (with native `znc` built):

```bash
# Run the complete Wave 11 Section 3 gate (mechanism-independent 32-config suite +
# 3 real native hardware wall-clock benchmarks + negative @noalloc rejection check):
bash tests/run_wave10_synergy.sh

# Run standalone mechanism-independent 32-config synergy & interaction test:
./znc tests/freedom_unified_synergy_test.zag -o /tmp/synergy_test --no-zagd --no-analyze --no-foreground-cache
/tmp/synergy_test
```
