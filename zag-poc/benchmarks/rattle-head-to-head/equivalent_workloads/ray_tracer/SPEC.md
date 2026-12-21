# Equivalent Workload 2: Verified Bit-Exact Q16.16 3D Ray-Sphere & AABB Scene Tracer

## Purpose

This specification defines a **100% bit-exact deterministic 3D ray-sphere + AABB scene tracer** for apples-to-apples benchmarking across **Zag**, **Rattle**, and **C++ (`g++ -O3` / `-O0`)** on both x86-64 and ARM64.

By using **signed 64-bit Q16.16 fixed-point integer arithmetic** with explicit sign-magnitude truncation (`p >= 0 ? p >> 16 : -((-p) >> 16)`), there is **zero floating-point FMA/rounding drift** across ISAs, backends, or optimization flags: every conformant implementation MUST produce the **exact same `HITS` count and 48-bit `CHECKSUM` down to the very last bit**.

---

## 1. Exact Q16.16 Fixed-Point Arithmetic Specification

- **Scale**: `ONE = 65536` (`1 << 16`), `T_MAX = 65536000` (`1000.0` in Q16.16), `T_EPS = 64` (`1/1024` in Q16.16).
- **Fixed-point multiply `qmul(a, b)`**:
  ```text
  p = a * b
  if p >= 0: return p >> 16
  else:      return -((-p) >> 16)
  ```
  All coordinates lie in `[-16, +16]` (`|v| <= 2^20`), so `|p| <= 2^40 << 2^62` (strictly overflow-free in signed `i64`).
- **Fixed-point divide `qdiv(a, b)`** (`b != 0`):
  ```text
  neg = (a < 0) != (b < 0)
  aa  = abs(a)
  bb  = abs(b)
  q   = (aa << 16) / bb     // exact non-negative floor integer division
  return -q if neg else q
  ```
- **Integer square root `isqrt64(n)`** (`n >= 0`):
  Exact restoring binary square root returning $\lfloor \sqrt{n} \rfloor$ such that $r^2 \le n < (r + 1)^2$.
- **Fixed-point square root `qsqrt(x)`** (`x >= 0`):
  `qsqrt(x) = isqrt64(x << 16)` (for `x <= 2^40`, `x << 16 <= 2^56 < 2^62`, overflow-free).

---

## 2. Deterministic Scene & Camera Geometry

- **Resolution**: `128 × 128` (`16,384` primary rays per frame).
- **Per-frame camera origin** for frame `f` (`0 <= f < frames`):
  - `ox = (f & 15) * 2048` (`0.03125` Q16.16 step)
  - `oy = ((f >> 4) & 7) * 1024` (`0.015625` Q16.16 step)
  - `oz = 0`
  (Varying the camera per frame guarantees optimizing compilers cannot hoist the frame loop.)
- **Primary ray direction** for pixel `(px, py)` in `[0..127] × [0..127]`:
  - `dx = (px - 64) * 1024`
  - `dy = (64 - py) * 1024`
  - `dz = 65536` (`+1.0`)
- **8 Scene Spheres** `(cx, cy, cz, r, albedo_r, albedo_g, albedo_b)` in Q16.16 + 8-bit RGB:

| `k` | `cx` | `cy` | `cz` | `r` | `albedo_r` | `albedo_g` | `albedo_b` |
|---:|---:|---:|---:|---:|---:|---:|---:|
| 0 | `-78643` | `26214` | `209715` | `49152` | `230` | `80` | `70` |
| 1 | `0` | `0` | `229376` | `55706` | `70` | `200` | `110` |
| 2 | `85197` | `19661` | `249037` | `52429` | `80` | `130` | `240` |
| 3 | `-39322` | `-45875` | `183501` | `32768` | `240` | `200` | `60` |
| 4 | `45875` | `-39322` | `190054` | `36045` | `210` | `90` | `210` |
| 5 | `0` | `72090` | `288358` | `58982` | `80` | `220` | `220` |
| 6 | `-111411` | `-32768` | `314573` | `65536` | `240` | `140` | `60` |
| 7 | `104858` | `-52429` | `340787` | `72090` | `190` | `190` | `210` |

- **Conservative Enclosing AABB**:
  Each sphere `k` is enclosed in `[c - r - 8, c + r + 8]` on all 3 axes (`pad = 8` Q16.16 units = `0.000122`, guaranteeing zero false negatives under integer division rounding).
- **Lambertian Shading & Pixel Checksum**:
  - Directional light: `L = (37837, 37837, -37837)` ($\approx (1/\sqrt{3}, 1/\sqrt{3}, -1/\sqrt{3})$).
  - On hit (`best_idx >= 0`):
    - `h = o + qmul(best_t, d)`
    - `n = qdiv(h - c, r)`
    - `ndotl = max(0, qmul(nx, Lx) + qmul(ny, Ly) + qmul(nz, Lz))`
    - `sh = min(65536, 16384 + ((ndotl * 3) >> 2))`
    - `cr = clamp((ar * sh) >> 16, 0, 255)` (similarly `cg`, `cb`)
  - On sky miss:
    - `cr = 20 + (py >> 2)`, `cg = 40 + (py >> 1)`, `cb = 100 + py`
  - Running 48-bit checksum (`MASK48 = 281474976710655`):
    - `rgb = (cr << 16) | (cg << 8) | cb`
    - `checksum = (checksum * 131 + rgb + 1) & 281474976710655`

---

## 3. Ground-Truth Golden Outputs (Python Verified)

| `frames` | `RAYS` (`16384 * frames`) | Exact `HITS` | Hit Rate | Exact 48-bit `CHECKSUM` |
|---:|---:|---:|---:|---:|
| 1 | `16384` | `3395` | `20.72%` | `150732844647733` |
| 4 | `65536` | `13614` | `20.77%` | `257870711793146` |
| 16 | `262144` | `54989` | `20.98%` | `269135627447925` |
| 32 | `524288` | `109993` | `20.98%` | `44920340713474` |

Frame `0` MUST always match `HITS=3395` and `CHECKSUM=150732844647733`.

---

## 4. Required Verification Obligations (`--verify`)

1. **Ray-sphere discriminant non-negativity & `isqrt64` exactness**: Verify `disc < 0` rejects intersection, `disc >= 0` yields `r = isqrt64(disc << 16)` satisfying $r^2 \le (\text{disc} \ll 16) < (r + 1)^2$.
2. **Closest-hit monotonicity**: Verify `best_t` strictly decreases on every accepted update (`0 < t < best_t`), never accepts non-positive or farther hits.
3. **AABB containment invariant**: Exhaustively verify across all `128 × 128 × 8 = 131,072` ray-sphere pairs on frame `0` that every sphere intersection passes its enclosing AABB slab test (`0` false negatives).
4. **Bounds safety**: Verify sphere index `0 <= k < 8`, pixel coordinates `0 <= px, py < 128`, and shaded RGB channels `0 <= cr, cg, cb <= 255`.

---

## 5. CLI & Output Contract

- `--verify`:
  ```text
  WORKLOAD=ray_tracer MODE=verify OBLIGATIONS=4/4 VERIFIED=1
  ```
- `--bench <frames>` (default `16`):
  ```text
  WORKLOAD=ray_tracer HITS=<exact> CHECKSUM=<exact> RAYS=<exact> VERIFIED=1
  ```
