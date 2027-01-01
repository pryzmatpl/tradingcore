# TradingCore

Four open hardware kernels for market-data processing and pre-trade risk —
canonical RTL, machine-checkable specifications, formal and simulation
evidence, and a port that runs on a real **ALINX AX7010** FPGA.

**The claim is simple: exact fixed-point arithmetic for the full 64-bit input
domain, and a board result with the numbers and artefacts to back it up.**

The release has two FPGA chapters, kept separate: the four-kernel JTAG
validation on AX7010 (**82 / 82 PASS**, kernel-scoped) and the later G11
PS-to-PL streaming architecture whose first physical RF2 run is
**`PHYSICAL_PARTIAL`** — exact PL+DMA functional outputs on the tested streams,
with the full risk corpus, isolated 32/33 physical timing, ARM CPU and complete
PS-to-PL performance still **`NOT_MEASURED`**.

TradingCore is not a trading strategy, not a live order router and not a
taped-out ASIC. It is the arithmetic and control layer that a trading system
puts in front of an order: order-flow imbalance, microprice, pre-trade risk
gates and a signed Q32.32 multiplier. This repository contains the four
kernels, the four-kernel integration tile, the FPGA validation top, the
verification chain and the evidence.

## The kernels

| Kernel | What it computes | Latency / initiation interval |
| --- | --- | --- |
| `tc_ofi` | Streaming order-flow imbalance accumulator (Cont–Kukanov–Stoikov), signed 64-bit saturating | 1 / 1 cycle |
| `tc_microprice` | `round_half_up((bidP·askQ + askP·bidQ) / (bidQ + askQ))`, exact 129-bit numerator, zero-denominator flag | 193 / 194 cycles (1 / 1 for zero denominator) |
| `tc_risk_gate` | Pre-trade validation and reject codes 0–7 (kill switch, stale feed, invalid input, qty, notional, position, exposure) | 64 / 65 cycles |
| `tc_fixed_mul` | Signed 64-bit Q32.32 multiply, half-up rounding, saturation/overflow flag | 64 / 65 cycles |

All four use synchronous active-low reset and valid/ready handshakes. The
canonical RTL lives in `src/`:

```
src/tc_ofi.sv
src/tc_microprice.sv
src/tc_risk_gate.sv
src/tc_fixed_mul.sv
src/tc_top.sv          four-kernel integration tile (independent valid/ready channels)
```

The contracts, fixed-point scales, reject-code priority and top-level ports
are pinned in `docs/ARCHITECTURE.md` and in the machine-checkable
`tools/spec/` TypeScript modules.

## Where it stands now

### Physical FPGA validation — PASS

All four kernels were programmed and tested on a real **ALINX AX7010
(Zynq-7000 `xc7z010clg400-1`)** through a single BSCANE2 JTAG register top on
2026-12-31 UTC. Measured from the release tree and raw captures in
`fpga/evidence/`:

| Check | Measured | Acceptance |
| --- | --- | --- |
| **Physical hardware checks** | **82 / 82 PASS, 0 failures** | 0 failures ✅ |
| `tc_fixed_mul` | **12 / 12** | all vectors ✅ |
| `tc_ofi` | **37 / 37** | all vectors ✅ |
| `tc_microprice` | **17 / 17** | all vectors ✅ |
| `tc_risk_gate` | **13 / 13** | all vectors ✅ |
| Identity + clock counter | **3 / 3** | ID `0x54434734`, version `0x00040000` ✅ |
| **Measured fabric clock** | **50.0548 MHz** (100,396,570 cycles / 2.005733 s) | 50 MHz board oscillator ✅ |
| **Routed timing at 50 MHz constraint** | **52.96 MHz** achieved (post-placement 62.86 MHz) | ≥ 50 MHz ✅ |
| BSCANE2 DRCK timing | **499.25 MHz** | ≥ 50 MHz ✅ |
| SLICE_LUTX | **8,679 / 17,600 (49%)** | — |
| SLICE_FFX | **4,583 / 35,200 (13%)** | — |
| CARRY4 | **531 / 4,400 (12%)** | — |
| DSP48E1 / RAMB18E1 | **0 / 80, 0 / 120** | — |
| **Bitstream** | `fpga/evidence/bitstream/tc4.bit`, 2,083,877 bytes, SHA-256 `a49ec23b1d1714c97a10084d869e11015350a987718e14eac4b3a6dff3043b80` | pinned by hash ✅ |

Board detected over JTAG: ARM DAP `0x4ba00477` and PL `0x3722093`; programmed
with `openFPGALoader` on a Digilent JTAG-HS2 (`isc_done 1 isc_ena 0 init 1
done 1`). The test runner (`fpga/test.py`) recomputes every expected result
independently in Python arbitrary precision — no TypeScript import, no RTL
import.

The raw captures, logs, formal/simulation logs, bitstream and hash manifest
are in [`fpga/evidence/README.md`](fpga/evidence/README.md) and
[`fpga/evidence/MANIFEST.json`](fpga/evidence/MANIFEST.json).

![ALINX AX7010 board: annotated top view showing the Zynq-7000 XC7Z010, USB UART, USB host/slave, Gigabit Ethernet, HDMI, JTAG, 512 DDR3 and 40-pin expansion ports](docs/img/ax7010-board.jpg)

*Board photo: [ALINX AX7010 official board image](https://www.en.alinx.com/public/upload/image/20241128/AX7010-9.jpg) — product page: [en.alinx.com AX7010](https://www.en.alinx.com/Product/SoC-development-Boards/Zynq-7000-SoC/AX7010.html).*

### G11 PS-to-PL streaming and 32-cycle risk gate — `PHYSICAL_PARTIAL`

G11 moves TradingCore from the kernel-scoped JTAG top to a Zynq PS-to-PL
streaming design: AXI4-Lite control on MAXIGP0, an AXI3 HP0 DMA master with
8-beat 64-bit bursts, an 8 × 64-bit packet engine with Mode A and Mode B flows,
and safety gating (sticky e-stop, watchdog, stale feed, disabled engines).
`g11/rtl/tc11_risk_gate_fast2.sv` implements an exact 32-cycle latency /
33-cycle initiation-interval risk gate that time-multiplexes one 16-DSP 64×64
multiplier with the Mode B exposure unit (48 DSP total).

| G11-RF2 check | Measured | Boundary |
| --- | --- | --- |
| Candidate `rf2_shared48` seed 2 routed | **16,219 / 17,600 LUT (92.15%)**, 6,657 FF, 1,038 CARRY4, **48 / 80 DSP**, 0 BRAM, **50.8311 MHz**, 19.673 ns min period, **+0.327 ns** slack @ 50 MHz | routed static timing only |
| Exact image programmed | SHA-256 `26fc44c4d55ebaa9d39e680b6d8b76d00567c93e7d0591cf975c49e8790b5089`, 2,083,887 bytes; `openFPGALoader` exit 0, `isc_done=1 isc_ena=0 init=1 done=1` | programmed, not a full pass |
| Firmware + GP0 | matching `tc11_fw.bin` started; mailbox ID `0x54433131`, version `0x000b0000`, caps `0x000007ff`; GP0 ID/version read and register write/read passed | firmware `cmd=1` overall status 1; safety sub-fields `estop_ok=1`, `dma_abort_ok=1`, `reset_ok=1` |
| Mode A mixed 4,096 packets | **99,092 PL cycles** = 24.19 cycles/pkt = 1.982 ms = **2.067M packets/s** at 50 MHz nominal; full 262,144-byte output exact vs Python reference (contains 1,024 risk packets) | PL+DMA kernel path, JTAG outside cycle window; not PS end-to-end |
| Mode A mixed 67 packets | 1,720 PL cycles; output exact vs Python reference | same boundary |
| Mode B shared stress, 60 events | **42 accepted, 6 rejected**, 48 risk checks, 0 errors, **9,418 PL cycles** = 188.36 µs = 318.5k events/s at 50 MHz nominal; output exact vs Python reference | shared risk/exposure multiplier path |
| DMA size sweep | 8 / 128 / 4096 / 32768 beats: done, read=written, error_count=0 | transfer-level check |
| NOT_MEASURED | full 50,000-vector physical risk corpus; isolated physical 32-cycle latency / 33-cycle II; extended safety matrix; 10M physical operations; complete PS-to-PL end-to-end timing; ARM Cortex-A9 benchmark; actual board clock; power/thermal | **`PHYSICAL_PARTIAL`**; board needs manual KEY1 / 5 V power cycle after validation-firmware load wedged PS/debug state |

Full G11 evidence, reports, structured results and raw logs are in
[`evidence/g11/`](evidence/g11/README.md) and
[`g11/README.md`](g11/README.md). No FPGA acceleration over CPU or ARM is
claimed; the ARM reference is `NOT_MEASURED`.

### Formal and simulation — PASS

| Layer | Result | Evidence |
| --- | --- | --- |
| Deterministic RTL simulation (4 kernels) | `RTL_SIM_PASS checks=63 failures=0` | `evidence/rtl/rtl-iverilog-sim.log` |
| Randomized RTL regression | `RTL_SIM_PASS checks=416 failures=0` | `evidence/rtl/rtl-random-iverilog-sim.log` |
| Bounded formal jobs + no-assumption step proofs | All jobs PASS; `g4_tc_*_step` PROVED | `evidence/rtl/rtl-formal.log` |
| Z3 full-width arithmetic lemmas | proved | `evidence/formal/math-proofs.json` |
| Verilator lint + Yosys synthesis | PASS | `evidence/rtl/rtl-verilator-lint.log`, `evidence/rtl/rtl-yosys-synth.log` |
| AX7010 FPGA core transition proofs | `ax7010_tc_fixed_mul_step`, `ax7010_tc_ofi_step` PROVED | `fpga/evidence/formal/ax7010-formal.log` |
| AX7010 Z3 transformation proofs | **9 / 9 PROVED** (4 fixed_mul, 5 OFI) | `fpga/evidence/formal/math-proofs.json` |
| Host BSCAN simulation | `TC_FPGA_SIM_PASS checks=7 failures=0` | `fpga/evidence/sim/ax7010-sim.log` |
| FPGA core vs canonical equivalence simulation | `AX7010_CORE_EQUIV_PASS checks=31489 failures=0` (216 fixed_mul ops, 761 OFI events) | `fpga/evidence/sim/ax7010-sim.log` |

### Pre-silicon ASIC lane — block GDSII included (IHP SG13G2)

| Check | Measured | Boundary |
| --- | --- | --- |
| `tc_top` integration simulation | `TB_TOP PASS checks=15 failures=0` | `asic/evidence/tb-top.log` |
| Generic Yosys synthesis of `tc_top` | 23,745 generic cells, 204 MB peak | `asic/evidence/synth-top.log` |
| Block-level GDSII (4 blocks) | `asic/gds/tc_*.gds` — 4.6 + 4.8 + 9.8 + 17.1 MB, SHA-256 pinned | **pre-silicon block layouts**, not a top-level die |
| Block-level physical checks | 0 Magic/KLayout DRC, 0 LVS, 0 antenna, 0 XOR; setup slack +0.93 / +2.85 / +5.90 / +6.31 ns @ 50 MHz | `asic/gds/MANIFEST.json`; open IHP SG13G2 PDK, **not foundry sign-off** |
| OpenLane configuration templates | included in `asic/openlane/` | IHP SG13G2 templates; no SKY130 run |
| Top-level routed die / padframe / package | **absent** | no top-level GDS/DEF/package in this repository |
| Foundry sign-off / silicon | **absent** | no tapeout, no mask set, no foundry-qualified PDK |

![TradingCore block GDSII layouts on IHP SG13G2](docs/img/asic-gds-layouts.jpg)

*Block-level GDSII layouts of `tc_fixed_mul`, `tc_ofi`, `tc_microprice` and
`tc_risk_gate` rendered with KLayout from `asic/gds/` — pre-silicon IHP
SG13G2 blocks, not a full chip and not SKY130.*

![Detail of the tc_ofi GDSII layout](docs/img/asic-gds-tc_ofi-detail.jpg)

*`tc_ofi` GDSII detail: standard-cell rows, power straps and routing from the
shipped block layout.*

The GDSII files and per-block hashes/provenance are in
[`asic/gds/`](asic/gds/README.md) and
[`asic/gds/MANIFEST.json`](asic/gds/MANIFEST.json). The ASIC lane targets
**IHP SG13G2**, not SKY130; no SKY130 PDK, config or result exists in this
repository. See [`docs/ASIC.md`](docs/ASIC.md).

### What the board found that simulation did not

Three real defects stood between a passing simulator and a passing board.

1. **The canonical 128-bit OFI path missed 50 MHz.** It routed at **46.55 MHz**
   on the first build. The AX7010 OFI core uses exact signed 66/67-bit
   intermediates — proved equivalent by a no-assumption SBY transition proof,
   Z3 bounds and a 31,489-check cycle-by-cycle equivalence simulation.
2. **The JTAG scan bridge dropped about 1 in 30 writes.** Argument words went
   missing because asynchronous TAP `CAPTURE`/`UPDATE` edges crossed into the
   50 MHz fabric domain. Two-flop synchronizers before edge detection fixed
   it; all 82 hardware checks passed afterwards.
3. **`tc_fixed_mul` became the critical path.** Folding the rounding offset
   into the initial accumulator (`+2^31` positive, `+2^31−1` negative) removed
   the post-multiply 128-bit negate+add chain. Routed timing rose from
   50.33 MHz to **52.96 MHz** at 50 MHz.

Each finding has a before/after number and a raw artefact in
`fpga/evidence/README.md`.

## The FPGA front

The FPGA build reads **this repository's own sources**, not a fork. `fpga/`
contains an AX7010 implementation of the two timing-critical kernels
(`tc_ofi_ax7010_core.sv`, `tc_fixed_mul_ax7010_core.sv`), the BSCANE2 scan
bridge with the synchronizer fix, the JTAG register top and board constraints.
`src/tc_microprice.sv` and `src/tc_risk_gate.sv` are instantiated verbatim.
The two FPGA cores are proved bit-exact against the canonical contracts by
transition proofs, Z3 lemmas and equivalence simulation. The build stages
`src/` and `fpga/rtl/` from the repository into a work directory, runs Yosys
0.71 + nextpnr-xilinx/openXC7 + prjxray + openFPGALoader, and pins the result
in `fpga/evidence/MANIFEST.json`.

```bash
bash fpga/sim.sh                                    # host sim + equivalence + lint
TRADINGCORE_FORMAL_CPUSET=8-9 bash fpga/formal.sh   # SBY transition proofs
python3 fpga/math-proofs.py                         # Z3 proofs (needs z3-solver)
TRADINGCORE_FPGA_WORK=/tmp/tradingcore-fpga bash fpga/build.sh
TRADINGCORE_FPGA_WORK=/tmp/tradingcore-fpga bash fpga/run.sh
```

See [`fpga/README.md`](fpga/README.md) for the board, the measured build
settings, timing numbers and what the board test does and does not prove.

## What is not verified

Stated plainly, because an FPGA result invites over-reading:

- **G11 is `PHYSICAL_PARTIAL`, not a full physical pass.** The RF2 image was
  programmed and the Mode A/B PL+DMA tests matched the Python reference, but
  the full 50,000-vector physical risk corpus, isolated physical 32-cycle
  latency / 33-cycle II, the extended shared-multiplier/backpressure/reset/
  disabled-engine safety matrix, 10M physical operations, complete PS-to-PL
  end-to-end timing, the ARM Cortex-A9 benchmark, actual board clock and
  power/thermal are **NOT MEASURED**. The firmware `cmd=1` digest path failed
  at the firmware level (safety sub-fields passed) and a validation-firmware
  load left the PS/debug state wedged; the board needs a manual power cycle.
- **Power and thermal are NOT MEASURED.** No current probe, rail
  instrumentation or temperature chamber was used.
- **No sustained hardware throughput or long-duration soak.** Vectors are
  launched individually over JTAG; host JTAG transfer overhead is not kernel
  latency or throughput. Initiation intervals are established by RTL
  simulation and formal contracts.
- **One board sample.** No PVT corners, aging or batch characterization.
- **Kernel-scoped JTAG top.** Not a full SoC/AXI/DMA/PCIe/Ethernet/PTP or
  dual-clock validation. Other PRYZM FPGA targets (ECP5/iCE40/PCIe) are
  separate and are not validated by this AX7010 run.
- **Formal scope is compositional and bounded where labelled.** Control
  proofs are bounded BMC; arithmetic proofs are full-width Z3 lemmas plus
  no-assumption local transition proofs, not a single unbounded monolithic
  RTL-vs-software proof.
- **No top-level ASIC or silicon.** The ASIC lane includes pre-silicon block
  GDSII on IHP SG13G2 and generic synthesis; no top-level routed die, padframe,
  package, mask set, foundry-qualified sign-off or fabricated silicon exists.
  No SKY130 run exists.
- **Bitstream provenance.** The archived bitstream was built from the same
  optimized RTL logic before the target-specific module rename; the committed
  scripts and repo-layout synthesis script are reproducible from this
  repository.

## How AI was used

AI was used throughout the project: writing and auditing the RTL, driving the
open-source FPGA flow, building the JTAG test runner, running the SBY/Z3
proofs, and writing the documentation. Its most useful contribution was
keeping the measurements legible — every claim points at a file, and a check
that did not run stays `absent` or `NOT MEASURED` rather than becoming a pass.

Its least useful contribution was the same as it always is: plausible
explanations for failures that had not been isolated. The JTAG write drop
could have been blamed on the cable, the test vector or the multiplier; the
mailbox readback test turned that story into a measurement. The rule this
project settled on is the same rule used in the Jane Street sibling project:

> **A number with no artefact behind it is not a result.** If a simulation did
> not run, the figure is absent, not estimated. If a check was not run, it is
> `not_run`, never `pass`.

## Repository layout

```
src/            canonical RTL: four kernels + tc_top four-kernel integration tile
g11/            G11 PS-to-PL streaming design (PHYSICAL_PARTIAL RF2)
  rtl/            tc11_core, DMA, fast engines, shared-DSP risk gate fast2
  firmware/       Cortex-A9 bare-metal firmware and reference model
  constraints/    AX7010 XDC, register-map.json, synth.ys, build.sh
  tb/             AXI-Lite/AXI3 core testbench
fpga/           VALIDATED ALINX AX7010 port
  README.md       board flow, timing, measurements, and what the board proves
  rtl/            AX7010 cores, BSCANE2 scan bridge, JTAG register top
  constraints/    AX7010 XDC (50 MHz on U18, reset N15, LEDs M14/M15)
  formal/         SBY/Bitwuzla no-assumption transition proofs
  tb/             host BSCAN and core-equivalence testbenches
  evidence/       raw hardware captures, bitstream, logs, MANIFEST.json
  build.sh / run.sh / sim.sh / formal.sh / math-proofs.py
asic/           pre-silicon ASIC lane (IHP SG13G2)
  gds/            block-level GDSII (4 blocks), SHA-256 manifest, KLayout screenshots
  tb/             tc_top integration testbench
  openlane/       OpenLane configuration templates (IHP SG13G2)
  evidence/       tc_top simulation + generic synthesis logs
  sim.sh / synth.sh
docs/           ARCHITECTURE.md, VERIFICATION.md, ASIC.md, BLOG.md,
                BLOG-G11.md, fpga-validation/README.md, img/
tools/spec/     machine-checkable spec, registers and claim tiers (TypeScript)
tools/          public-boundary scan and evidence verifier
evidence/       canonical RTL logs + evidence/g11/ (G11-RF2 PHYSICAL_PARTIAL)
test/           Node evidence tests + TypeScript spec tests
```

## Write-ups of the project

1. **First board run** — published on the Pryzm insights site:
   **https://pryzm.at/insights/tradingcore-real-fpga-three-bugs**.
   [`docs/BLOG.md`](docs/BLOG.md) is the project write-up: the four kernels, the
   three hardware failures that simulation could not see, the timing fight, the
   proof chain, the board result and what is **not** verified.
2. **G11 optimization and first partial physical run** — published at
   **https://pryzm.at/insights/tradingcore-g11-32-cycle-risk-gate**.
   [`docs/BLOG-G11.md`](docs/BLOG-G11.md) covers the six optimization
   iterations, the shared-DSP 32-cycle risk gate, the exact bitstream
   programming and PL+DMA reference matches, and why the result is
   `PHYSICAL_PARTIAL` with the remaining items `NOT_MEASURED`.

## Repository

The repository is public: **`https://github.com/pryzmatpl/tradingcore`**.

## Licence

GPL-3.0 overall (`LICENSE`, `NOTICE`); the `fpga/` subtree is Apache-2.0
(`fpga/LICENSE`, `fpga/NOTICE`). Third-party tools, PDK and bitstream
databases are referenced at build time and not redistributed — see
[`THIRD-PARTY-LICENSES.md`](THIRD-PARTY-LICENSES.md).

Copyright 2026 PRIZM Piotr Słupski.
