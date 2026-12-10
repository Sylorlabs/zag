#!/usr/bin/env python3
"""Compare checksum-verified native x86-64 reductions through focused Zag drivers."""
import argparse
import array
import csv
import hashlib
import json
import os
import platform
from pathlib import Path
import random
import statistics
import struct
import subprocess
import sys
import tempfile
import time


CONFIG = {'l1': (2049, 131072), 'large': (4194307, 36)}
STRIDE_C = '''
#include <stdint.h>

struct slot { uint32_t value, padding; };
_Static_assert(sizeof(struct slot) == 8, "reference layout mismatch");
uint32_t reduce(const struct slot *p, int n) {
    uint32_t s = 0;
    for (int i = 0; i < n; ++i) s += p[i].value;
    return s;
}
'''
PACKED_C = '''
#include <stdint.h>

uint32_t reduce(const uint32_t *p, int n) {
    uint32_t s = 0;
    for (int i = 0; i < n; ++i) s += p[i];
    return s;
}
'''
C_MAIN = '''
#include <stdint.h>
extern const unsigned char bench_data[];
uint32_t reduce(const void *p, int n);
int main(void) {
    uint32_t r = 0;
    for (int i = 0; i < {repeat}; ++i) r += reduce(bench_data, {count});
    return r != UINT32_C({expected});
}
'''
ZAG = '''
fn reduce(a: *i32, n: i32) i32 {{
    let s: i32 = 0;
    let i: i32 = 0;
    while (i < n) {{
        s = s + a[i];
        i = i + 1;
    }}
    return s;
}}

fn main() i32 {{
    let data: *i32 = 67108864 as *i32;
    let total: i32 = 0;
    let repeat: i32 = 0;
    while (repeat < {repeat}) {{
        total = total + reduce(data, {count});
        repeat = repeat + 1;
    }}
    if (total != {expected}) {{ return 1; }}
    return 0;
}}
'''
ASM = '''
.section .rodata
.balign 64
.global bench_data
bench_data:
.incbin "{input_}"
.section .note.GNU-stack,"",@progbits
'''
MODES = {
    'scalar': ('off', 'x86-64-v1'),
    'sse2': ('on', 'x86-64-v1'),
    'avx2': ('on', 'x86-64-v3'),
    'avx512': ('on', 'x86-64-v4'),
}

def prepare_inputs(root):
    for name, (count, repeat) in CONFIG.items():
        folder = root / name
        folder.mkdir(exist_ok=True)
        rng = random.Random(123435)
        packed = array.array('I', (rng.getrandbits(32) for _ in range(count)))
        same_stride = array.array('I', [0]) * (2 * count)
        same_stride[::2] = packed
        same_stride[1::2] = array.array('I', [0xA5A5A5A5]) * count
        assert struct.pack('=H', 1) == b'\x01\x00'
        assert same_stride.itemsize == packed.itemsize == 4
        expected = (sum(packed) * repeat) % 2**32
        signed = expected if expected < 2**31 else expected - 2**32
        (folder / 'kernel.zag').write_text(
            ZAG.format(repeat=repeat, count=count, expected=signed))
        (folder / 'main.c').write_text(
            C_MAIN.replace('{repeat}', str(repeat)).replace('{count}', str(count))
                  .replace('{expected}', str(expected)))
        for variant, vals, implementation in [
            ('same-stride', same_stride, STRIDE_C),
            ('packed', packed, PACKED_C),
        ]:
            input_ = folder / f'{variant}.bin'
            input_.write_bytes(vals.tobytes())
            (folder / f'{variant}.S').write_text(ASM.format(input_=input_))
            (folder / f'{variant}.c').write_text(implementation)

def patch_data(exe, data):
    img = bytearray(exe.read_bytes())
    assert img[:6] == b'\x7fELF\x02\x01'
    phoff, = struct.unpack_from('<Q', img, 32)
    phentsize, phnum = struct.unpack_from('<HH', img, 54)
    for ph in range(phoff, phoff + phnum * phentsize, phentsize):
        typ, flags, offset, vaddr, _, file_size, mem_size, align = \
            struct.unpack_from('<IIQQQQQQ', img, ph)
        if typ != 1 or flags != 4 or vaddr != 67108864:
            continue
        assert file_size == mem_size == 0 and len(img) == offset and align == 4096
        struct.pack_into('<QQ', img, ph + 32, len(data), len(data))
        img.extend(data)
        exe.write_bytes(img)
        return
    raise RuntimeError(f'{exe} does not have an empty read-only segment')


def guard_ordinary(compiler, root):
    profiles = ((2, 'x86-64-v1', ''), (4, 'x86-64-v3', 'avx2'),
                (8, 'x86-64-v4', 'avx512f'))
    flags = Path('/proc/cpuinfo').read_text().splitlines()
    supported = set(next(line.split(':', 1)[1].split() for line in flags
                         if line.startswith('flags')))
    for lanes, profile, feature in profiles:
        if feature and feature not in supported:
            print(f'{profile}: skipped (host lacks {feature})', flush=True)
            continue
        for count in (2 * lanes, 2 * lanes + 1):
            start = 4096 - 4 - (count - 1) * 8
            data = bytearray([0xA5] * 4096)
            for i in range(count):
                struct.pack_into('<I', data, start + i * 8, i + 1)
            source = root / 'guard.zag'
            source.write_text(f"""fn reduce(a: *i32, n: i32) i32 {{
    let sum: i32 = 0;
    let i: i32 = 0;
    while (i < n) {{ sum = sum + a[i]; i = i + 1; }}
    return sum;
}}
fn main() i32 {{
    let a: *i32 = {67108864 + start} as *i32;
    if (reduce(a, {count}) != {count * (count + 1) // 2}) {{ return 1; }}
    return 0;
}}
""")
            for mode in ('off', 'on'):
                binary = root / 'guard'
                options = [f'--cpu={profile}', f'--vectorize={mode}', '--no-analyze',
                           '--no-zagd', '--no-foreground-cache']
                view = subprocess.run([compiler, 'view', source, '--level', 'native', *options],
                                      check=True, capture_output=True, timeout=45)
                if (b'lowering=zir-direct' not in view.stdout or
                    (b'reduce: vectorized' in view.stdout) != (mode == 'on')):
                    raise RuntimeError(f'{profile}/{mode}: unexpected lowering {view.stdout!r}')
                subprocess.run([compiler, source, '-o', binary, *options], check=True,
                               capture_output=True, timeout=45)
                patch_data(binary, data)
                result = subprocess.run([binary], capture_output=True, timeout=10)
                if (result.returncode, result.stdout, result.stderr) != (0, b'', b''):
                    raise RuntimeError(f'{profile} n={count}, vectorize={mode}: {result!r}')
                print(f'{profile} n={count}, vectorize={mode}: PASS', flush=True)

REFERENCE = {
    'gcc-stride8': ('same-stride', []),
    'gcc-stride8-v512': ('same-stride', ['-mprefer-vector-width=512']),
    'gcc-stride4': ('packed', []),
    'gcc-stride4-v512': ('packed', ['-mprefer-vector-width=512']),
}

def prepare(root):
    prepare_inputs(root)
    for case in CONFIG:
        folder = root / case
        for label, (variant, extra) in REFERENCE.items():
            cmd = ['gcc', '-O3', '-march=native', *extra,
                   str(folder / 'main.c'), str(folder / (variant + '.c')),
                   str(folder / (variant + '.S')), '-o', str(folder / label)]
            subprocess.run(cmd, check=True)
            (folder / (label + '.command')).write_text(' '.join(cmd) + '\n')

def build(root, label, driver):
    for case in CONFIG:
        folder = root / case
        data = (folder / 'same-stride.bin').read_bytes()
        for mode in MODES:
            name = label + '-' + mode
            executable = folder / name
            cmd = [driver, str(folder / 'kernel.zag'), str(executable), mode]
            proc = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                  text=True, check=True, timeout=60)
            (folder / (name + '.command')).write_text(' '.join(cmd) + '\n')
            (folder / (name + '.report')).write_text(proc.stdout + proc.stderr)
            assert 'lowering=zir-direct' in proc.stdout
            assert ('reduce: vectorized' in proc.stdout) == (mode != 'scalar')
            patch_data(executable, data)
            returncode = subprocess.run([str(executable)], timeout=60).returncode
            (folder / (name + '.status')).write_text(str(returncode) + '\n')
            print(case, name, returncode, flush=True)
            if label == 'fixed' and returncode != 0:
                raise RuntimeError(f'checksum or execution failed after the change: {case}/{name}')

def run(root, runs):
    for case in CONFIG:
        folder = root / case
        compiler_cases = [label + '-' + mode
                          for label in ('before', 'fixed')
                          for mode in MODES]
        eligible = [name for name in compiler_cases
                    if (folder / (name + '.status')).read_text().strip() == '0']
        eligible += list(REFERENCE)
        rows = []
        for run in range(runs + 2):
            order = eligible[run % len(eligible):] + eligible[:run % len(eligible)]
            if run % 2:
                order.reverse()
            for name in order:
                start = time.perf_counter_ns()
                subprocess.run([str(folder / name)], check=True)
                ended = time.perf_counter_ns()
                if run >= 2:
                    rows.append((run - 1, name, (ended - start) / 1e6))
        with (folder / 'focused-runs.csv').open('w', newline='') as fout:
            cw = csv.writer(fout)
            cw.writerow(['round', 'case', 'milliseconds'])
            cw.writerows(rows)
        metadata = {'affinity': sorted(os.sched_getaffinity(0)),
                    'host': platform.platform(),
                    'gcc': subprocess.check_output(['gcc', '--version'], text=True).splitlines()[0],
                    'runs': runs, 'input_count_and_reps': CONFIG[case],
                    'failed_preflight': [name for name in compiler_cases if name not in eligible],
                    'results': {}}
        for name in eligible:
            times = [t for _, c, t in rows if c == name]
            metadata['results'][name] = {
                'median_ms': statistics.median(times),
                'p10_ms': statistics.quantiles(times, n=10)[0],
                'p90_ms': statistics.quantiles(times, n=10)[-1],
                'exe_sha256': hashlib.sha256((folder / name).read_bytes()).hexdigest(),
                'command': (folder / (name + '.command')).read_text().strip(),
            }
        (folder / 'focused-summary.json').write_text(json.dumps(metadata, indent=2) + '\n')
        print(case, json.dumps({name: round(result['median_ms'], 2)
                               for name, result in metadata['results'].items()}), flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('before', type=Path)
    parser.add_argument('fixed', type=Path)
    parser.add_argument('outdir', type=Path)
    parser.add_argument('--runs', type=int, default=30)
    args = parser.parse_args()
    if args.runs < 30:
        parser.error('--runs must be at least 30')
    root = args.outdir.resolve()
    root.mkdir(parents=True, exist_ok=False)
    prepare(root)
    build(root, 'before', str(args.before.resolve()))
    build(root, 'fixed', str(args.fixed.resolve()))
    run(root, args.runs)


if __name__ == '__main__':
    if len(sys.argv) == 3 and sys.argv[1] == '--ordinary-guard':
        with tempfile.TemporaryDirectory(prefix='zag-vector-guard-') as temp:
            guard_ordinary(Path(sys.argv[2]).resolve(), Path(temp))
    else:
        main()
