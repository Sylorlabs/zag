# Wave 11 (Sections 7–11): Controlled Same-Source Optimization, Empirical Hardware Cost-Model Calibration, Real-App Gap Profiling & Independent Architectural Research

**Repository:** `Sylorlabs/zag` (`zag-poc`, branch `gemini/zag-waves-1-to-8`)  
**Host Environment (Sandbox Measurements):** Linux `4.19.0-gvisor` `x86_64`, Intel CPU Family 6 Model 79 (Broadwell-EP class, 2 vCPUs, 2.20 GHz BogoMIPS, AVX2/BMI1/BMI2/FMA), `g++ (Debian 14.2.0-19) 14.2.0`, `objdump`, `sha256sum`.  
**Epistemic Separation Policy:** Every table below explicitly distinguishes **(a) real wall-clock hardware measurements executed in this Debian 12 x86-64 sandbox**, **(b) native `znc` CI measurements executed on GitHub Actions runners where `znc` is built**, and **(c) unmeasured modeled hypotheses** (such as Wave 10's static cycle ratios). No unmeasured `znc`, `rustc`, `zig`, or Rattle runtime number is ever fabricated or extrapolated.

---

## 1. Section 7 — Controlled Same-Source Automatic Optimization (`tests/run_wave11_controlled_opt.sh`)

### 1.1 Methodological Correction Over Wave 10A
Wave 10A's hardware timing script (`tests/run_wave10_ablation.sh`) compiled **three different source files** (`bench_naive.zag`, `bench_discovered.zag`, `bench_expert.zag`). While useful to verify that discovered mathematical formulas execute faster when materialized in code, comparing different source files **does not measure automatic compiler discovery**—it conflates human/harness source rewriting with compiler pass behavior.

`tests/run_wave11_controlled_opt.sh` enforces a strict controlled-source protocol:
1. **Single Identical Input Source (`$WORK/same_input.zag`)**: Compiled with zero source edits across `--no-freedom --freedom-report`, default Freedom ON (`--freedom-report`), and `--vectorize=on --cpu=x86-64-v3`.
2. **Explicit Separation of Human Upper Baseline (`$WORK/expert_baseline.zag`)**: Tagged `SEPARATE_HUMAN` (`zag_expert_human_baseline`) so human-factored shift-add/inlined code is never misattributed to automatic compiler discovery.
3. **Transparent CLI Pillar Flag Audit**: Inspecting `znc` confirms that individual 5-pillar toggles (`P1..P5`) are **not yet independently toggleable on the `znc` CLI**; `znc` currently exposes monolithic `--no-freedom` vs. default Freedom ON, plus `--vectorize=on|off` and `--cpu=<profile>` (`generic`, `native`, `runtime`, `x86-64-v1..v4`). The harness reports `PILLAR_FLAGS_AUDIT status=MONOLITHIC_ONLY` honestly rather than faking per-pillar flags.
4. **Full Artifact & Provenance Telemetry**: Automatically records ELF SHA-256 diff, binary size in bytes, `objdump -d` instruction counts (`imul`, `shl`, `lea`, `add`, `sub`), `--freedom-report` provenance fields (`zir_invoked`, `zir_verified`, `rewrites`, `derived`, `supplied`, `native_derived`, `native_effect`, `proof_ok`, `digest`), cold/warm compile wall-clock ms, and median-of-5 execution ms after 1 untimed warmup with 100% bit-exact checksum verification.

### 1.2 Real Sandbox Hardware Measurements (`N = 8,000,000` Iterations, Median of 5)

| Variant | Source Class | Cold Compile | Warm Compile | Median Exec (Min / Max) | Speedup vs. Ref | ELF Bytes | SHA-256 Prefix | Golden Checksum |
| :--- | :--- | :---: | :---: | :---: | :---: | :---: | :---: | :---: |
| `zag_same_no_freedom` | Same input (`same_input.zag`) | *CI (`znc`)* | *CI (`znc`)* | *Runs on `znc` CI runner* | *1.00x Zag ref* | *CI (`znc`)* | *CI (`znc`)* | `2229783567920250263` |
| `zag_same_freedom_on` | Same input (`same_input.zag`) | *CI (`znc`)* | *CI (`znc`)* | *Runs on `znc` CI runner* | *CI (`znc`)* | *CI (`znc`)* | *CI (`znc`)* | `2229783567920250263` |
| `zag_same_v3_vectorize` | Same input (`same_input.zag`) | *CI (`znc`)* | *CI (`znc`)* | *Runs on `znc` CI runner* | *CI (`znc`)* | *CI (`znc`)* | *CI (`znc`)* | `2229783567920250263` |
| `zag_expert_human_baseline` | **SEPARATE HUMAN BASELINE** | *CI (`znc`)* | *CI (`znc`)* | *Runs on `znc` CI runner* | *CI (`znc`)* | *CI (`znc`)* | *CI (`znc`)* | `2229783567920250263` |
| `cpp_same_g++_O0` | Same algo (`same_input.cpp`, ephemeral `$WORK`) | `237.40 ms` | n/a | **`165.974 ms`** (`159.287` / `178.634`) | `1.000x` | `16,000 B` | `ada91f95b0c5` | **`2229783567920250263`** |
| `cpp_same_g++_O3` | Same algo (`same_input.cpp`, ephemeral `$WORK`) | `262.26 ms` | n/a | **`58.258 ms`** (`56.754` / `60.217`) | **`2.849x`** | `15,960 B` | `d6e7ccc8729d` | **`2229783567920250263`** |
| `rust_same_rustc_O` | Same algo (`same_input.rs`) | — | — | `UNAVAILABLE (toolchain not installed)` | — | — | — | — |
| `zig_same_ReleaseFast` | Same algo (`same_input.zig`) | — | — | `UNAVAILABLE (toolchain not installed)` | — | — | — | — |
| `rattle_native` | Equivalent `.rtt` | — | — | `UNAVAILABLE (RATTLE_BIN_DIR unset)` | — | — | — | — |

**Live `objdump -d` Disassembly Evidence (Sandbox `g++ -O0` → `g++ -O3`):**
- `imul`: `0 → 0`, `shl`: `11 → 1`, `lea`: `7 → 7`, `add`: `21 → 9`, `sub`: `14 → 6`.
- Notice what GCC `-O3` discovered automatically on the **exact same source**: it linearly combined all 10 constant multiples `(+3+5+7+9 -15-17-31-45 +63+127)*x` into a single `106 * x` expression, collapsing 11 shifts and 35 add/sub instructions down to 1 shift and 15 add/sub instructions across the whole binary. On CI, `run_wave11_controlled_opt.sh` measures how much of that gap `znc`'s current Freedom pass closes automatically (`imul` elimination + `zir_freedom_pass` identity folding) versus the separate human-written baseline and `g++ -O3`.

---

## 2. Section 8 — Empirical Hardware Cost-Model Calibration (`selfhost/freedom_hw_calibration.zag`)

### 2.1 Wave 10 Modeled Speedups Reclassified Strictly as Unmeasured Hypotheses
Wave 10B (`docs/WAVE10_UNIFIED_SYNERGY.md`) reported deterministic modeled millicycle ratios across 5 targets:

| Target Microarchitecture | Wave 10 Modeled Ratio | Wave 11 Epistemic Status |
| :--- | :---: | :--- |
| `x86-64-baseline-sse2` | `31.57x` | **UNMEASURED HYPOTHESIS** (`HW_STATUS_HYPOTHESIS`) |
| `x86-64-avx2` | `34.70x` | **UNMEASURED HYPOTHESIS** (`HW_STATUS_HYPOTHESIS`) |
| `x86-64-avx512` | `41.47x` | **UNMEASURED HYPOTHESIS** (`HW_STATUS_HYPOTHESIS`) |
| `arm64-apple-silicon` | `14.13x` | **UNMEASURED HYPOTHESIS** (`HW_STATUS_HYPOTHESIS`) |
| `arm64-neoverse-v2` | `23.37x` | **UNMEASURED HYPOTHESIS** (`HW_STATUS_HYPOTHESIS`) |

`selfhost/freedom_hw_calibration.zag` enforces this classification programmatically in `hwcal_wave10_hypotheses()`, and `tests/freedom_hw_calibration_test.zag` verifies that all 5 entries carry `epistemic_status == HW_STATUS_HYPOTHESIS()` and `measured_speedup_x100 == 0` until real silicon measurements exist for each target.

### 2.2 Live Empirical Calibration Results on Real x86-64 Silicon (`run_wave11_hw_calibration.sh`)
We compiled and timed **12 real candidate implementations** (6 slow-vs-fast pairs: 3 calibration pairs + 3 unseen held-out pairs) on the host Intel Broadwell-EP CPU (`g++ -O3`, 1 warmup + median of 5, bit-exact checksum parity verified on every semantic pair) and ran the exact fixed-point calibration algorithm implemented in `selfhost/freedom_hw_calibration.zag` (fitting the linear scale factor **strictly on the 6 calibration samples**, never touching held-out samples; zero-leakage is unit-tested in `freedom_hw_calibration_test.zag` via a 10× held-out perturbation invariance assertion):

| Idx | Split | Pair | Workload Candidate | Model `pred_mcyc` (1k iters) | Real Host `meas_ns` (1k iters) | Dominant Modeled Factor | Real Pair Speedup |
| :---: | :--- | :---: | :--- | :---: | :---: | :--- | :---: |
| 0 | **Calib** | 0 | `mul_const_chain` | `12,000,000` | `3,096 ns` | `port_contention` | *(faster!)* `1.42x` vs shift-add |
| 1 | **Calib** | 0 | `shiftadd_const_chain` | `6,000,000` | `4,403 ns` | `ilp_dep_chain` | *(slower on real Broadwell!)* |
| 2 | **Calib** | 1 | `dep_chain_serial` | `8,000,000` | `3,901 ns` | `ilp_dep_chain` | `1.00x` |
| 3 | **Calib** | 1 | `dep_chain_4acc_unroll` | `2,000,000` | `1,957 ns` | `ilp_dep_chain` | **`1.99x`** |
| 4 | **Calib** | 2 | `branch_50pct_mispred` | `11,000,000` | `5,867 ns` | `branch_mispredict` | `1.00x` |
| 5 | **Calib** | 2 | `branchless_mask_select` | `4,000,000` | `1,516 ns` | `branch_mispredict` | **`3.87x`** |
| 6 | **Held-Out** | 3 | `mem_aos_64B_strided` | `196,000,000` | `16,634 ns` | `cache_miss_stride` | `1.00x` |
| 7 | **Held-Out** | 3 | `mem_soa_8B_unit` | `7,350,000` | `625 ns` | `cache_miss_stride` | **`26.61x`** |
| 8 | **Held-Out** | 4 | `reg_pressure_18live` | `21,500,000` | `9,832 ns` | `register_spills` | `1.00x` |
| 9 | **Held-Out** | 4 | `reg_staged_6live` | `4,000,000` | `1,860 ns` | `register_spills` | **`5.29x`** |
| 10 | **Held-Out** | 5 | `port_div_4x_idiv` | `40,000,000` | `47,590 ns` | `port_contention` | `1.00x` |
| 11 | **Held-Out** | 5 | `port_barrett_4x_recip` | `8,000,000` | `8,959 ns` | `port_contention` | **`5.31x`** |

#### Exact Empirical Calibration & Generalization Metrics (Real Host Silicon)

| Metric | Calibration Set (`n = 6`, Pairs 0–2) | Unseen Held-Out Set (`n = 6`, Pairs 3–5) | Interpretation |
| :--- | :---: | :---: | :--- |
| **Fitted Linear Scale (`cycles/ns`)** | **`1.9628`** (median L1-opt) / `2.0733` (WLS) | *Locked from Calib (`1.9628`)* | Matches host ~2.20 GHz clock closely |
| **Mean Absolute Percentage Error (MAPE)** | **`36.56%`** (`3,656 bps`) | **`188.68%`** (`18,868 bps`) | **Severe absolute error on memory-bound DAGs** |
| **Worst-Case Deviation** | **`97.47%`** (`+97.47%`, `mul_const_chain`) | **`500.32%`** (`+500.32%`, `mem_aos_64B_strided`) | **Static model ignores OoO Memory-Level Parallelism!** |
| **Signed Mean Bias** | `+8.90%` | `+151.45%` | Systematic over-prediction on DRAM/L3 misses |
| **Pairwise Ranking Accuracy** | **`66.66%`** (`10/15` pairs) | **`86.66%`** (`13/15` pairs) | Strong ordinal separation across large structural gaps |
| **Decision Accuracy (`argmin(pred)` picks fastest)** | **`66.66%`** (`2/3` pairs) | **`100.00%`** (`3/3` pairs) | **100% on unseen structural pairs, but failed Pair 0!** |
| **Dominant Residual Error Factor** | **`port_contention`** (`mul_const_chain`) | **`cache_miss_stride`** (`mem_aos_64B_strided`) | Exposes exact two defects in `freedom_microarch.zag` |

### 2.3 Brutally Honest Diagnostic Findings from Calibration
1. **Why Held-Out Worst-Case Error Hit `+500.32%` (`cache_miss_stride`)**: `freedom_microarch.zag` assigns a scalar `dram_lat = 195` cycles to every random-stride DRAM load inside a loop-carried sum (`196,000,000 mcyc / 1k`). Real Intel out-of-order cores execute **Memory-Level Parallelism (MLP)**—issuing 6–10 independent load misses concurrently into the Line Fill Buffers while the independent address calculation races ahead (`16,634 ns/1k ≈ 32.6 cycles/load` effective!). **Without an MLP / LFB concurrency factor in `freedom_microarch.zag`, static DRAM latency over-predicts real strided memory cost by ~6×.**
2. **Why Calibration Pair 0 Inverted (`mul_const_chain` `3,096 ns` beat `shiftadd_const_chain` `4,403 ns`)**: On modern Intel x86-64, pipelined 64-bit `imul` has 3-cycle latency (`4 × 3 = 12c` serial chain), whereas a multi-step serial `shift+sub+add` expansion for `*31, *63, *127, *45` lengthens the serial critical path and frontend uop count (`4,403 ns` > `3,096 ns`). This proves a crucial lesson: **blindly replacing `imul` with multi-step shift-add inside a loop-carried dependency chain can REGRESS wall-clock speed on modern OoO x86-64 silicon!** Cost models must verify *exact lowered critical path* rather than assuming shift-add always beats `imul`.
3. **Why Wave 10's `31.57x`–`41.47x` Predictions Must Never Be Quoted as Measured Speedups**: Just as `mem_aos_64B_strided` over-predicted by 6× because of unmodeled MLP, Wave 10B's static model over-predicted naive baseline costs relative to physical OoO hardware (which already yielded `5.52x`, `2.06x`, and `5.11x` real speedups under `g++ -O3`—strong real wins, yet 5×–8× smaller than the static `34.70x` modeled ratio!).

---

## 3. Sections 9 & 10 — Real Application Gap Diagnosis, Generalization & Real DX (`tests/run_wave11_real_apps_dx.sh`)

### 3.1 Root-Cause Micro-Decomposition of the City (`3.32x`) & Long-Prefix (`2.30x`) Gaps
Historical baselines to diagnose:
- **City records:** Zag `325.783 ms` vs. C++ `98.042 ms` (**`3.32x`** gap)
- **Long-prefix records:** Zag `572.973 ms` vs. C++ `249.440 ms` (**`2.30x`** gap)

Running `tests/run_wave11_real_apps_dx.sh --sandbox-ref-only` on the host x86-64 CPU (`N = 1,000,000` records, median of 5, 100% bit-exact checksum parity across every pair) yielded the exact isolated factor multipliers:

| Factor | Controlled Micro-Decomposition (1M Records) | Slow Baseline | Fast Optimized | Isolated Speedup | Checksum (Bit-Exact) | Primary Attribution to Real-App Gaps |
| :---: | :--- | :---: | :---: | :---: | :---: | :--- |
| **(a)** | **Codegen stack-slot reloads** vs. register-resident loop | `2.553 ms` | `1.951 ms` | **`1.31x`** | `90788968087` | Directly matches `PERFORMANCE.md`'s `1.36x` operand-stack traffic overhead; hits **both** City & Long-Prefix. |
| **(b)** | **Memory layout AoS (64B)** vs. **SoA (24B hot)** | `6.408 ms` | `2.443 ms` | **`2.62x`** | `2055528832` | Dominant cache-line amplification lever on **City records** (40B cold fields waste 62.5% of L1/L2 lines). |
| **(c1)** | **City delimiter scan**: byte-at-a-time vs. **SWAR 8-byte** | `9.867 ms` | `3.694 ms` | **`2.67x`** | `11999997` | Explains the bulk of the remaining **City `3.32x` gap** alongside AoS→SoA (`1.31 × 2.67` ≈ `3.50x`!). |
| **(c2)** | **Long-prefix hash (48B, 36B shared)**: byte-by-byte vs. **prefix-skip 8B word** | `53.241 ms` | `13.944 ms` | **`3.82x`** | `18108508201154653952` | Overwhelming dominant lever on **Long-prefix `2.30x` gap** (skipping 75% redundant byte hashing). |
| **(d)** | **Allocation overhead** (250k recs): per-record `malloc/free` vs. `@noalloc` arena | `9.247 ms` | `0.192 ms` | **`48.09x`** | `356583711353448` | Catastrophic whenever hot ingestion paths allocate per record; prevented statically by Zag's `@noalloc`. |

**Key Engineering Diagnosis:** Zag's current Freedom-Space integration (`zir_freedom_pass` + native constant-multiply derivation) primarily optimizes **scalar integer expressions**. It does **not** yet eliminate operand-stack reloads across register allocation, automatically transform AoS structs into SoA columns, or synthesize SWAR 8-byte delimiter scans / prefix-skip hashes from clean byte loops. Closing the `3.32x` City and `2.30x` Long-Prefix gaps requires pushing representation/layout and loop-vector/SWAR lowering directly into the compiler pipeline—not adding more scalar expression rewrite rules.

### 3.2 Generalization on an Unfamiliar Third Application & Real Developer Experience (`examples/wave11_spec_driven_app.zag`)
To test generalization beyond City and Long-Prefix records, we authored `examples/wave11_spec_driven_app.zag`—a clean, readable, zero-import streaming telemetry ingest & prefix-filtered aggregation application annotated with declarative contracts (`@pure`, `@noalloc`, `@realtime`) and **zero manual bit-twiddling or assembly**:
- **Programmer DX Workflow (Zero Daemon `--no-zagd`)**:
  - Default fast build: `znc examples/wave11_spec_driven_app.zag --no-zagd -o telemetry_app`
  - Inspect derived rewrites & proof digest: `znc examples/wave11_spec_driven_app.zag --freedom-report --no-zagd -o telemetry_app`
  - Explicit opt-out baseline: `znc examples/wave11_spec_driven_app.zag --no-freedom --freedom-report --no-zagd -o telemetry_base`
  - Target ISA pin: `znc examples/wave11_spec_driven_app.zag --cpu=x86-64-v3 --vectorize=on --freedom-report --no-zagd -o telemetry_v3`
- **Real Sandbox Reference Measurements (`6,000,000` records scanned, `1,500,000` matched, median of 5)**:
  - Golden verify digest (`--mode=verify`): `matched=50000 min_us=50 max_us=4145 risk=1897915122 digest=-8699591317804965791`
  - Golden bench digest (`--mode=bench`): `matched=1500000 min_us=50 max_us=4145 risk=56937461490 digest=-6499352178678410081`
  - Equivalent C++ `g++ -O0`: **`220.396 ms`**
  - Equivalent C++ `g++ -O3`: **`85.728 ms`** (`2.57x` over `-O0`)
  - Native `znc` (`--no-freedom`, Freedom ON, `--cpu=x86-64-v3 --vectorize=on`): executed automatically by `tests/run_wave11_real_apps_dx.sh` on GitHub Actions CI with bit-exact parity asserted against the exact golden digest above.

### 3.3 Honest Rattle Runtime Availability Audit
`tests/run_wave11_real_apps_dx.sh` checked `${RATTLE_BIN_DIR:-}` and reported:
- `RATTLE_STATUS=UNAVAILABLE reason=RATTLE_BIN_DIR_unset_or_missing`
- **Documented Upstream Requirements (`anthropics/rattle`)**:
  - **Tier 1 (`antt` proof checker only):** Linux x86-64, Rust nightly + C compiler (`mimalloc`), ~15 min build, `>= 9 GiB RAM`. *Running AnTT proof checks alone never establishes native Rattle runtime victory.*
  - **Tier 2 (full 5-stage `rattle` bootstrap + native workload builds):** Linux x86-64 + AVX2 + Bazel, 4–6 hours build time, `>= 32 GiB RAM`, `>= 100 GB disk`.
- **Fail-Closed Verdict:** `COMPETITIVE_VERDICT=INCOMPLETE (actual equivalent Rattle native execution required before declaring victory)`.

---

## 4. Section 11 — Independent Architectural Research: Challenging the 5-Pillar Model

### 4.1 Critical Audit of the 5-Pillar Decomposition (`P1..P5`)
Wave 10B structured Zag's optimizer around five binary pillars (`P1_FREEDOM`, `P2_MICROARCH`, `P3_EFFECTS`, `P4_SYNTHESIS`, `P5_REUSE`) and showed that `mask = 31` is the unique pass in a $2^5 = 32$ configuration matrix. An independent, skeptical systems audit reveals **five structural flaws and four missing principles** in this decomposition:

#### Concrete Flaws & Redundant Boundaries
1. **Artificial Split Between `P1_FREEDOM` and `P4_SYNTHESIS`**:
   Both `P1` (equivalence-class rewrites / representation freedom) and `P4` (constructive proof-carrying synthesis) construct *provably equivalent implementations of a specification*. Splitting them creates a redundant two-world IR boundary: `P1` operates on a fixed e-graph / rewrite table (`freedom_egraph.zag`, `zir_freedom_pass.zag`) while `P4` operates on separate bit-vector/affine DAG synthesizers (`freedom_derive.zag`, `freedom_ablation_discover.zag`, `freedom_spec_synth.zag`). This causes phase-ordering friction and duplicates equivalence/proof machinery.
2. **`P5_REUSE` Is an Engineering Memoization Strategy, Not a Semantic Pillar**:
   Placing a content-addressed proof/lemma cache (`P5`) on the same architectural level as operational semantics (`P1`/`P4`), effect soundness (`P3`), and silicon cost (`P2`) conflates *what the compiler computes* with *how results are memoized*. Any deterministic proof-carrying compiler admits hash-consed artifact caching; elevating caching to a 5th foundational pillar inflates the taxonomy without adding expressive power.
3. **Circularity in Wave 10B's 32-Configuration Necessity Proof**:
   In `selfhost/freedom_unified_synergy.zag`, the 32-mask truth table proves necessity *within a hand-constructed candidate pool* that intentionally embeds heap-allocating trap candidates (designed to fail when `P3=0`) and low-op-count slow candidates (designed to fail when `P2=0`). That demonstrates **internal logical consistency** of the five toggles on curated traps—not empirical proof that these five boundaries are the minimal or optimal decomposition for general real-world programs.
4. **Static Point-Estimate Blindness in `P2_MICROARCH`**:
   As Section 2.2 above empirically proved on Intel Broadwell silicon, treating $\text{Cost}_{\mu\text{arch}}(P, H)$ as an exact deterministic point estimate suffers `+500.32%` worst-case error on memory-bound workloads (unmodeled OoO MLP / LFB concurrency) and even **inverts the optimal choice** on Pair 0 (`imul` vs. serial shift-add, `66.66%` calibration decision accuracy). A point-estimate cost model with no uncertainty intervals makes brittle binary decisions near crossover boundaries.
5. **Downstream Backend Impedance Mismatch**:
   The 5-pillar model optimizes an idealized expression IR *before* `ncodegen.zag`, `regalloc.zag`, and `optimize.zag`. As Section 3.1 and `PERFORMANCE.md` demonstrate, stack-slot operand traffic (`1.31x`–`1.36x`) and register spills (`5.29x` cliff) occur *downstream* of Freedom-Space, silently erasing scalar expression savings.

#### Four Missing First-Class Principles
1. **Effect-Coupled Data-Layout & Aliasing Algebra**: Real-app wins (`2.62x` AoS→SoA, `26.61x` strided DRAM→contiguous L2) require coupling memory layout bijections directly with Zag's borrow/alias/ownership graph so the compiler can legally split or pack structs without breaking pointer identity or FFI ABIs.
2. **Cost-Model Uncertainty & Zero-Daemon Profile Feedback**: Replacing point-estimate millicycles with **interval-valued cost bounds** $[L(P,H), U(P,H)]$ (minimax-regret selection that refuses risky transforms whose intervals overlap) plus optional **deterministic zero-daemon profile sidecars** (e.g. content-addressed branch/trip-count histograms committed alongside builds, requiring zero background `zagd`).
3. **Polyhedral / Loop-Nest & Word-Level (SWAR/SIMD) Recurrence Algebra**: Closing the `2.67x` SWAR scan and `3.82x` prefix-skip hash gaps requires first-class loop-nest/polyhedral and word-parallel recurrence lifting—not just straight-line scalar e-graphs.
4. **Compositional Register-Aware & ABI-Aware Lowering**: Register liveness, spill cliffs, and calling-convention ABI boundaries must be co-optimized *inside* candidate extraction rather than treated as an afterthought post-pass.

---

### 4.2 Two Competing Architectural Unifications

To move beyond the fragmented 5-pillar model, we propose two genuinely distinct, competing unifying architectures:

#### Architecture Alpha — Unified Effect-and-Layout Quotient-Category IR (Fibrational Freedom + Interval Cost Functor)
- **Core Unification**: Collapses `P1` (Freedom), `P3` (Effects), `P4` (Synthesis), and **Data-Layout/Aliasing** into a single **Effect-Indexed Quotient Category** $\mathcal{Q}_{\mathcal{E}}$:
  - **Objects** are typed, layout-and-alias-indexed value/memory spaces $(T, \Lambda, \alpha)$ (e.g., `Array<Record, AoS>` and `Array<Record, SoA>` are isomorphic objects connected by a first-class layout bijection morphism!).
  - **Morphisms** $f : A \to_{\varepsilon} B$ are computations indexed by Zag's effect lattice $\varepsilon \in \mathcal{E}$ (`@pure`, `@noalloc`, `@realtime`), where composition automatically enforces effect closure without a separate post-hoc filter.
  - **Quotient Equivalence** $f \sim_{\mathcal{O}} g$ unifies algebraic rewrites, caller observability masks $\mathcal{O}$, and constructive derivations as **proof-carrying 2-cells** checked by one compact kernel.
  - **Hardware Cost as an Interval-Valued Monoidal Functor** $\mathcal{K}_H : \mathcal{Q}_{\mathcal{E}} \to (\mathcal{I}(\mathbb{R}_{\ge 0}), \oplus_{\text{seq}}, \otimes_{\text{par}})$ that maps sequential composition to critical-path addition, parallel composition to port/MLP-bounded overlap, and propagates uncertainty intervals $[L, U]$ (preventing risky regressions like Pair 0's `imul` inversion!).
  - **Reuse (`P5`) dissolves** into standard hash-consed morphism/2-cell memoization.
- **Strengths**: Eliminates the P1/P4 duplication and the AoS/SoA-vs-expression split; naturally handles layout bijections + algebraic fusion simultaneously; eliminates phase ordering between expression optimization and layout lowering.
- **Honest Weaknesses**: High formal and compiler-engineering complexity in a self-hosted pure-Zag codebase; keeping categorical quotienting decidable and sub-100ms in foreground compilation across mutable aliased loops is an unsolved research risk.

#### Architecture Beta — Demand-Driven Counterexample-Guided CEGIS + Proof-Carrying Partial Evaluation (PCPE)
- **Core Unification**: Replaces broad upfront saturation with a **single demand-driven, backend-guided refinement loop**:
  1. **Demand Extraction (Hotspot + Hardware Pressure Oracle)**: Instead of saturating every function, the backend/static estimator (or optional zero-daemon profile sidecar) flags only hot loops/kernels along with their **exact concrete hardware bottleneck** (e.g., *"L1 spill pressure = 18 GPRs"*, *"byte-at-a-time delimiter loop"*, *"4× idiv on Port 0"*).
  2. **Constrained CEGIS + Polyhedral/SWAR Synthesizer**: A bounded Counterexample-Guided Inductive Synthesizer searches directly over target-aware lowered candidates (including SWAR word scans, SoA column splits, loop tiling, and branchless masks) subject to hard `@noalloc`/`@realtime` syntax grammars, querying a compact universal bit-vector + linear-arithmetic verifier for counterexamples (eliminating Wave 10A's observational-sampling trap!).
  3. **Proof-Carrying Partial Evaluation (PCPE) Crystallization**: Verified discoveries are partially evaluated into compact, content-addressed, zero-daemon proof-carrying templates (`ZFL`/`ZFS`) that replay in $O(1)$ microseconds on future compilations without invoking CEGIS again.
- **Strengths**: Directly targets real-app bottlenecks (`2.62x` layout, `2.67x` SWAR, `3.82x` prefix-skip, `1.31x` codegen) instead of spending compile budget on cold code; naturally incorporates backend register/ABI feedback; keeps foreground compile times fast via PCPE amortization.
- **Honest Weaknesses**: CEGIS search latency can spike unpredictably on unfamiliar loop nests without strict time/depth caps; synthesis completeness depends heavily on the strength of the counterexample oracle (requiring a real universal BV/SMT solver in pure Zag rather than finite sampling).

#### Comparative Trade-Off Matrix

| Architectural Axis | Current 5-Pillar Model (`P1..P5`) | Architecture Alpha (Quotient-Category IR) | Architecture Beta (Demand-Driven CEGIS + PCPE) |
| :--- | :--- | :--- | :--- |
| **P1/P4 Redundancy** | Split across 4 separate engines | **Eliminated** (single 2-cell quotient) | **Eliminated** (single CEGIS + PCPE loop) |
| **Data Layout & Aliasing** | Disconnected catalog (`freedom_algo_synth`) | **First-class** (object bijections in $\mathcal{Q}_{\mathcal{E}}$) | **Demand-synthesized** for flagged hot loops |
| **Backend Register / Spill Coupling** | Post-pass mismatch (`ncodegen`/`regalloc` downstream) | Medium (cost functor models spills) | **Tightly coupled** (backend feeds exact pressure) |
| **Cost Uncertainty / MLP** | Point estimate (`+500%` error on DRAM MLP) | **Interval functor** (minimax-regret selection) | **Empirical/profile-guided** demand targeting |
| **Foreground Compile Latency** | Fast on scalar ZIR; slow if full saturation runs | Risk of e-graph/quotient blowup on large CFGs | **Fast by default** (hot-loop demand + $O(1)$ PCPE) |
| **Self-Hosted Implementation Risk** | Low (already built) | **High** (mutable alias quotienting complexity) | **Moderate** (needs compact pure-Zag BV/SMT oracle) |

**Independent Technical Recommendation:** Do **not** blindly standardize on the 5-pillar taxonomy, nor jump straight into a monolithic rewrite to Architecture Alpha. Adopt **Architecture Beta (Demand-Driven CEGIS + PCPE)** incrementally on top of ZIR for the next 2–3 waves to close real-app gaps (backend register allocation, AoS→SoA layout lifting, SWAR/prefix-skip synthesis, and interval-calibrated MLP costing), while gradually unifying `P1+P3+P4` toward Alpha's effect-and-layout-indexed IR once a pure-Zag universal BV/SMT proof kernel is mature.

---

### 4.3 Concrete Falsifiable Experiments (Disproving Both the 5-Pillar Hypothesis AND Our Preferred Unification)

Every architectural thesis above must survive explicit empirical falsification gates—if a threshold triggers, the corresponding hypothesis is **falsified** and must be revised or abandoned:

| Exp ID | Target Hypothesis Under Test | Experimental Protocol | Exact Numeric Falsification Threshold |
| :---: | :--- | :--- | :--- |
| **F1** | **5-Pillar `P2_MICROARCH` Static Cost Sufficiency** | Run `run_wave11_hw_calibration.sh` expanded to $\ge 20$ unseen real kernels across x86-64 (Intel & AMD) and ARM64 (Neoverse V2 / Apple Silicon). | **Falsified if** held-out Decision Accuracy `< 85.0%` OR held-out MAPE `> 25.0%` after linear clock calibration. *(Note: On our sandbox Broadwell run, held-out MAPE already hit **`188.68%`**, **falsifying** the current static uncalibrated DRAM/MLP model!)* |
| **F2** | **5-Pillar Same-Source Production Lift** | Compile 10 unmodified real-world Zag applications (including City, Long-Prefix, and `wave11_spec_driven_app.zag`) with `znc --no-freedom` vs. default Freedom ON, and against `g++ -O3`. | **Falsified if** median same-source Freedom-ON wall-clock speedup is `< 1.15x` **while** Zag Freedom-ON remains `> 2.00x` slower than `g++ -O3` (proving backend register/layout lowering—not 5-pillar scalar freedom—is the true bottleneck). |
| **F3** | **5-Pillar Necessity Beyond Curated Traps** | Remove synthetic trap candidates and ablate `P1..P5` on 10 real unmodified applications in `znc`. | **Falsified if** turning off any claimed pillar fails to degrade real wall-clock speed by `>= 5%`, compile time by `>= 15%`, or real safety violation rejection on at least 1 real application. |
| **F4** | **Architecture Beta (Demand-Driven CEGIS + PCPE) Latency & Generalization** | Prototype backend-guided CEGIS + PCPE on 15 unseen held-out loop-nest/SWAR/layout kernels (disjoint from development families) without background daemons. | **Falsified if** 90th-percentile cold foreground compile latency exceeds **`500 ms`** per module **OR** autonomous verified derivation rate on unseen held-out families falls below **`50.0%`** **OR** PCPE cache exceeds **`10 MiB`** on a 50-module project. |
| **F5** | **Architecture Alpha (Quotient-Category IR) Compile-Time & Expressiveness** | Implement effect-and-layout-indexed quotient IR merging `P1+P3+P4` on a representative multi-module subset (`>= 10,000` LOC). | **Falsified if** compile-time overhead exceeds **`2.0x`** baseline `znc` **OR** it fails to unlock at least **`2`** joint layout+algebraic optimizations yielding `>= 1.5x` real wall-clock speedup impossible in the split 5-pillar pipeline. |

---

## 5. Exact Reproduction Commands

```bash
# Section 7 — Controlled same-source automatic optimization (CI with znc, or --sandbox-ref-only)
bash tests/run_wave11_controlled_opt.sh
bash tests/run_wave11_controlled_opt.sh --sandbox-ref-only

# Section 8 — Empirical hardware cost-model calibration (pure-Zag test + 12 real host workloads)
bash tests/run_wave11_hw_calibration.sh
bash tests/run_wave11_hw_calibration.sh --sandbox-ref-only

# Sections 9 & 10 — Real-app 4-factor gap micro-decomposition, 3rd-app DX & Rattle audit
bash tests/run_wave11_real_apps_dx.sh
bash tests/run_wave11_real_apps_dx.sh --sandbox-ref-only
```
