#!/usr/bin/env bash
# Build the TradingCore AX7010 bitstream (xc7z010clg400-1) with the open
# toolchain: Yosys + nextpnr-xilinx/openXC7 + prjxray fasm2frames/xc7frames2bit.
#
# Stages the repo sources into TRADINGCORE_FPGA_WORK (default: temp dir) so the
# repo tree stays clean. Environment overrides:
#   OPENXC7_HOME  openXC7 toolchain bin directory (default ~/jtag-work/oxc7)
#   OSS_HOME      OSS CAD Suite with bin/yosys and share/yosys/xilinx/cells_xtra.v
#   FREQ_MHZ      target frequency, default 50
#   NPNR_SEED     nextpnr seed, default 2
#   NPNR_THREADS  nextpnr threads, default 4
#   NPNR_ROUTER   nextpnr router, default router2
#   NPNR_EXTRA    extra nextpnr flags
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
WORK="${TRADINGCORE_FPGA_WORK:-${TMPDIR:-/tmp}/tradingcore-fpga-ax7010}"
TOOLCHAIN="${OPENXC7_HOME:-$HOME/jtag-work/oxc7}"
OSS="${OSS_HOME:-$HOME/jtag-work/oss/oss-cad-suite}"
DEVICE="xc7z010clg400-1"
FREQ="${FREQ_MHZ:-50}"
SEED="${NPNR_SEED:-2}"
THREADS="${NPNR_THREADS:-4}"
ROUTER="${NPNR_ROUTER:-router2}"
TOP="tradingcore_top_jtag_x"

mkdir -p "$WORK/rtl" "$WORK/synth" "$WORK/build"
rm -f "$WORK/build/tc4.json" "$WORK/build/tc4_synth.v" "$WORK/build/tc4.fasm" \
      "$WORK/build/tc4.frames" "$WORK/build/tc4.bit" "$WORK/build/report.json" \
      "$WORK/build/synth.log" "$WORK/build/nextpnr.log"

cp "$HERE/rtl/tc_fixed_mul_ax7010_core.sv" "$WORK/rtl/"
cp "$HERE/rtl/tc_ofi_ax7010_core.sv" "$WORK/rtl/"
cp "$ROOT/asic/rtl/tc_microprice.sv" "$WORK/rtl/"
cp "$ROOT/asic/rtl/tc_risk_gate.sv" "$WORK/rtl/"
cp "$HERE/rtl/tc_scan_x.sv" "$WORK/rtl/"
cp "$HERE/rtl/tradingcore_top_jtag_x.sv" "$WORK/rtl/"
cp "$HERE/constraints/tradingcore_ax7010.xdc" "$WORK/synth/tradingcore.xdc"
cp "$HERE/synth.ys" "$WORK/synth/synth.ys"
if [ ! -f "$OSS/share/yosys/xilinx/cells_xtra.v" ]; then
  echo "ERROR: OSS CAD Suite cells_xtra.v not found under $OSS" >&2
  exit 2
fi
cp "$OSS/share/yosys/xilinx/cells_xtra.v" "$WORK/synth/cells_xtra.v"

cd "$WORK"
export PATH="$OSS/bin:$PATH"

echo "=== 1/4 synthesis (Yosys)"
yosys -l build/synth.log -p "script synth/synth.ys"

echo "=== 2/4 place & route (nextpnr-xilinx, seed $SEED, target ${FREQ} MHz)"
( cd "$TOOLCHAIN" && ./bin/nextpnr-xilinx \
    --json "$WORK/build/tc4.json" \
    --top "$TOP" \
    --device "$DEVICE" \
    -o "xdc=$WORK/synth/tradingcore.xdc" \
    -o "fasm=$WORK/build/tc4.fasm" \
    --report "$WORK/build/report.json" \
    --freq "$FREQ" --seed "$SEED" --threads "$THREADS" \
    --placer heap --router "$ROUTER" \
    ${NPNR_EXTRA:-} \
    > "$WORK/build/nextpnr.log" 2>&1 ) || {
      tail -60 "$WORK/build/nextpnr.log" >&2
      exit 1
    }
if grep -q "ERROR: Max frequency" "$WORK/build/nextpnr.log"; then
  echo "ERROR: timing not met (see $WORK/build/nextpnr.log)" >&2
  grep -E "Max frequency" "$WORK/build/nextpnr.log" >&2 || true
  exit 77
fi
grep -E "Max frequency" "$WORK/build/nextpnr.log" | tail -4

echo "=== 3/4 bitstream frames"
( cd "$TOOLCHAIN" && ./bin/fasm2frames --part "$DEVICE" \
    --db-root "$TOOLCHAIN/share/nextpnr/external/prjxray-db/zynq7" \
    "$WORK/build/tc4.fasm" > "$WORK/build/tc4.frames" )

echo "=== 4/4 bitstream"
( cd "$TOOLCHAIN" && ./bin/xc7frames2bit --part_name "$DEVICE" \
    --part_file "$TOOLCHAIN/share/nextpnr/external/prjxray-db/zynq7/$DEVICE/part.yaml" \
    --frm_file "$WORK/build/tc4.frames" \
    --output_file "$WORK/build/tc4.bit" )

ls -lh build/tc4.bit build/report.json build/synth.log build/nextpnr.log
sha256sum build/tc4.bit
