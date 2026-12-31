#!/usr/bin/env bash
# TradingCore ASIC lane — top-level integration RTL simulation (pre-silicon).
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$HERE"
IMAGE="${TRADINGCORE_RTL_IMAGE:-ghcr.io/tinytapeout/openlane2:ihp-v3.0.0.dev23}"
mkdir -p evidence

echo "=== tc_top integration testbench (iverilog/vvp, Docker capped) ===" | tee evidence/tb-top.log
docker run --rm --memory 512m --memory-swap 512m --cpus 1 \
  -v "$HERE:/work:ro" -w /work --entrypoint bash "$IMAGE" -c '
set -eu
iverilog -V 2>&1 | head -1 || true
rm -f /tmp/tb_tc_top.vvp
iverilog -g2012 -o /tmp/tb_tc_top.vvp \
  rtl/tc_ofi.sv rtl/tc_microprice.sv rtl/tc_risk_gate.sv rtl/tc_fixed_mul.sv \
  rtl/tc_top.sv tb/tb_tc_top.sv
timeout 180 vvp /tmp/tb_tc_top.vvp
' 2>&1 | tee -a evidence/tb-top.log
grep -q 'TB_TOP PASS' evidence/tb-top.log
echo "ASIC_TOP_SIM_PASS"
