"""Measure real source edits, compilation and correctness on a bounded application."""
import argparse
import os
from pathlib import Path
import re
import statistics
import subprocess
import tempfile
import time

parser = argparse.ArgumentParser()
parser.add_argument("--compiler", default=os.environ.get("ZNC", "./znc"))
parser.add_argument("--rounds", type=int, default=3)
args = parser.parse_args()
if args.rounds < 1:
    parser.error("--rounds must be positive")
compiler = str(Path(args.compiler).resolve())
source_dir = Path(__file__).resolve().parents[2] / "zag-poc" / "experiments" / "choice" / "temperatures"
app = (source_dir / "temperatures.zag").read_text()
reference = (source_dir / "reference.cpp").read_text()
zag_needle = "p - start >= 100"
cpp_needle = "pos-begin>100"
assert app.count(zag_needle) == 1 and reference.count(cpp_needle) == 1
limits = [100, 80, 64, 100]
env = dict(os.environ, ZAG_NO_ZAGD="1")
env.pop("ZAG_DIAGNOSTICS", None)

def run(command, cwd, expected=0):
    result = subprocess.run(command, cwd=cwd, env=env, capture_output=True, timeout=120)
    assert result.returncode == expected, (command, result.returncode, result.stderr, result.stdout)
    return result.stdout

def oracle(data, limit):
    stats = {}
    rows = data.split(b"\n")
    if rows[-1] == b"":
        rows.pop()
    for row in rows:
        match = re.fullmatch(rb"([^\x00-\x1f\x7f;]{1,100});(-?)([0-9]{1,3})\.([0-9])", row)
        if not match or len(match[1]) > limit:
            return 2, b""
        name, sign, whole, frac = match.groups()
        value = int(whole) * 10 + int(frac)
        if sign:
            value = -value
        stats.setdefault(name, []).append(value)
    def fmt(value):
        n = abs(value)
        return (b"-" if value < 0 else b"") + str(n // 10).encode() + b"." + str(n % 10).encode()
    out = bytearray()
    for name, values in sorted(stats.items()):
        mean = (2 * sum(values) + len(values)) // (2 * len(values))
        out.extend(b";".join((name, fmt(min(values)), fmt(mean), fmt(max(values)))) + b"\n")
    return 0, bytes(out)

with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    (root / "zag.mod").write_text('name = "edit-workload"\nversion = "0"\nedition = "2026"\n')
    paths = []
    for i, limit in enumerate(limits):
        path = f"edit{i}.zag"
        (root / path).write_text(app.replace(zag_needle, f"p - start >= {limit}"))
        (root / f"edit{i}.cpp").write_text(reference.replace(cpp_needle, f"pos-begin>{limit}"))
        paths.append(path)
    rows = []
    for i in range(20000):
        station = ("Station-%03d" % (i * 17 % 64)).encode()
        value = (i * 71 % 19999) - 9999
        rows.append(station + b";" + (b"-" if value < 0 else b"") +
                    str(abs(value) // 10).encode() + b"." + str(abs(value) % 10).encode())
    cases = [b"\n".join(rows) + b"\n", b""] + [
        b"A" * n + b";-0.1\n" + b"A" * n + b";0.0\n"
        for n in (64, 65, 80, 81, 100, 101)
    ]
    for i, data in enumerate(cases):
        (root / f"case{i}").write_bytes(data)

    def build(mode):
        if mode == "batch":
            run([compiler, "batch", *paths], root)
        elif mode == "fresh":
            for i, path in enumerate(paths):
                run([compiler, path, "--no-zagd", "--no-foreground-cache", "-o", f"fresh{i}"], root)
        else:
            for i in range(len(paths)):
                run(["g++", "-O3", "-std=c++17", f"edit{i}.cpp", "-o", f"cpp{i}"], root)

    def check(mode):
        for i, limit in enumerate(limits):
            binary = paths[i] + ".batch" if mode == "batch" else f"{mode}{i}"
            for j, data in enumerate(cases):
                status, expected = oracle(data, limit)
                assert run(["./" + binary, f"case{j}"], root, status) == expected, (mode, i, j)
            if mode == "batch":
                assert (root / binary).read_bytes() == (root / f"fresh{i}").read_bytes()

    # Establish the byte-for-byte reference before rotating timing order.
    build("fresh")
    check("fresh")
    samples = {mode: [] for mode in ("fresh", "batch", "cpp")}
    for round_ in range(args.rounds + 1):
        modes = list(samples)
        modes = modes[round_ % len(modes):] + modes[:round_ % len(modes)]
        for mode in modes:
            start = time.perf_counter_ns()
            build(mode)
            elapsed = (time.perf_counter_ns() - start) / 1e6
            if round_:
                samples[mode].append(elapsed)
            check(mode)
            if mode == "batch":
                for path in paths:
                    (root / (path + ".batch")).unlink()
    for mode, times in samples.items():
        print(f"{mode}: median_ms={statistics.median(times):.3f} min_ms={min(times):.3f} "
              f"max_ms={max(times):.3f} rounds={len(times)}")
