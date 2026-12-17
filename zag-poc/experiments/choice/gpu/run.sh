#!/usr/bin/env bash
set -euo pipefail
here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
ZNC=${ZNC:-$here/../../../znc}
ZNC=$(realpath "$ZNC")
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
cd "$tmp"
cp "$here/fill.zag" .
flags=(--no-zagd --no-zagd-profile --no-foreground-cache)
"$ZNC" fill.zag --target vulkan-compat "${flags[@]}" -o vulkan.spv
"$ZNC" fill.zag --target opengl-compat "${flags[@]}" -o opengl.glsl
"$ZNC" fill.zag --target opencl-compat "${flags[@]}" -o opencl.spv
"$ZNC" fill.zag --target metal-compat "${flags[@]}" -o metal.msl
"$ZNC" fill.zag --target amdgpu-gfx1010 "${flags[@]}" -o fill.zgk
sha256sum -c "$here/fixtures.sha256"
cat "$here/selector.zag" "$here/test.zag" > suite.zag
"$ZNC" suite.zag "${flags[@]}" --analyze-strict -o suite
./suite
