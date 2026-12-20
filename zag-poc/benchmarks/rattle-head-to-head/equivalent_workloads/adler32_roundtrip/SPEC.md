# Equivalent Workload 1: Verified RFC 1950 Adler-32 + Lossless RFC 1951 Stored-Block Round-Trip

## Purpose

This specification defines a **100% equivalent computational and verification workload** for head-to-head benchmarking between **Zag**, **Anthropic's Rattle** (`anthropics/rattle@3237c1496bb7566637d2bacf51c67d8c984d4e56`), and **C++ (`g++ -O3` / `-O0`)**.

Every implementation MUST consume the exact same deterministic byte stream, emit valid RFC 1950 / RFC 1951 zlib stored-block frames (wire-compatible with both standard `zlib` and Rattle's `examples/zlib`), verify the exact same four mathematical obligations, and produce bit-identical stdout witnesses.

---

## 1. Deterministic Corpus Generator

- **Block size**: `BUF_LEN = 65536` bytes (`64 KiB`) per iteration.
- **Total corpus size**: `BYTES = 65536 * iters` bytes.
- **PRNG**: 32-bit Linear Congruential Generator (Numerical Recipes parameters), initialized once before iteration `0` to `SEED_0 = 0x12345678` (`305419896`):
  ```text
  s = 305419896   // 0x12345678
  for iter in 0 .. iters - 1:
      for i in 0 .. 65535:
          s = (s * 1664525 + 1013904223) & 0xFFFFFFFF
          buf[i] = (s >> 16) & 0xFF
  ```
- Advancing `s` continuously across iterations ensures every block is distinct and prevents optimizing compilers (`g++ -O3`, Rattle O3, or Zag Freedom-ON) from hoisting loop-invariant work across `iters`.

---

## 2. Computational Kernel

For each iteration `iter` in `0 .. iters - 1`:

1. **Generate `buf[0..65535]`** from the continuous LCG stream.
2. **Deferred-Reduction RFC 1950 Adler-32**:
   - Modulus: `ADLER_BASE = 65521` (largest prime `< 2^16`).
   - Chunk size: `NMAX = 5552` bytes (largest `k` such that `65520 + 65520*k + 255*k*(k+1)/2 < 2^32`).
   - Fast Barrett/folded reduction (exact for all `x` in `[0, 2^32 - 1]` using `65536 ≡ 15 (mod 65521)`):
     ```text
     t1 = (x & 65535) + ((x >> 16) * 15)
     t2 = (t1 & 65535) + ((t1 >> 16) * 15)
     if t2 >= 65521: t2 = t2 - 65521
     return t2
     ```
   - Chained state `(total_s1, total_s2)` starts at `(1, 0)` before iteration `0` and updates across all `iters` blocks so the final `CHECKSUM = (total_s2 << 16) | total_s1` equals the exact RFC 1950 `adler32` of the entire `65536 * iters`-byte stream.
3. **Lossless RFC 1950 / RFC 1951 Stored-Block Encode → Decode Round-Trip**:
   - `encode_zlib_stored(buf, 65536, enc)` emits a standards-compliant **65,562-byte** zlib stream:
     - 2-byte RFC 1950 header: `CMF = 0x78` (`120`), `FLG = 0x01` (`1`) — satisfies `(CMF * 256 + FLG) % 31 == 0` and `FDICT == 0`.
     - 4 RFC 1951 stored blocks (`BTYPE = 00`), each `BLOCK_SIZE = 16384` bytes (`4 * 16384 = 65536`), preceded by its 5-byte header:
       - `byte[0]`: `BFINAL` (`1` on the last block, `0` otherwise)
       - `byte[1..2]`: `LEN` little-endian (`16384 = 0x4000`)
       - `byte[3..4]`: `NLEN = LEN ^ 0xFFFF` little-endian (`49151 = 0xBFFF`)
       - `byte[5..5+LEN-1]`: raw payload bytes
     - 4-byte RFC 1950 trailer: big-endian Adler-32 of `buf`.
     - Exact wire length: `2 + 4 * (5 + 16384) + 4 = 65562` bytes (`<= ENC_CAP = 65600`).
     - Wire-verified against Python `zlib.decompress` and compatible with Rattle's `examples/zlib` decompressor.
   - `decode_zlib_stored(enc, enc_len, dec, 65536)` validates header checksum, block `BTYPE == 00`, `LEN ^ NLEN == 0xFFFF`, bounds, and Adler-32 trailer, reconstructing `dec[0..65535]`.
   - Every iteration asserts `dec_len == 65536` and `dec[i] == buf[i]` for all `0 <= i < 65536`.

---

## 3. Ground-Truth Golden Checksums (Python `zlib.adler32` & `zlib.decompress` Verified)

| `iters` | `BYTES` (`65536 * iters`) | Exact Decimal `CHECKSUM` | Hex `CHECKSUM` |
|---:|---:|---:|---|
| 1 | `65536` | `2040763344` | `0x79a393d0` |
| 8 | `524288` | `1710966212` | `0x65fb45c4` |
| 16 | `1048576` | `1136594567` | `0x43bf0e87` |
| 64 | `4194304` | `4167149232` | `0xf861a6b0` |
| 128 | `8388608` | `50600257` | `0x03041941` |
| 256 | `16777216` | `1962244330` | `0x74f578ea` |

- Block 0 MUST always match `2040763344` (`0x79a393d0`) regardless of `<iters>`.
- Any implementation whose checksum, decoded bytes, or exit code disagrees with the ground truth MUST fail non-zero.

---

## 4. Required Verification Obligations (Comparable Across Zag & Rattle/AnTT)

Both Zag (`--verify` mode) and Rattle/AnTT (`adler32_roundtrip.antt`) MUST discharge the exact same four obligations:

1. **Bounds safety**: For every read/write on `buf[i]`, `enc[j]`, and `dec[k]`, prove $0 \le i < N$, $0 \le j < 65562 \le 65600$, and $0 \le k < N$.
2. **Modular invariant**: Prove $0 \le s_1 < 65521 \land 0 \le s_2 < 65521$ initially and after every reduction step.
3. **Barrett / deferred reduction equivalence**: Prove that `barrett_mod65521(x) == x % 65521` over the full `NMAX = 5552` accumulator domain (`[0, 1481280]` for `s1` and `[0, 2^32 - 1]` for `s2`) and that deferred chunked Adler-32 equals per-byte `% 65521` Adler-32.
4. **Lossless round-trip identity**: Prove `decode_zlib_stored(encode_zlib_stored(x)) == x` for all valid inputs (including empty, single-byte, block-boundary, and 65,536-byte buffers) and rejection of corrupted headers, `NLEN`, or Adler-32 trailers.

---

## 5. CLI & Output Contract

- `--verify`: Runs ONLY the 4 verification obligations (no heavy benchmark loop) and prints:
  ```text
  WORKLOAD=adler32_roundtrip MODE=verify OBLIGATIONS=4/4 VERIFIED=1
  ```
- `--bench <iters>`: Runs `<iters>` iterations (default `64` if omitted) and prints:
  ```text
  WORKLOAD=adler32_roundtrip CHECKSUM=<exact_decimal> BYTES=<exact_decimal> VERIFIED=1
  ```
