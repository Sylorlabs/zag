#!/usr/bin/env bash
# hooks/run_optional_rust.sh — Optional Rust (-C opt-level=3 -C target-cpu=native)
# build hook. Generates ephemeral Rust counterparts into an external temp dir
# (never inside zag-poc/, preserving check_pure_zag_tree.sh compliance) and writes
# compile metadata + built binary paths for run_head_to_head.sh.
#
# Usage: run_optional_rust.sh BIN_OUT_DIR COMPILE_CSV
set -euo pipefail

if [ "$#" -ne 2 ]; then
    echo "usage: $0 BIN_OUT_DIR COMPILE_CSV" >&2
    exit 2
fi

BIN_OUT=$1
COMPILE_CSV=$2

if ! command -v rustc >/dev/null 2>&1; then
    echo "hook[rust]: rustc not installed; skipping Rust comparator." >&2
    exit 0
fi

mkdir -p "$BIN_OUT"
SRC_TMP=$(mktemp -d "${TMPDIR:-/tmp}/zag-h2h-rust.XXXXXX")
trap 'rm -rf "$SRC_TMP"' EXIT

RUST_VER=$(rustc --version | head -n 1)
echo "hook[rust]: using $RUST_VER" >&2

cat > "$SRC_TMP/adler32_lz_bench.rs" <<'EOF'
use std::env;
use std::process;

fn parse_pos_i32(s: &str, limit: i64) -> i32 {
    if s.is_empty() || s.len() > 10 { return -1; }
    let mut v: i64 = 0;
    for b in s.bytes() {
        if b < b'0' || b > b'9' { return -1; }
        v = v * 10 + (b - b'0') as i64;
    }
    if v > limit { -1 } else { v as i32 }
}

fn adler32_block(data: &[u8]) -> i64 {
    let mut a: i64 = 1;
    let mut b: i64 = 0;
    let mut i = 0usize;
    let n = data.len();
    while i < n {
        let stop = (i + 5552).min(n);
        while i < stop {
            a += data[i] as i64;
            b += a;
            i += 1;
        }
        a %= 65521;
        b %= 65521;
    }
    ((b << 16) | a) & 0xFFFF_FFFF
}

fn fill_payload(buf: &mut [u8], seed: i64) {
    let mut state: i64 = (seed.wrapping_mul(1103515245).wrapping_add(12345)) & 0x7FFF_FFFF;
    for i in 0..buf.len() {
        let lane = i & 63;
        if lane < 20 {
            buf[i] = ((lane * 7 + 65) % 26 + 65) as u8;
        } else if lane < 36 {
            buf[i] = (48 + ((((i as i32) >> 8) + seed as i32) & 15)) as u8;
        } else if lane < 52 {
            if i >= 256 { buf[i] = buf[i - 256]; } else { buf[i] = (97 + (lane % 26)) as u8; }
        } else {
            state = (state.wrapping_mul(1103515245).wrapping_add(12345)) & 0x7FFF_FFFF;
            buf[i] = ((state >> 16) & 255) as u8;
        }
    }
}

#[inline]
fn hash4(data: &[u8], pos: usize) -> usize {
    let v: i64 = (data[pos] as i64)
        | ((data[pos + 1] as i64) << 8)
        | ((data[pos + 2] as i64) << 16)
        | ((data[pos + 3] as i64) << 24);
    let h: i64 = (v.wrapping_mul(2654435761)) & 0xFFFF_FFFF;
    ((h >> 20) & 4095) as usize
}

fn lz_compress_block(src: &[u8], out: &mut [u8], hash_head: &mut [i32]) -> usize {
    hash_head.fill(-1);
    let n = src.len();
    let mut ip = 0usize;
    let mut op = 0usize;
    let mut lit_start = 0usize;

    while ip < n {
        let b0 = src[ip];
        let mut rle_len = 1usize;
        let rle_limit = (ip + 66).min(n);
        while ip + rle_len < rle_limit && src[ip + rle_len] == b0 {
            rle_len += 1;
        }
        if rle_len >= 4 {
            while lit_start < ip {
                let chunk = (ip - lit_start).min(128);
                out[op] = (chunk - 1) as u8;
                op += 1;
                out[op..op + chunk].copy_from_slice(&src[lit_start..lit_start + chunk]);
                op += chunk;
                lit_start += chunk;
            }
            out[op] = (128 + (rle_len - 3)) as u8;
            out[op + 1] = b0;
            op += 2;
            ip += rle_len;
            lit_start = ip;
        } else {
            let mut matched = false;
            let mut best_len = 0usize;
            let mut best_dist = 0usize;
            if ip + 4 <= n {
                let h = hash4(src, ip);
                let cand = hash_head[h];
                hash_head[h] = ip as i32;
                if cand >= 0 {
                    let c = cand as usize;
                    let dist = ip - c;
                    if dist >= 1 && dist <= 32768 {
                        let max_m = (n - ip).min(67);
                        let mut mlen = 0usize;
                        while mlen < max_m && src[c + mlen] == src[ip + mlen] {
                            mlen += 1;
                        }
                        if mlen >= 4 {
                            matched = true;
                            best_len = mlen;
                            best_dist = dist;
                        }
                    }
                }
            }
            if matched {
                while lit_start < ip {
                    let chunk = (ip - lit_start).min(128);
                    out[op] = (chunk - 1) as u8;
                    op += 1;
                    out[op..op + chunk].copy_from_slice(&src[lit_start..lit_start + chunk]);
                    op += chunk;
                    lit_start += chunk;
                }
                out[op] = (192 + (best_len - 4)) as u8;
                let d_enc = best_dist - 1;
                out[op + 1] = (d_enc & 255) as u8;
                out[op + 2] = ((d_enc >> 8) & 255) as u8;
                op += 3;
                ip += best_len;
                lit_start = ip;
            } else {
                ip += 1;
            }
        }
    }
    while lit_start < n {
        let chunk = (n - lit_start).min(128);
        out[op] = (chunk - 1) as u8;
        op += 1;
        out[op..op + chunk].copy_from_slice(&src[lit_start..lit_start + chunk]);
        op += chunk;
        lit_start += chunk;
    }
    let sum = adler32_block(src);
    out[op] = ((sum >> 24) & 255) as u8;
    out[op + 1] = ((sum >> 16) & 255) as u8;
    out[op + 2] = ((sum >> 8) & 255) as u8;
    out[op + 3] = (sum & 255) as u8;
    op + 4
}

fn lz_decompress_block(src: &[u8], clen: usize, dst: &mut [u8]) -> i32 {
    if clen < 4 { return -1; }
    let body_end = clen - 4;
    let mut ip = 0usize;
    let mut op = 0usize;
    let dst_cap = dst.len();
    while ip < body_end {
        let tag = src[ip] as usize;
        ip += 1;
        if tag < 128 {
            let len = tag + 1;
            if ip + len > body_end || op + len > dst_cap { return -1; }
            dst[op..op + len].copy_from_slice(&src[ip..ip + len]);
            op += len;
            ip += len;
        } else if tag < 192 {
            let len = (tag - 128) + 3;
            if ip >= body_end || op + len > dst_cap { return -1; }
            let val = src[ip];
            ip += 1;
            dst[op..op + len].fill(val);
            op += len;
        } else {
            let len = (tag - 192) + 4;
            if ip + 2 > body_end || op + len > dst_cap { return -1; }
            let d_enc = (src[ip] as usize) | ((src[ip + 1] as usize) << 8);
            let dist = d_enc + 1;
            ip += 2;
            if dist == 0 || dist > op { return -1; }
            for _ in 0..len {
                dst[op] = dst[op - dist];
                op += 1;
            }
        }
    }
    let expected = ((src[body_end] as i64) << 24)
        | ((src[body_end + 1] as i64) << 16)
        | ((src[body_end + 2] as i64) << 8)
        | (src[body_end + 3] as i64);
    if adler32_block(&dst[..op]) != expected { return -1; }
    op as i32
}

fn main() {
    let args: Vec<String> = env::args().collect();
    if args.len() < 3 || args.len() > 4 { process::exit(2); }
    let size = parse_pos_i32(&args[1], 33554432);
    let rounds = parse_pos_i32(&args[2], 100000);
    let seed = if args.len() == 4 { parse_pos_i32(&args[3], 2147483647) } else { 1337 };
    if size <= 0 || rounds <= 0 || seed < 0 { process::exit(2); }
    let sz = size as usize;
    let mut src = vec![0u8; sz];
    let mut comp = vec![0u8; sz + sz / 128 + 64];
    let mut dst = vec![0u8; sz];
    let mut hash_head = vec![-1i32; 4096];
    let mut acc_adler: i64 = 0;
    let mut rolling: i64 = 1469598103;
    let mut last_clen = 0usize;
    for r in 0..rounds {
        fill_payload(&mut src, (seed + r) as i64);
        let expected_adler = adler32_block(&src);
        let clen = lz_compress_block(&src, &mut comp, &mut hash_head);
        let dlen = lz_decompress_block(&comp, clen, &mut dst);
        if dlen != size { process::exit(3); }
        if src != dst { process::exit(4); }
        acc_adler = (acc_adler ^ expected_adler) & 0xFFFF_FFFF;
        rolling = ((rolling ^ expected_adler ^ (clen as i64)).wrapping_mul(16777619)) & 0xFFFF_FFFF;
        last_clen = clen;
    }
    comp[last_clen - 1] ^= 1;
    if lz_decompress_block(&comp, last_clen, &mut dst) != -1 { process::exit(5); }
    println!("ok size={} rounds={} compressed={} adler32={} checksum={}", size, rounds, last_clen, acc_adler, rolling);
}
EOF

cat > "$SRC_TMP/stencil_2d_bench.rs" <<'EOF'
use std::env;
use std::process;

fn parse_pos_i32(s: &str, limit: i64) -> i32 {
    if s.is_empty() || s.len() > 10 { return -1; }
    let mut v: i64 = 0;
    for b in s.bytes() {
        if b < b'0' || b > b'9' { return -1; }
        v = v * 10 + (b - b'0') as i64;
    }
    if v > limit { -1 } else { v as i32 }
}

fn init_grid(g: &mut [f64], nx: usize, ny: usize) {
    for y in 0..ny {
        let row = y * nx;
        for x in 0..nx {
            let v = if y == 0 { 100.0 }
                else if y == ny - 1 { 25.0 }
                else if x == 0 { 50.0 }
                else if x == nx - 1 { 10.0 }
                else { 0.0 };
            g[row + x] = v;
        }
    }
}

fn jacobi_step(src: &[f64], dst: &mut [f64], nx: usize, ny: usize) {
    for y in 1..(ny - 1) {
        let row = y * nx;
        let up = row - nx;
        let dn = row + nx;
        for x in 1..(nx - 1) {
            let c = src[row + x];
            let nbr = src[row + x - 1] + src[row + x + 1] + src[up + x] + src[dn + x];
            dst[row + x] = 0.5 * c + 0.125 * nbr;
        }
    }
}

fn main() {
    let args: Vec<String> = env::args().collect();
    if args.len() != 4 { process::exit(2); }
    let nx = parse_pos_i32(&args[1], 4096);
    let ny = parse_pos_i32(&args[2], 4096);
    let steps = parse_pos_i32(&args[3], 100000);
    if nx < 3 || ny < 3 || steps <= 0 { process::exit(2); }
    let (nxu, nyu) = (nx as usize, ny as usize);
    let mut a = vec![0.0f64; nxu * nyu];
    let mut b = vec![0.0f64; nxu * nyu];
    init_grid(&mut a, nxu, nyu);
    init_grid(&mut b, nxu, nyu);
    for s in 0..steps {
        if (s & 1) == 0 { jacobi_step(&a, &mut b, nxu, nyu); }
        else { jacobi_step(&b, &mut a, nxu, nyu); }
    }
    let fin = if (steps & 1) == 1 { &b } else { &a };
    let center_u6 = (fin[(nyu / 2) * nxu + (nxu / 2)] * 1_000_000.0) as i64;
    let mut h: i64 = 2166136261;
    for y in 1..(nyu - 1) {
        let row = y * nxu;
        for x in 1..(nxu - 1) {
            let q = (fin[row + x] * 1_000_000.0) as i64;
            h = ((h ^ q).wrapping_mul(16777619)) & 0xFFFF_FFFF;
        }
    }
    println!("ok nx={} ny={} steps={} center_u6={} checksum={}", nx, ny, steps, center_u6, h);
}
EOF

for wl in adler32_lz_bench stencil_2d_bench; do
    src="$SRC_TMP/$wl.rs"
    out="$BIN_OUT/$wl"
    t0=$(date +%s%N)
    rss_file="$SRC_TMP/$wl.rss"
    if command -v /usr/bin/time >/dev/null 2>&1; then
        /usr/bin/time -v -o "$rss_file" rustc -C opt-level=3 -C target-cpu=native "$src" -o "$out"
        rss_kib=$(awk -F: '/Maximum resident set size/ { gsub(/[^0-9]/,"",$2); print $2 }' "$rss_file")
    else
        rustc -C opt-level=3 -C target-cpu=native "$src" -o "$out"
        rss_kib=0
    fi
    t1=$(date +%s%N)
    ms=$(awk -v a="$t0" -v b="$t1" 'BEGIN { printf "%.3f", (b - a) / 1000000.0 }')
    bytes=$(stat -c%s "$out")
    printf 'compile,rust,%s,cold,%s,%s,%s,ok\n' "$wl" "$ms" "${rss_kib:-0}" "$bytes" >> "$COMPILE_CSV"
done
