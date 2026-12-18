#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ ${ZAG_REQUIRE_PHYSICAL_VULKAN:-0} != 1 ]]; then
    echo 'UNSUPPORTED: set ZAG_REQUIRE_PHYSICAL_VULKAN=1 on a physical GPU host to qualify this gate'
    exit 1
fi
exec env REQUIRE_PHYSICAL_VULKAN=1 bash experiments/choice/gpu/run_dispatch.sh
