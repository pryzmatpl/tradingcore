#!/usr/bin/env bash
# Full hardware validation run on the FPGA host: build -> program -> test.
# Captures raw logs/results into fpga/evidence/ (or TRADINGCORE_FPGA_EVIDENCE_DIR).
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK="${TRADINGCORE_FPGA_WORK:-${TMPDIR:-/tmp}/tradingcore-fpga-ax7010}"
EV="${TRADINGCORE_FPGA_EVIDENCE_DIR:-$HERE/evidence}"
mkdir -p "$WORK/run" "$EV/logs"
rm -f "$WORK/run/rc" "$WORK/run/status"
echo "START $(date -u +%FT%TZ)" > "$WORK/run/status"
rc=0
TRADINGCORE_FPGA_WORK="$WORK" bash "$HERE/build.sh" > "$WORK/run/build.log" 2>&1 || rc=$?
if [ "$rc" -eq 0 ]; then
  TRADINGCORE_FPGA_WORK="$WORK" bash "$HERE/program.sh" > "$WORK/run/program.log" 2>&1 || rc=$?
fi
if [ "$rc" -eq 0 ]; then
  TRADINGCORE_FPGA_RESULTS="$WORK/results.json" python3 "$HERE/test.py" > "$WORK/run/test.log" 2>&1 || rc=$?
fi
echo "$rc" > "$WORK/run/rc"
echo "DONE rc=$rc $(date -u +%FT%TZ)" >> "$WORK/run/status"
cp -f "$WORK/run/build.log" "$EV/logs/build.log" 2>/dev/null || true
cp -f "$WORK/run/program.log" "$EV/logs/program.log" 2>/dev/null || true
cp -f "$WORK/run/test.log" "$EV/logs/test.log" 2>/dev/null || true
cp -f "$WORK/build/synth.log" "$EV/logs/synth.log" 2>/dev/null || true
cp -f "$WORK/build/nextpnr.log" "$EV/logs/nextpnr.log" 2>/dev/null || true
cp -f "$WORK/build/report.json" "$EV/logs/report.json" 2>/dev/null || true
cp -f "$WORK/results.json" "$EV/results.json" 2>/dev/null || true
cp -f "$WORK/run/status" "$EV/logs/run-status.txt" 2>/dev/null || true
if [ -f "$WORK/build/tc4.bit" ]; then
  mkdir -p "$EV/bitstream"
  cp -f "$WORK/build/tc4.bit" "$EV/bitstream/tc4.bit"
  ( cd "$EV/bitstream" && sha256sum tc4.bit > SHA256SUMS )
fi
echo "RUN rc=$rc work=$WORK evidence=$EV"
exit "$rc"
