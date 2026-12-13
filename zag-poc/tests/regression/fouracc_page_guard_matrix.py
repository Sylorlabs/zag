#!/usr/bin/env python3
"""Run AVX-512 offset-4 reduction cases against a trailing unmapped page.

The focused driver interface is: DRIVER SOURCE OUTPUT avx512
"""
import argparse
import importlib.util
import random
import struct
import subprocess
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parents[2]
fixture_spec = importlib.util.spec_from_file_location(
    "vector_reduction_fixture", root / "benchmarks/run_vector_reduction.py")
fixture = importlib.util.module_from_spec(fixture_spec)
fixture_spec.loader.exec_module(fixture)

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("driver", type=Path, help="source-built focused Zag driver")
args = parser.parse_args()
page = 4096
data = bytearray(random.Random(72885).randbytes(page))
lines = [
    "fn vec_sum(a:*i32,n:i32) i32 { let s:i32=0; let i:i32=0; while(i<n){s=s+a[i];i=i+1;} return s; }",
    "fn main() i32 {",
    "  let null_address:*i32=0 as *i32;",
    "  if(vec_sum(null_address,0)!=0){return 250;}",
    "  if(vec_sum(null_address,(0-2147483647-1))!=0){return 251;}"
]
cases = []
idx = 0
for k in range(8):
    phase = 4 + 8 * k
    peel = (64 - ((phase + 60) % 64)) // 8
    for extra, gap, label in ((8, 0, "short exact-end"),
                              (9, 56, "short tail"),
                              (32, 0, "empty scalar tail"),
                              (33, 0, "one scalar tail")):
        idx += 1
        n = peel + extra
        start = page - gap - 4 - (n - 1) * 8
        actual_phase = (0x4000000 + start) % 64
        total = 0
        for i in range(n):
            total = (total + struct.unpack_from("<I", data, start + i * 8)[0]) & 0xffffffff
        expected = total if total < 0x80000000 else total - 0x100000000
        lines.append(f"  if(vec_sum({0x4000000 + start} as *i32,{n})!={expected}){{return {idx};}}")
        cases.append((actual_phase, n, label))
lines += ["  return 0;", "}"]

with tempfile.TemporaryDirectory(prefix="zag-fouracc-page-guard-") as temp:
    temp = Path(temp)
    source = temp / "fouracc-page-guard.zag"
    source.write_text("\n".join(lines) + "\n")
    exe = temp / "fouracc-page-guard"
    build = subprocess.run([str(args.driver.resolve()), str(source), str(exe), "avx512"],
                           capture_output=True, text=True, timeout=120)
    if build.returncode:
        raise SystemExit("source build failed:\n" + build.stdout + build.stderr)
    if "vec_sum: vectorized lanes=8" not in build.stdout or "lowering=zir-direct" not in build.stdout:
        raise SystemExit("expected AVX-512 ZIR route missing:\n" + build.stdout)
    fixture.patch_data(exe, data)
    run = subprocess.run([str(exe)], capture_output=True, timeout=30)
    if (run.returncode, run.stdout, run.stderr) != (0, b"", b""):
        raise SystemExit(f"guard matrix mismatch: {run!r}")
print(f"PASS: {len(cases)} page-boundary cases across phases 4,12,...,60; null/zero and null/INT_MIN")
