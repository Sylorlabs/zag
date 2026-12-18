#!/usr/bin/env bash
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
compiler=$(realpath "${ZNC:-$root/znc}")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
mkdir std
cp "$root"/std/{vulkan_runtime,vulkan_loader,gpu_compat_contract}.zag std/
cp "$root/tests/gpu_capabilities/discovery.zag" .
python3 "$root/tests/gpu_capabilities/stubs.py" std/vulkan_runtime.zag "$root/tests/gpu_capabilities/fake.c" > stubs.c
cc -shared -fPIC "$root/tests/gpu_capabilities/fake.c" stubs.c -o discrete.so
cc -shared -fPIC -DNO_DISCRETE_QUEUE "$root/tests/gpu_capabilities/fake.c" stubs.c -o integrated.so
cc -shared -fPIC -DFAIL_DISCRETE_DEVICE "$root/tests/gpu_capabilities/fake.c" stubs.c -o failed.so
cc -shared -fPIC -DONLY_CPU "$root/tests/gpu_capabilities/fake.c" stubs.c -o cpu.so
printf 'name = "gpu-capabilities"\nversion = "0.1.0"\nedition = "2027"\n' > zag.mod
"$compiler" discovery.zag --analyze-strict --dynamic --needed libdl.so.2 --needed libc.so.6 --no-zagd --no-foreground-cache -o discovery
./discovery
echo 'PASS Vulkan discovery capability witnesses'

# Exercise the real adapter against a deterministic driver double. This checks
# the ABI and recovery logic and provides no physical GPU evidence.
python3 "$root/tests/gpu_capabilities/stubs.py" std/vulkan_runtime.zag \
    "$root/tests/gpu_capabilities/fake.c" "$root/tests/gpu_capabilities/dispatch_fake.c" > stubs.c
cc -shared -fPIC -DFULL_DISPATCH "$root/tests/gpu_capabilities/fake.c" \
    "$root/tests/gpu_capabilities/dispatch_fake.c" stubs.c -o libvulkan.so.1
cp "$root/experiments/choice/gpu/"{dispatch,selector,fill}.zag .
"$compiler" fill.zag --target vulkan-compat --no-zagd --no-foreground-cache -o vulkan.spv
grep '  vulkan.spv$' "$root/experiments/choice/gpu/fixtures.sha256" | sha256sum -c -
sed '/^fn main() i32 {$/,$d' dispatch.zag > recovery.zag
cat "$root/tests/gpu_capabilities/recovery_driver.zag" >> recovery.zag
"$compiler" recovery.zag --analyze-strict --dynamic --needed libdl.so.2 --needed libc.so.6 --no-zagd --no-foreground-cache -o recovery
./recovery
echo 'PASS Vulkan mock dispatch and recovery witnesses'
