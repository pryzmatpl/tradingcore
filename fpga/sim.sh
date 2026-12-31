#!/usr/bin/env bash
# Host-side RTL simulation for the AX7010 FPGA package in the pinned openlane2 image:
#   1. full host/JTAG/BSCANE2 top testbench (tb_tc_host.v)
#   2. cycle-by-cycle AX7010 core vs canonical RTL equivalence (fixed_mul + ofi)
#   3. Verilator lint of both AX7010 cores
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
EV="${TRADINGCORE_FPGA_EVIDENCE_DIR:-$HERE/evidence}/sim"
IMAGE="${TRADINGCORE_RTL_IMAGE:-ghcr.io/tinytapeout/openlane2:ihp-v3.0.0.dev23}"
mkdir -p "$EV"
docker run --rm --memory 2g --memory-swap 2g --cpus 2 \
  --user "$(id -u):$(id -g)" -e HOME=/tmp \
  -v "$ROOT:/work:ro" -w /work --entrypoint bash "$IMAGE" -c '
set -euo pipefail
F=fpga/rtl
R=asic/rtl
T=fpga/tb
echo "=== AX7010 host BSCAN testbench ==="
iverilog -g2012 -o /tmp/tb_host.vvp \
  $F/tc_fixed_mul_ax7010_core.sv $F/tc_ofi_ax7010_core.sv \
  $R/tc_microprice.sv $R/tc_risk_gate.sv \
  $F/tc_scan_x.sv $F/tradingcore_top_jtag_x.sv \
  $T/bscan_stub.v $T/bscan_tap.v $T/tb_tc_host.v
vvp /tmp/tb_host.vvp
echo "=== AX7010 core equivalence testbench ==="
iverilog -g2012 -o /tmp/tb_equiv.vvp \
  $R/tc_fixed_mul.sv $R/tc_ofi.sv \
  $F/tc_fixed_mul_ax7010_core.sv $F/tc_ofi_ax7010_core.sv \
  $T/tb_ax7010_core_equiv.sv
vvp /tmp/tb_equiv.vvp
echo "=== AX7010 core Verilator lint ==="
verilator --lint-only -Wall -Wno-fatal --top-module tc_fixed_mul_ax7010_core $F/tc_fixed_mul_ax7010_core.sv
echo "VERILATOR_AX7010_LINT_PASS tc_fixed_mul_ax7010_core"
verilator --lint-only -Wall -Wno-fatal --top-module tc_ofi_ax7010_core $F/tc_ofi_ax7010_core.sv
echo "VERILATOR_AX7010_LINT_PASS tc_ofi_ax7010_core"
' 2>&1 | tee "$EV/ax7010-sim.log"
