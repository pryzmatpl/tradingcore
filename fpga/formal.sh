#!/usr/bin/env bash
# AX7010 FPGA-core full-width operational transition proofs (SBY + bitwuzla)
# in the pinned openlane2 image. No input/state assumptions.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EV="${TRADINGCORE_FPGA_EVIDENCE_DIR:-$HERE/evidence}/formal"
IMAGE="${TRADINGCORE_RTL_IMAGE:-ghcr.io/tinytapeout/openlane2:ihp-v3.0.0.dev23}"
JOBS="${TRADINGCORE_FPGA_FORMAL_JOBS:-ax7010_tc_fixed_mul_step ax7010_tc_ofi_step}"
mkdir -p "$EV"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/rtl"
cp "$HERE"/formal/ax7010_tc_*_formal.sv "$WORK/"
cp "$HERE"/formal/ax7010_tc_*.sby "$WORK/"
cp "$HERE/rtl/tc_fixed_mul_ax7010_core.sv" "$WORK/rtl/"
cp "$HERE/rtl/tc_ofi_ax7010_core.sv" "$WORK/rtl/"
chmod -R a+rX "$WORK"
CPUSET_ARGS=()
if [ -n "${TRADINGCORE_FORMAL_CPUSET:-}" ]; then
  CPUSET_ARGS=(--cpuset-cpus "$TRADINGCORE_FORMAL_CPUSET")
fi
docker run --rm --memory 4g --memory-swap 4g --cpus 2 "${CPUSET_ARGS[@]}" \
  --user "$(id -u):$(id -g)" -e HOME=/tmp \
  -v "$WORK:/work" -w /work --entrypoint bash "$IMAGE" -c "
set -euo pipefail
BZ_DIR=\$(find /nix/store -maxdepth 1 -type d -name '*-bitwuzla-*' | head -1)/bin
export PATH=\"\$BZ_DIR:\$PATH\"
for job in $JOBS; do
  echo \"=== FORMAL \$job ===\"
  sby -f \"\$job.sby\"
  echo \"FORMAL_PROVED \$job\"
done
" 2>&1 | tee "$EV/ax7010-formal.log"
