"""Seeded station throughput and independent byte-level correctness checks."""
import argparse
import hashlib
import os
from pathlib import Path
import random
import statistics
import subprocess
import sys
import time


def stations(profile):
    cities = ["Accra", "Zürich", "東京", "São Paulo", "Nairobi", "Québec",
              "München", "Oslo", "Lima", "İzmir", "Seoul", "Montréal"]
    result = []
    for i in range(3072):
        city = cities[i % len(cities)]
        if profile == "prefix":
            name = f"Regional monitoring network / {city} / sector {i:04d}"
        else:
            name = f"{city} station {i // len(cities):03d}"
        result.append(name.encode())
    return result


def generate(path, profile, seed, rows):
    rng = random.Random(seed)
    names = stations(profile)
    with path.open("wb") as f:
        for row in range(rows):
            # Three quarters of observations belong to a small set of sites.
            roll = rng.randrange(100)
            if roll < 75:
                index = int((rng.random() ** 3) * 64)
            else:
                index = rng.randrange(len(names))
            # Station-specific climate, a seasonal cycle and daily variation.
            day = (row // 12) % 365
            season = (day if day < 183 else 365 - day) - 91
            climate = ((index * 137) % 481) - 160
            value = climate + season + rng.randrange(-45, 46) + rng.randrange(-25, 26)
            magnitude = abs(value)
            field = ("-" if value < 0 else "") + str(magnitude // 10) + "." + str(magnitude % 10)
            f.write(names[index] + b";" + field.encode() + b"\n")


def oracle(data):
    stats = {}
    for row in data.splitlines():
        name, field = row.split(b";")
        negative = field.startswith(b"-")
        if negative:
            field = field[1:]
        whole, fraction = field.split(b".")
        value = int(whole) * 10 + int(fraction)
        if negative:
            value = -value
        if name not in stats:
            stats[name] = [value, value, value, 1]
        else:
            s = stats[name]
            s[0] = min(s[0], value)
            s[1] = max(s[1], value)
            s[2] += value
            s[3] += 1

    def decimal(value):
        a = abs(value)
        return (("-" if value < 0 else "") + str(a // 10) + "." + str(a % 10)).encode()

    out = []
    for name, (lo, hi, total, count) in sorted(stats.items()):
        mean = (2 * total + count) // (2 * count)
        out.append(b";".join((name, decimal(lo), decimal(mean), decimal(hi))) + b"\n")
    return b"".join(out), len(stats)


def execute(command, path):
    return subprocess.run([*command, str(path)], stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE, timeout=120, env={**os.environ, "LC_ALL": "C"})


def edge_checks(commands, work):
    path = work / "edge"
    cases = [
        (b"", b""),
        (b"A;-0.2\nA;-0.1\nB;0.1\nB;0.2", b"A;-0.2;-0.1;-0.1\nB;0.1;0.2;0.2\n"),
    ]
    names = [b"x" * n for n in range(1, 101)]
    names += [("東" * n).encode() for n in range(1, 20)]
    data = b"\n".join(name + b";999.9" for name in reversed(names))
    cases.append((data, oracle(data)[0]))
    for data, expected in cases:
        path.write_bytes(data)
        for name, command in commands.items():
            result = execute(command, path)
            if result.returncode or result.stdout != expected:
                raise AssertionError((name, "valid edge", result.returncode, result.stderr[:200]))
    invalid = [b"A;1", b"A;1.23", b";1.0", b"A;1000.0", b"A;1.0\r\n",
               b"A" * 101 + b";1.0", b"A;1.0x",
               b"".join(("%04d;1.0\n" % i).encode() for i in range(4097)),
               b"A;0.0\n" * 1000001]
    for offset in range(16):
        for byte in (1, 31, 127):
            invalid.append(b"a" * offset + bytes([byte]) + b"z" * 12 + b";1.0")
    for data in invalid:
        path.write_bytes(data)
        for name, command in commands.items():
            result = execute(command, path)
            if result.returncode != 2 or result.stdout:
                raise AssertionError((name, "invalid edge", result.returncode, result.stdout[:100]))
    print("PASS valid and malformed edge cases", flush=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--work", required=True, type=Path)
    parser.add_argument("--zag", required=True)
    parser.add_argument("--cpp", required=True)
    parser.add_argument("--python")
    parser.add_argument("--node")
    parser.add_argument("--seed", type=int, default=84219)
    parser.add_argument("--rows", type=int, default=1000000)
    parser.add_argument("--runs", type=int, default=7)
    args = parser.parse_args()
    if not 1 <= args.rows <= 1000000 or not 1 <= args.runs <= 100:
        parser.error("rows must be 1..1000000 and runs must be 1..100")
    commands = {"Zag": [args.zag], "C++": [args.cpp]}
    if args.python:
        commands["Python"] = [sys.executable, args.python]
    if args.node:
        commands["Node"] = ["node", args.node]
    args.work.mkdir(parents=True, exist_ok=True)
    edge_checks(commands, args.work)
    for profile in ("city", "prefix"):
        path = args.work / (profile + ".txt")
        generate(path, profile, args.seed, args.rows)
        data = path.read_bytes()
        expected, count = oracle(data)
        if len(data) > 64000000:
            raise ValueError("generated input exceeds program limit")
        digest = hashlib.sha256(data).hexdigest()
        print(f"{profile}: seed={args.seed} rows={args.rows} bytes={len(data)} "
              f"stations={count} sha256={digest}", flush=True)
        del data
        samples = {name: [] for name in commands}
        # One untimed correctness/warm-up run per implementation.
        for name, command in commands.items():
            result = execute(command, path)
            if result.returncode or result.stdout != expected:
                raise AssertionError((name, profile, result.returncode, result.stderr[:200]))
        for iteration in range(args.runs):
            names = list(commands)
            shift = iteration % len(names)
            names = names[shift:] + names[:shift]
            for name in names:
                start = time.perf_counter_ns()
                result = execute(commands[name], path)
                elapsed = (time.perf_counter_ns() - start) / 1e6
                if result.returncode or result.stdout != expected:
                    raise AssertionError((name, profile, result.returncode, result.stderr[:200]))
                samples[name].append(elapsed)
        for name, times in samples.items():
            median = statistics.median(times)
            print(f"  {name}: median={median:.3f} ms min={min(times):.3f} "
                  f"max={max(times):.3f} rows/s={args.rows / (median / 1000):.0f} "
                  f"samples={','.join(f'{v:.3f}' for v in times)}", flush=True)


if __name__ == "__main__":
    main()
