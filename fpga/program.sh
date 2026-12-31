#!/usr/bin/env bash
# Program the AX7010 PL bitstream into SRAM over JTAG (Digilent JTAG-HS2).
# Requires Docker image ofl:local with openFPGALoader and host USB access.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK="${TRADINGCORE_FPGA_WORK:-${TMPDIR:-/tmp}/tradingcore-fpga-ax7010}"
BIT="${1:-$WORK/build/tc4.bit}"
[ -f "$BIT" ] || { echo "ERROR: bitstream not found: $BIT" >&2; exit 2; }
BIT_DIR="$(cd "$(dirname "$BIT")" && pwd)"
BIT_NAME="$(basename "$BIT")"
docker run --rm --privileged -v /dev/bus/usb:/dev/bus/usb -v "$BIT_DIR":/work:ro ofl:local \
  sh -c "/opt/ofl/build/openFPGALoader -c digilent_hs2 -b zybo_z7_10 /work/$BIT_NAME </dev/null"
