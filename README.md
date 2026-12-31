# TradingCore

**Open hardware kernels for market data, microprice and pre-trade risk — RTL,
formal proofs, software spec, and a physically validated ALINX AX7010 FPGA
port.**

<p align="center"><strong>PRYZM · <a href="https://pryzm.at">pryzm.at</a> · <a href="https://github.com/pryzmatpl/tradingcore">github.com/pryzmatpl/tradingcore</a></strong></p>

## What is in this repository

| Path | Contents |
| --- | --- |
| `asic/rtl/` | Four synthesizable kernels (`tc_fixed_mul`, `tc_microprice`, `tc_ofi`, `tc_risk_gate`) and the four-kernel integration tile `tc_top.sv` |
| `fpga/` | AX7010 FPGA-specific cores, BSCANE2 JTAG top, constraints, formal/equivalence benches, build/program/test scripts, and physical hardware evidence |
| `asic/` | Top-level integration testbench, generic Yosys synthesis, OpenLane configuration templates (templates only — no claimed physical closure) |
| `spec/` | Microarchitecture, FPGA-lane and ASIC-lane specifications |
| `src/` | Machine-checkable spec, register map, risk codes and claim tiers (TypeScript) |
| `evidence/` | Canonical RTL simulation, randomized regression, formal and synthesis/lint logs; Z3 arithmetic proof artefacts |
| `tools/`, `tests/` | Public-boundary scan, evidence verifier and spec/evidence tests |

## What is physically proven — and what is not

**AX7010 physical FPGA validation: PASS (2026-12-31 UTC).** All four kernels
were programmed and exercised on a real **ALINX AX7010 (Zynq-7000
`xc7z010clg400-1`)** through a single BSCANE2 JTAG register top:

| Metric | Measured result |
| --- | --- |
| Hardware checks | **82 / 82 PASS, 0 failures** |
| Per-module coverage | fixed_mul 12/12, OFI 37/37, microprice 17/17, risk_gate 13/13, identity+clock 3/3 |
| Measured fabric clock | **50.0548 MHz** (100,396,570 cycles / 2.005733 s) |
| Routed timing at 50 MHz constraint | **52.96 MHz** achieved (post-placement 62.86 MHz) |
| Device utilization | 8,679/17,600 LUT (49%), 4,583/35,200 FF (13%), 531/4,400 CARRY4 (12%), 0 DSP, 0 BRAM |
| Bitstream | `fpga/evidence/bitstream/tc4.bit` (2,083,877 bytes), SHA-256 `a49ec23b1d1714c97a10084d869e11015350a987718e14eac4b3a6dff3043b80` |
| Raw wrapper latency | fixed_mul 65, OFI 1, microprice 194, risk_gate 65 cycles (RTL contract 64/1/193/64 + 1 synchronous observation edge for multicycle modules) |

Supporting proofs and simulations:

- Canonical RTL deterministic simulation: `RTL_SIM_PASS checks=63 failures=0`;
  randomized regression: `RTL_SIM_PASS checks=416 failures=0`; Verilator lint +
  Yosys synthesis pass.
- Bounded SBY/Bitwuzla formal jobs plus no-assumption transition proofs and
  Z3 full-width arithmetic lemmas (`evidence/formal/math-proofs.json`).
- FPGA-specific cores: no-assumption transition proofs `ax7010_tc_fixed_mul_step`
  and `ax7010_tc_ofi_step` PROVED; 9/9 Z3 transformation proofs PROVED;
  cycle-by-cycle equivalence simulation `AX7010_CORE_EQUIV_PASS
  checks=31489 failures=0`.
- Hardware vectors use independent Python arbitrary-precision expectations
  (signed extremes/rounding/overflow, OFI first-event/zeros/asymmetric/random/
  saturation, microprice all-max/zero-denominator/half-up/random, risk-gate
  accept + reject codes 1–7).

**Honest boundaries (do not skip this list):**

- **Kernel-scoped JTAG top**, not a full SoC/AXI/DMA/PCIe/Ethernet/PTP or
  dual-clock validation.
- **Power/thermal is NOT MEASURED** — no current probe, rail instrumentation or
  temperature chamber.
- **No sustained hardware throughput or long-duration soak measurement** —
  vectors are launched individually over JTAG; host JTAG overhead is not kernel
  latency/throughput.
- **Single board sample** — no PVT corners, aging or batch characterization.
- **No silicon / foundry sign-off** — the ASIC lane is pre-silicon RTL and
  generic synthesis only; no tapeout, mask set, padframe, package or foundry
  qualification is claimed. See `spec/tradingcore-asic-lane.md`.
- Other PRYZM target packages (ECP5/iCE40/PCIe) remain scoped to those
  packages and are not validated by this AX7010 run.

Detailed FPGA evidence and provenance: [`fpga/evidence/README.md`](fpga/evidence/README.md),
[`fpga/evidence/MANIFEST.json`](fpga/evidence/MANIFEST.json).

## Kernel contracts

| Kernel | Function | Latency / II |
| --- | --- | --- |
| `tc_ofi` | Streaming order-flow imbalance accumulator (Cont–Kukanov–Stoikov), signed 64-bit saturating | 1 / 1 |
| `tc_microprice` | `round_half_up((bidP*askQ + askP*bidQ) / (bidQ + askQ))`, exact 129-bit numerator + 129-bit divider, zero-denominator flag | 193 / 194 (1 / 1 zero denom) |
| `tc_risk_gate` | Pre-trade risk validation and reject codes 0–7 (kill/stale/invalid/qty/notional/position/exposure) | 64 / 65 |
| `tc_fixed_mul` | Signed 64-bit Q32.32 multiply, half-up rounding, saturation/overflow | 64 / 65 |

All kernels use synchronous active-low reset and valid/ready handshakes. The
canonical arithmetic contracts and reject-code priority are specified in
`spec/tradingcore-microarchitecture-spec.md` and pinned in
`src/tradingcore-spec.ts`.

## Quick verification

```bash
# Pure-Node checks: public-boundary scan, evidence hashes, spec helpers
npm install --no-audit --no-fund --no-package-lock
npm run boundary
npm run evidence
npm test
npm run typecheck

# RTL simulation / lint / synthesis in the pinned openlane2 Docker image
bash asic/sim.sh
bash asic/synth.sh

# FPGA host simulation + equivalence + Verilator lint
bash fpga/sim.sh

# AX7010 FPGA formal transition proofs (SBY + bitwuzla in pinned image)
TRADINGCORE_FORMAL_CPUSET=8-9 bash fpga/formal.sh
python3 fpga/math-proofs.py   # requires z3-solver

# Full openXC7 bitstream build + JTAG programming + hardware vectors
TRADINGCORE_FPGA_WORK=/tmp/tradingcore-fpga bash fpga/build.sh
TRADINGCORE_FPGA_WORK=/tmp/tradingcore-fpga bash fpga/run.sh
```

The FPGA hardware test needs the external toolchain, Docker image `ofl:local`
with openFPGALoader, a Digilent JTAG-HS2 cable and the JTAG scan master binary
configured with `TRADINGCORE_JTAG_TOOL` / `TRADINGCORE_JTAG_LIBDIR`; no board
bitstream or toolchain is redistributed here.

## Licence and third-party boundary

- Repository as a whole: **GPL-3.0** (`LICENSE`, `NOTICE`).
- `fpga/` subtree: **Apache-2.0** (`fpga/LICENSE`, `fpga/NOTICE`).
- Third-party EDA/PDK/tool boundary: `THIRD-PARTY-LICENSES.md`. No third-party
  EDA tool, PDK, bitstream database or silicon IP is redistributed in this
  repository.

Copyright 2026 PRIZM Piotr Słupski.
