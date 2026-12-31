# TradingCore — FPGA lane (`ALINX AX7010`)

**Status: physically programmed and validated on an ALINX AX7010
(`xc7z010clg400-1`) on 2026-12-31 UTC — 82/82 checks, 0 failures, measured
fabric clock 50.0548 MHz, routed timing 52.96 MHz at the 50 MHz constraint.**

Scope: the four TradingCore kernels (`tc_fixed_mul`, `tc_ofi`,
`tc_microprice`, `tc_risk_gate`) behind a BSCANE2 JTAG register top on one
board. This is not a PCIe/AXI/DMA/SoC validation, and power/thermal, sustained
throughput and long-duration hardware soak are **not measured**.

## What exists

- `fpga/rtl/tc_ofi_ax7010_core.sv` — exact signed 66/67-bit intermediate OFI
  core (same 1-cycle interface/outputs as canonical `tc_ofi`).
- `fpga/rtl/tc_fixed_mul_ax7010_core.sv` — folded-rounding-offset fixed
  multiplier core (same 64-cycle latency/65 II and bit-exact outputs as
  canonical `tc_fixed_mul`).
- `fpga/rtl/tc_scan_x.sv` — BSCANE2 chain-1 39-bit scan bridge with two-flop
  synchronizers for asynchronous TAP `CAPTURE`/`UPDATE` edge detection.
- `fpga/rtl/tradingcore_top_jtag_x.sv` — single JTAG-accessible top with
  indirect 32x32-bit argument mailbox, result/flags/cycle counter/latency
  registers, and all four kernels.
- `fpga/constraints/tradingcore_ax7010.xdc` — AX7010 pin/clock constraints
  (50 MHz on ball U18, reset N15, LEDs M14/M15).
- `fpga/formal/` — no-assumption SBY/Bitwuzla transition proofs for both FPGA
  cores; `fpga/math-proofs.py` — Z3 transformation proofs (9/9).
- `fpga/tb/` — host BSCAN testbench and cycle-by-cycle core-equivalence
  testbench; `fpga/sim.sh` runs both plus Verilator lint.
- `fpga/test.py` — hardware vector runner with independent Python
  arbitrary-precision expected values; `fpga/build.sh`, `program.sh`,
  `run.sh` — openXC7 build/program/test flow.
- `fpga/evidence/` — raw hardware captures, bitstream, SHA-256 manifest,
  synthesis/PnR reports, formal/simulation logs and measured results.

## Measured results

| Metric | Result |
| --- | --- |
| Physical hardware checks | **82 / 82 PASS, 0 failures** |
| Measured fabric clock | **50.054808 MHz** (100,396,570 cycles / 2.005733 s) |
| Routed Fmax at 50 MHz constraint | **52.96 MHz** (post-placement 62.86 MHz) |
| BSCANE2 DRCK Fmax | 499.25 MHz (PASS at 50 MHz) |
| Utilization | 8,679/17,600 LUT (49%), 4,583/35,200 FF (13%), 531/4,400 CARRY4 (12%), 0 DSP, 0 BRAM |
| Bitstream SHA-256 | `a49ec23b1d1714c97a10084d869e11015350a987718e14eac4b3a6dff3043b80` |
| Raw wrapper latency (cycles) | fixed_mul 65, OFI 1, microprice 194, risk_gate 65 |

Multicycle raw wrapper cycles include one synchronous controller observation
edge over the RTL contract cycles (64/1/193/64).

## Verification chain

- Host/JTAG top simulation: `TC_FPGA_SIM_PASS checks=7 failures=0`.
- AX7010 core equivalence vs canonical RTL: `AX7010_CORE_EQUIV_PASS
  checks=31489 failures=0` (216 fixed_mul operations, 761 OFI events with
  backpressure); Verilator lint passes.
- SBY/Bitwuzla no-assumption transition proofs: `ax7010_tc_fixed_mul_step`
  PROVED, `ax7010_tc_ofi_step` PROVED.
- Z3 math proofs: 9/9 PROVED (4 fixed_mul folded-rounding, 5 OFI narrow
  bounds/equivalence).
- Hardware vectors cover signed extremes/rounding/overflow, OFI first event,
  zeros, asymmetric/repeated/random/saturation, microprice all-max exact
  numerator/zero denominator/half-up/random, and risk-gate accept + reject
  codes 1–7.

## Hardware issues fixed during bring-up

1. Canonical 128-bit `tc_ofi` failed 50 MHz routed timing (46.55 MHz); the
   AX7010 core uses exact signed 66/67-bit intermediates.
2. The JTAG scan bridge dropped ~1/30 writes until asynchronous TAP
   `CAPTURE`/`UPDATE` signals were synchronized with two flops before edge
   detection.
3. `tc_fixed_mul` became the worst path; folding the rounding offset into the
   initial accumulator removed the post-multiply 128-bit negate+add chain.

## Honest boundaries

- No power/current/thermal measurement (power **NOT MEASURED**), no PVT corners
  or aging/batch characterization.
- No sustained throughput measurement or long-duration hardware soak; test
  vectors are launched individually over JTAG and host JTAG transfer time is
  not kernel latency/throughput.
- Single board sample; JTAG top only (no AXI/DMA/PCIe/SoC fabric integration).
- Bitstream provenance: archived bitstream was built from the same optimized
  RTL logic before the target-specific module rename; the committed scripts and
  repo-layout synthesis script are reproducible from this repository.
- Other PRYZM target packages (ECP5/iCE40/PCIe) remain scoped to those
  packages and are not validated by this AX7010 run.

## Reproduce

```bash
# Host/JTAG top sim + core equivalence + Verilator lint (Docker pinned image)
bash fpga/sim.sh

# SBY transition proofs (Docker pinned image)
TRADINGCORE_FORMAL_CPUSET=8-9 bash fpga/formal.sh

# Z3 proofs (requires z3-solver Python package)
python3 fpga/math-proofs.py

# Build on a host with OSS CAD Suite + openXC7 toolchain
TRADINGCORE_FPGA_WORK=/path/to/work bash fpga/build.sh

# Full build -> program -> hardware test on the FPGA host
TRADINGCORE_FPGA_WORK=/path/to/work bash fpga/run.sh

# Validate evidence and regenerate fpga/evidence/MANIFEST.json
python3 fpga/evidence-manifest.py
```
