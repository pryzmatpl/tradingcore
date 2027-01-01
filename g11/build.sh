#!/usr/bin/env bash
# Reproducible G11 TradingCore AX7010 build (ALINX AX7010, xc7z010clg400-1).
# Stages the public tree's G11 RTL/constraints into TRADINGCORE_G11_WORK and
# builds build/tc11.bit with Yosys + nextpnr-xilinx + prjxray.
# Requires OPENXC7_HOME and OSS_HOME to point at the openXC7 toolchain and
# OSS CAD Suite installs. No private host path is baked in.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="${TRADINGCORE_G11_WORK:-/tmp/tradingcore-g11}"
TOOLCHAIN="${OPENXC7_HOME:?set OPENXC7_HOME to the openXC7 toolchain root}"
OSS="${OSS_HOME:?set OSS_HOME to the OSS CAD Suite root}"
DEVICE="xc7z010clg400-1"
FREQ="${FREQ_MHZ:-50}"
SEED="${NPNR_SEED:-2}"
THREADS="${NPNR_THREADS:-16}"
PLACER="${NPNR_PLACER:-heap}"
ROUTER="${NPNR_ROUTER:-router2}"
TOP="tc11_top"
OUTBIT="${G11_BIT_NAME:-tc11.bit}"

mkdir -p "$WORK/rtl" "$WORK/synth" "$WORK/build"
rm -f "$WORK/build/${OUTBIT%.bit}.json" "$WORK/build/${OUTBIT%.bit}_synth.v" \
      "$WORK/build/${OUTBIT%.bit}.fasm" "$WORK/build/${OUTBIT%.bit}.frames" \
      "$WORK/build/$OUTBIT" "$WORK/build/report.json" "$WORK/build/synth.log" \
      "$WORK/build/nextpnr.log" "$WORK/build/source-hashes.txt"

cp "$ROOT/fpga/rtl/tc_ofi_ax7010_core.sv" "$WORK/rtl/"
cp "$ROOT/g11/rtl/tc_sync_fifo.sv" "$WORK/rtl/"
cp "$ROOT/g11/rtl/tc11_exposure_fast.sv" "$WORK/rtl/"
cp "$ROOT/g11/rtl/tc11_microprice_fast.sv" "$WORK/rtl/"
cp "$ROOT/g11/rtl/tc11_fixed_mul_dsp.sv" "$WORK/rtl/"
cp "$ROOT/g11/rtl/tc11_risk_gate_fast2.sv" "$WORK/rtl/"
cp "$ROOT/g11/rtl/tc11_dma_axi3_master.sv" "$WORK/rtl/"
cp "$ROOT/g11/rtl/tc11_core.sv" "$WORK/rtl/"
cp "$ROOT/g11/rtl/tc11_top.sv" "$WORK/rtl/"
cp "$ROOT/g11/rtl/tc11_regs.svh" "$WORK/rtl/"
cp "$ROOT/g11/constraints/tc11_ax7010.xdc" "$WORK/synth/tradingcore_g11.xdc"
cp "$ROOT/g11/synth.ys" "$WORK/synth/synth.ys"
if [ ! -f "$OSS/share/yosys/xilinx/cells_xtra.v" ]; then
  echo "ERROR: OSS CAD Suite cells_xtra.v not found under $OSS" >&2
  exit 2
fi
cp "$OSS/share/yosys/xilinx/cells_xtra.v" "$WORK/synth/cells_xtra.v"

( cd "$WORK" && sha256sum rtl/* synth/synth.ys synth/tradingcore_g11.xdc > build/source-hashes.txt )

cd "$WORK"
export PATH="$OSS/bin:$PATH"
{
  echo "host=$(uname -a)"
  echo "yosys=$("$OSS/bin/yosys" -V 2>/dev/null | head -2 | tr '\n' ' ')"
  echo "nextpnr=$("$TOOLCHAIN/bin/nextpnr-xilinx" --version 2>&1 | head -2 | tr '\n' ' ')"
  echo "device=$DEVICE top=$TOP freq_mhz=$FREQ seed=$SEED threads=$THREADS placer=$PLACER router=$ROUTER"
  echo "date_utc=$(date -u +%FT%TZ)"
} > build/tool-versions.txt

echo "=== 1/4 synthesis (Yosys)"
yosys -l build/synth.log -p "script synth/synth.ys"

echo "=== 2/4 place & route (nextpnr-xilinx, placer $PLACER, seed $SEED, target ${FREQ} MHz)"
PLACER_EXTRA=()
if [ "$PLACER" = "heap" ]; then
  PLACER_EXTRA=(--placer-heap-congestion-spread)
fi
( cd "$TOOLCHAIN" && ./bin/nextpnr-xilinx \
    --json "$WORK/build/${OUTBIT%.bit}.json" \
    --top "$TOP" \
    --device "$DEVICE" \
    -o "xdc=$WORK/synth/tradingcore_g11.xdc" \
    -o "fasm=$WORK/build/${OUTBIT%.bit}.fasm" \
    --report "$WORK/build/report.json" \
    --freq "$FREQ" --seed "$SEED" --threads "$THREADS" \
    --placer "$PLACER" "${PLACER_EXTRA[@]}" \
    --router "$ROUTER" --router2-cong-mult 0.1 \
    --router2-bb-budget --router2-bb-expand-max 3 \
    > "$WORK/build/nextpnr.log" 2>&1 ) || {
      tail -100 "$WORK/build/nextpnr.log" >&2
      exit 1
    }
if grep -q "ERROR: Max frequency" "$WORK/build/nextpnr.log"; then
  echo "WARNING: timing constraint not met (see $WORK/build/nextpnr.log)" >&2
fi

echo "=== 3/4 bitstream frames"
( cd "$TOOLCHAIN" && ./bin/fasm2frames --part "$DEVICE" \
    --db-root "$TOOLCHAIN/share/nextpnr/external/prjxray-db/zynq7" \
    "$WORK/build/${OUTBIT%.bit}.fasm" > "$WORK/build/${OUTBIT%.bit}.frames" )

echo "=== 4/4 bitstream"
( cd "$TOOLCHAIN" && ./bin/xc7frames2bit --part_name "$DEVICE" \
    --part_file "$TOOLCHAIN/share/nextpnr/external/prjxray-db/zynq7/$DEVICE/part.yaml" \
    --frm_file "$WORK/build/${OUTBIT%.bit}.frames" \
    --output_file "$WORK/build/$OUTBIT" )

ls -lh "build/$OUTBIT" build/report.json build/synth.log build/nextpnr.log
sha256sum "build/$OUTBIT" | tee "build/$OUTBIT.sha256"
