#!/usr/bin/env bash
# TradingCore ASIC lane — generic top-level Yosys synthesis (pre-silicon).
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$HERE"
IMAGE="${TRADINGCORE_RTL_IMAGE:-ghcr.io/tinytapeout/openlane2:ihp-v3.0.0.dev23}"
mkdir -p evidence

echo "=== Yosys generic synthesis: tc_top (four kernels) ===" | tee evidence/synth-top.log
docker run --rm --memory 2g --memory-swap 2g --cpus 1 \
  -v "$HERE:/work:ro" -w /work --entrypoint bash "$IMAGE" -c '
set -euo pipefail
yosys -Q -p "script synth/synth_top.ys" 2>&1
' 2>&1 | tee -a evidence/synth-top.log
grep -q 'End of script' evidence/synth-top.log
echo "ASIC_TOP_SYNTH_PASS"
