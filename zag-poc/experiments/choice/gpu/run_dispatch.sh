#!/usr/bin/env bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(realpath "$here/../../..")
compiler=$(realpath "${ZNC:-$root/znc}")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
mkdir std
cp "$root"/std/{vulkan_runtime,vulkan_loader,gpu_compat_contract}.zag std/
cp "$here"/{dispatch,selector,fill}.zag .
flags=(--no-zagd --no-zagd-profile --no-foreground-cache)
"$compiler" fill.zag --target vulkan-compat "${flags[@]}" -o vulkan.spv
grep '  vulkan.spv$' "$here/fixtures.sha256" | sha256sum -c -
printf 'name = "dispatch"\nversion = "0.1.0"\nedition = "2027"\n' > zag.mod
"$compiler" dispatch.zag --analyze-strict --dynamic --needed libdl.so.2 --needed libc.so.6 "${flags[@]}" -o dispatch
rm vulkan.spv
# CPU fallback must remain loadable if Vulkan is not installed.
if readelf -d dispatch | grep -q "NEEDED.*libvulkan"; then echo "Unexpected mandatory GPU dependency" >&2; exit 1; fi
# Deliberately disable all ICDs before checking the same binary with a driver.
VK_DRIVER_FILES="$tmp/missing.json" VK_ICD_FILENAMES="$tmp/missing.json" timeout 15 ./dispatch > absent
cat absent
grep -qx 'PASS CPU fallback only' absent
if [[ ${REQUIRE_VULKAN:-0} == 1 || ${REQUIRE_PHYSICAL_VULKAN:-0} == 1 ]]; then
    timeout 15 ./dispatch > present
    cat present
    grep -Eq '^PASS (physical|nonphysical) Vulkan dispatch and CPU fallback$' present
    if [[ ${REQUIRE_PHYSICAL_VULKAN:-0} == 1 ]]; then
        grep -qx 'PASS physical Vulkan dispatch and CPU fallback' present
    fi
fi
