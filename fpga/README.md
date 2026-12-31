# The FPGA front — the TradingCore kernels, on a real board

TradingCore is four fixed-point kernels for market-data and risk arithmetic.
Before this week they existed as RTL, simulation vectors, formal proofs and
pre-silicon OpenLane evidence. This directory puts all four kernels on a real
**ALINX AX7010 (Zynq-7000 `xc7z010clg400-1`)**, loaded over JTAG, and checks
bit-exact results against independent Python arbitrary-precision expectations.

**Result: 82 / 82 checks passed, 0 failures, measured fabric clock 50.0548 MHz,
routed timing 52.96 MHz at the 50 MHz constraint.** Bitstream
`evidence/bitstream/tc4.bit` (2,083,877 bytes), SHA-256
`a49ec23b1d1714c97a10084d869e11015350a987718e14eac4b3a6dff3043b80`.

**What this does and does not prove is stated up front, because the difference
matters.** An AX7010 is 28 nm Xilinx FPGA fabric; the TradingCore ASIC lane is
130 nm IHP standard-cell RTL and synthesis. Running on the board proves the
**logic** is right on real silicon and gives real timing/resource numbers on
this part. It proves nothing about the ASIC lane's area, power or foundry
sign-off — and power on the board itself is **NOT MEASURED**.

---

## The RTL is the repository's RTL

`fpga/build.sh` stages this repository's own sources into the build work
directory — there is no separate hidden copy of the kernels:

- `src/tc_microprice.sv` and `src/tc_risk_gate.sv` are used **verbatim** from
  `src/`.
- `src/tc_ofi.sv` and `src/tc_fixed_mul.sv` are the canonical contracts, but
  their 128-bit OFI path and post-multiply fixed-multiply chain did not close
  50 MHz on this fabric. The AX7010 implementations live in `fpga/rtl/`
  (`tc_ofi_ax7010_core.sv`, `tc_fixed_mul_ax7010_core.sv`) and are proved
  bit-exact against the canonical contracts by no-assumption SBY transition
  proofs, Z3 lemmas and a 31,489-check cycle-by-cycle equivalence simulation.
  They are not a re-implementation of the arithmetic.

What `fpga/` owns is the board around the kernels:

| file | what it is |
| --- | --- |
| `rtl/tradingcore_top_jtag_x.sv` | JTAG register top: 32-word argument mailbox, result/flags/cycle/latency registers, all four kernels |
| `rtl/tc_scan_x.sv` | BSCANE2 chain-1 39-bit scan bridge with two-flop synchronizers for TAP `CAPTURE`/`UPDATE` |
| `rtl/tc_ofi_ax7010_core.sv` | exact signed 66/67-bit intermediate OFI core (same 1-cycle interface) |
| `rtl/tc_fixed_mul_ax7010_core.sv` | folded-rounding-offset fixed multiplier core (same 64-cycle latency / 65 II) |
| `constraints/tradingcore_ax7010.xdc` | 50 MHz oscillator on U18, reset N15, status LEDs M14/M15 |
| `formal/` | no-assumption transition proofs for both FPGA cores |
| `tb/` | host BSCAN testbench and core-equivalence testbench |
| `test.py` | hardware vector runner with independent Python expectations |
| `evidence/` | raw logs, results, bitstream, manifest, simulation/formal evidence |

---

## The flow

```
yosys          -> build/tc4.json       the netlist
nextpnr-xilinx -> build/tc4.fasm      place & route, + build/report.json
fasm2frames    -> build/tc4.frames    configuration frames
xc7frames2bit  -> build/tc4.bit       bitstream
```

```bash
TRADINGCORE_FPGA_WORK=/tmp/tradingcore-fpga bash fpga/build.sh   # openXC7 toolchain
TRADINGCORE_FPGA_WORK=/tmp/tradingcore-fpga bash fpga/run.sh     # build + program + 82 vectors
```

The final build used Yosys 0.71+220, nextpnr-xilinx (openXC7 version 15176c33)
with `--freq 50 --seed 2 --threads 4 --placer heap --router router2`, and the
prjxray zynq7 database. All settings are overridable: `OPENXC7_HOME`,
`OSS_HOME`, `FREQ_MHZ`, `NPNR_SEED`, `NPNR_THREADS`, `NPNR_ROUTER`,
`NPNR_EXTRA`.

The board was confirmed over JTAG before any hardware test:

```
index 0: idcode 0x4ba00477   ARM cortex A9
index 1: idcode 0x3722093    xilinx zynq xc7z010
```

The cable is a Digilent JTAG-HS2 on an FT232H. The bitstream goes into the
PL's **volatile** SRAM configuration (`Load SRAM: 100.00%`, `Done`,
`isc_done 1 isc_ena 0 init 1 done 1`), so it must be reloaded after every power
cycle; a Zynq-7000 QSPI flash is not writable from the JTAG side.

---

## The measurements that shaped the flow

These are the choices that were measured, not defaulted:

| choice / change | what was measured |
| --- | --- |
| canonical 128-bit `tc_ofi` | routed at **46.55 MHz** against a 50 MHz constraint — failed bring-up. Replaced by exact signed 66/67-bit FPGA core (proved bit-exact). |
| canonical `tc_fixed_mul` | became the worst path after OFI narrowed; old build routed at 50.33 MHz. Folding the rounding offset into the initial accumulator removed the 128-bit negate+add chain and lifted routed timing to **52.96 MHz**. |
| BSCANE2 scan bridge | dropped about **1 in 30** argument writes at 50 MHz because asynchronous TAP `CAPTURE`/`UPDATE` edges were sampled directly. Two-flop synchronizers before edge detection fixed all writes. |
| placer / router / threads / seed | `--placer heap --router router2 --threads 4 --seed 2` used for the final build; all overridable so they can be re-measured. |

The order matters: the first complete hardware run with the narrow OFI core
and the old multiplier already passed 82/82 at 50.33 MHz routed timing; the
folded rounding offset then moved the critical path back to OFI and improved
the routed result to 52.96 MHz.

Design size on `xc7z010clg400-1`, measured by nextpnr:

```
SLICE_LUTX:    8679/ 17600    49%
SLICE_FFX:     4583/ 35200    13%
CARRY4:         531/  4400    12%
DSP48E1:          0/    80     0%
RAMB18E1:         0/   120     0%
```

---

## The clock, stated honestly

The board's oscillator is **50 MHz** (20 ns constraint on `clk`, ball U18).
The measured on-chip cycle counter over a 2.005733 s wall-clock window read
**100,396,570 cycles = 50.0548 MHz** — the oscillator, not nextpnr's timing
estimate.

nextpnr's routed estimate is **52.96 MHz** on the single fabric clock domain
(post-placement 62.86 MHz), with BSCANE2 DRCK at 499.25 MHz. The clock domain
is auto-named `u_fixed_mul.clk` by nextpnr; the critical path belongs to the
narrow OFI arithmetic. Cross-domain max delays are 9.23 ns fabric→BSCAN and
2.88 ns BSCAN→fabric.

These are different numbers for different questions: 50 MHz is the clock the
board actually sits on; 52.96 MHz is the fastest that clock domain could run
after this route. Do not quote Fmax as the running clock.

---

## What the board test runs

`test.py` launches each job over the 39-bit JTAG scan frame (4-bit register
address + 32-bit data) and checks the returned value against an independent
Python arbitrary-precision model:

| Group | Checks | Coverage |
| --- | ---: | --- |
| identity + clock | 3 | ID `0x54434734`, version `0x00040000`, cycle counter vs wall clock |
| `tc_fixed_mul` | 12 | zero, signed extremes, rounding, saturation/overflow, random |
| `tc_ofi` | 37 | first-event zero delta, zeros, asymmetric, repeated, random, all-max saturation |
| `tc_microprice` | 17 | all-max exact numerator, zero denominator + flag, half-up rounding, random |
| `tc_risk_gate` | 13 | accept path + reject codes 1–7 precedence |

Raw wrapper latency cycles, counted from launch to the controller's synchronous
capture of `out_valid`:

| module | RTL contract | measured wrapper |
| --- | ---: | ---: |
| `tc_fixed_mul` | 64 | 65 |
| `tc_ofi` | 1 | 1 |
| `tc_microprice` | 193 | 194 |
| `tc_risk_gate` | 64 | 65 |

The multicycle wrapper counts include one synchronous observation edge over
the RTL contract cycles. JTAG host time is not included in these numbers.

The full raw record is in [`evidence/README.md`](evidence/README.md) and
[`evidence/MANIFEST.json`](evidence/MANIFEST.json); the narrative write-up is
[`../docs/BLOG.md`](../docs/BLOG.md).

---

## What this does not prove

- **Power and thermal are NOT MEASURED** — no current probe, rail
  instrumentation or temperature chamber.
- **No sustained throughput or long-duration hardware soak** — vectors are
  launched individually over JTAG; host JTAG time is not kernel latency or
  throughput. Initiation intervals are established by RTL simulation and
  formal contracts.
- **One board sample** — no PVT corners, aging or batch yield characterization.
- **Kernel-scoped JTAG top** — not a full SoC/AXI/DMA/PCIe/Ethernet/PTP or
  dual-clock validation. Other PRYZM targets (ECP5/iCE40/PCIe) are separate.
- **Not the ASIC die** — no statement about the ASIC lane's timing, area,
  power or foundry DRC; the ASIC lane is pre-silicon RTL/synthesis only.
- **Bitstream provenance** — the archived bitstream was built from the same
  optimized RTL logic before the target-specific module rename; the committed
  scripts and repo-layout synthesis script are reproducible here.

## Profile of the hardware test

```bash
# Simulate the JTAG top + compare FPGA cores cycle-by-cycle vs canonical RTL
bash fpga/sim.sh

# Prove the FPGA cores (SBY + bitwuzla, pinned openlane2 image)
TRADINGCORE_FORMAL_CPUSET=8-9 bash fpga/formal.sh

# Z3 arithmetic transformation proofs (needs z3-solver)
python3 fpga/math-proofs.py

# Re-verify pinned evidence hashes and results (no board needed)
npm run evidence
```
