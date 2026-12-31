# TradingCore FPGA lane — ALINX AX7010

Physical status: **PASS** on ALINX AX7010 (`xc7z010clg400-1`) — 82/82 hardware
checks, 0 failures, measured fabric clock 50.0548 MHz, routed timing 52.96 MHz
at the 50 MHz constraint. Full report, raw captures and limits are in
[`evidence/README.md`](evidence/README.md) and
[`evidence/MANIFEST.json`](evidence/MANIFEST.json).

## Layout

```
fpga/
  rtl/            AX7010 cores, JTAG scan bridge and top
  constraints/    AX7010 XDC (50 MHz U18, reset N15, LEDs M14/M15)
  formal/         SBY/Bitwuzla no-assumption transition proofs
  tb/             host BSCAN and core-equivalence testbenches
  evidence/       physical hardware + simulation/formal evidence
  sim.sh          host sim + equivalence + Verilator lint
  formal.sh       SBY proofs
  math-proofs.py  Z3 arithmetic transformation proofs
  build.sh        Yosys + nextpnr-xilinx + prjxray bitstream build
  program.sh      openFPGALoader JTAG programming
  test.py         AX7010 hardware vector runner
  run.sh          build -> program -> hardware test
  synth.ys        Yosys synthesis script (staged layout)
```

## Reproduce

```bash
bash fpga/sim.sh
TRADINGCORE_FORMAL_CPUSET=8-9 bash fpga/formal.sh
python3 fpga/math-proofs.py
TRADINGCORE_FPGA_WORK=/tmp/tradingcore-fpga bash fpga/build.sh
TRADINGCORE_FPGA_WORK=/tmp/tradingcore-fpga bash fpga/run.sh
```

Tools needed for the bitstream/hardware path: OSS CAD Suite (Yosys 0.71),
openXC7 (`nextpnr-xilinx`, `fasm2frames`, `xc7frames2bit`), Docker image
`ofl:local` with openFPGALoader and USB access, Digilent JTAG-HS2 cable, and
the JTAG scan master configured via `TRADINGCORE_JTAG_TOOL` /
`TRADINGCORE_JTAG_LIBDIR`. Host-side simulation/formal proofs use the pinned
`ghcr.io/tinytapeout/openlane2:ihp-v3.0.0.dev23` Docker image.

Licence: `fpga/` is Apache-2.0 (see `LICENSE`, `NOTICE`); the repository as a
whole is GPL-3.0.
