# We put TradingCore on a real FPGA — and the board found three bugs the simulator could not

*Four fixed-point trading kernels, 82 hardware checks, 50.0548 MHz measured on
an ALINX AX7010, and the failures that turned a working RTL into a working
board.*

*Part 1 of 2. The G11 follow-up — PS-to-PL streaming, six optimization
iterations, the shared-DSP 32-cycle risk gate and the first
`PHYSICAL_PARTIAL` physical run — is in [`BLOG-G11.md`](BLOG-G11.md).*

---

## The claim on the table

TradingCore is four small hardware kernels for market-data and pre-trade risk:

| Kernel | What it computes | Latency / II |
| --- | --- | --- |
| `tc_ofi` | Streaming order-flow imbalance accumulator, signed 64-bit saturating | 1 / 1 |
| `tc_microprice` | `round_half_up((bidP·askQ + askP·bidQ) / (bidQ + askQ))`, exact 129-bit numerator, zero-denominator flag | 193 / 194 (1 / 1 zero denom) |
| `tc_risk_gate` | Pre-trade validation and reject codes 0–7 (kill, stale, invalid, quantity, notional, position, exposure) | 64 / 65 |
| `tc_fixed_mul` | Signed 64-bit Q32.32 multiply, half-up rounding, saturation/overflow | 64 / 65 |

Before this week they existed as RTL, as deterministic and randomized
simulation vectors, as formal proofs, and as pre-silicon block-level OpenLane
evidence. None of that had ever run on a piece of silicon. A simulator does
not have routing delay, a 50 MHz crystal, a JTAG cable, or metastability.

So we put all four kernels behind a single BSCANE2 JTAG register top and
programmed them into an **ALINX AX7010 (Zynq-7000 `xc7z010clg400-1`)** using the
open-source Xilinx 7-series flow: Yosys 0.71, nextpnr-xilinx from openXC7,
prjxray's `fasm2frames`/`xc7frames2bit`, and openFPGALoader.

The result that matters is not "the design compiled". It is:

> **82 / 82 hardware checks passed, 0 failures, measured fabric clock
> 50.0548 MHz, routed timing 52.96 MHz against a 50 MHz constraint, bitstream
> SHA-256 `a49ec23b1d1714c97a10084d869e11015350a987718e14eac4b3a6dff3043b80`.**

The rest of this post is what it took to get there — and what we did not prove.

---

## What went onto the board

The top level (`tradingcore_top_jtag_x`) exposes a 32-word argument mailbox,
result/flags/cycle-counter/latency registers and a 39-bit JTAG scan frame on
BSCANE2 chain 1: 4 bits of word address, 32 bits of data. The JTAG master is a
generic scan-frame binary (`cordic_jtag serve`), not a custom protocol
interpreter. The test runner (`fpga/test.py`) launches jobs over that mailbox
and recomputes every expected value independently in Python arbitrary
precision — no TypeScript import, no RTL import.

The board is identified over JTAG as:

```
index 0: idcode 0x4ba00477   ARM cortex A9
index 1: idcode 0x3722093    xilinx zynq xc7z010
```

The cable is a Digilent JTAG-HS2 on an FT232H. The bitstream loads into the
PL's volatile SRAM (`Load SRAM: 100.00%`, `Done`,
`isc_done 1 isc_ena 0 init 1 done 1`) and must be reloaded after every power
cycle because a Zynq-7000's QSPI flash is not writable from the JTAG side.

The board photo is ALINX's official AX7010 image:
<https://www.en.alinx.com/public/upload/image/20241128/AX7010-9.jpg>
(product page:
<https://www.en.alinx.com/Product/SoC-development-Boards/Zynq-7000-SoC/AX7010.html>).

The design is clocked by the board's 50 MHz oscillator on `PL_REFCLK` ball U18.
The first hardware test passed **82/82** vectors only after three real defects
were found and fixed. Each of them is more interesting than a green LED.

---

## Bug one: the 128-bit OFI path missed 50 MHz

The canonical `tc_ofi` implementation uses 128-bit signed intermediates for
the Cont–Kukanov–Stoikov bid/ask terms and the saturating accumulator update.
That is clean, obviously overflow-free RTL — and on the Zynq fabric it routed
at **46.55 MHz** against the 50 MHz constraint. The combinational 128-bit add
and saturation logic sat on a single-cycle path.

The contract does not need 128 bits. The true bit widths are smaller:

- `bidTerm` and `askTerm` each range from `-(2^64−1)` to `+(2^64−1)`: they fit
  signed **66 bits** (`[-2^65, 2^65−1]`).
- `delta = bidTerm − askTerm` ranges over `±(2^65−2)`: signed **67 bits**.
- `accumulator + delta` ranges over `±(2^63 + 2^65)`: signed **67 bits**.

So the AX7010 core (`fpga/rtl/tc_ofi_ax7010_core.sv`) computes the terms in
signed 66 bits, the delta and total in signed 67 bits, and saturates to
signed 64 bits. Same interface, same 1-cycle latency, same output for every
input.

"That sounds right" is not a proof. We proved it three ways:

1. A no-assumption SymbiYosys/Bitwuzla transition proof
   (`ax7010_tc_ofi_step`) checks every arbitrary previous register state and
   every input combination against the explicit 128-bit contract.
2. Z3 proves the signed bounds over the full unsigned 64-bit input domain and
   signed 64-bit accumulator domain.
3. `AX7010_CORE_EQUIV_PASS checks=31489 failures=0` compares the FPGA core and
   the canonical RTL cycle by cycle over 761 OFI events with backpressure.

The 128-bit canonical RTL stayed untouched; the FPGA core is additive and
proved equivalent to it.

---

## Bug two: the JTAG scan bridge lost one in thirty writes

The first board run produced a failure that looked like broken arithmetic:

```
FAIL fixed_mul_case_2: ... got=9223372036854775807 exp=-9223372036854775808
```

The RTL was fine. The first thing we checked was the mailbox, not the
multiplier. Writing a pattern of 16 argument words through the JTAG scan
bridge and reading them back showed the failure directly:

```
rep 0 ok True
rep 1 ok True
rep 2 ok False got ['0x11110200', '0x11110200', '0x11110202', ...]
```

A word was being silently dropped — roughly **one write in thirty**. The bug
was not in the JTAG TAP. The TAP's `CAPTURE` and `UPDATE` levels are
asynchronous to the 50 MHz fabric clock. The scan bridge edge-detected the
latched values to produce one write pulse per frame, and when an edge landed
near a fabric clock edge the pulse could be missed or metastable.

The fix is two-flop synchronizers on the TAP control levels before edge
detection (`fpga/rtl/tc_scan_x.sv`). After that, all 82 vectors passed on
hardware:

```
TC_FPGA_HW_RESULT checks=82 failures=0 measured_fabric_MHz=50.05480814821162
```

This is the section of the project that justifies the board. A simulator has
no asynchronous JTAG capture edge and no metastability window. No amount of
RTL simulation would have caught it.

---

## Bug three: the fixed multiplier became the critical path

Once the OFI path closed, `tc_fixed_mul` became the worst timing path. The
canonical 64-cycle radix-2 multiplier computes the unsigned magnitude product,
then negates it for a negative result and adds the rounding constant before
shifting right by 32. That post-multiply 128-bit negate+add chain is another
long combinational path.

The AX7010 core (`fpga/rtl/tc_fixed_mul_ax7010_core.sv`) folds the rounding
offset into the initial accumulator:

- non-negative product: start `acc = 2^31`;
- negative product: start `acc = 2^31 − 1`.

After the 64 shift-add iterations, `acc_next` is `M + offset` where `M` is the
product magnitude. Bits `[95:32]` are then the rounded magnitude directly:

```
floor((-M + 2^31) / 2^32)  =  -floor((M + 2^31 − 1) / 2^32)
```

The same no-assumption transition proof (`ax7010_tc_fixed_mul_step`) and Z3
lemmas prove the folded rounding, saturation and overflow flag equal the
canonical signed contract. Latency stays 64 cycles and initiation interval 65.

The final routed build closed at **52.96 MHz** (post-placement 62.86 MHz), up
from 50.33 MHz before the fixed-multiply change. Critical path is now back in
the narrow OFI arithmetic; the single fabric clock domain is auto-named
`u_fixed_mul.clk` by nextpnr, with BSCANE2 DRCK at 499.25 MHz.

---

## What the board actually proved

The hardware test does not just check that the FPGA answers. The test runner
recomputes the expected results in Python arbitrary precision and compares
bit-exact outputs over 82 checks:

| Group | Checks | What it covers |
| --- | ---: | --- |
| Identity + clock | 3 | ID `0x54434734`, version `0x00040000`, cycle counter vs wall clock (50.0548 MHz) |
| `tc_fixed_mul` | 12 | zero, signed min/max edges, rounding, saturation/overflow, random |
| `tc_ofi` | 37 | first-event zero delta, zeros, asymmetric/repeated updates, random, all-max saturation |
| `tc_microprice` | 17 | all-max exact numerator, zero denominator + flag, half-up rounding, random |
| `tc_risk_gate` | 13 | accept path plus reject codes 1–7 precedence |

The cycle counter measured **100,396,570 cycles over 2.005733 s = 50.0548 MHz**,
which is the board's 50 MHz oscillator, not the 52.96 MHz routed estimate — a
useful reminder not to report Fmax as a running clock.

Raw wrapper latencies, counted from launch to the controller's synchronous
capture of `out_valid`:

| Module | RTL contract cycles | Measured wrapper cycles |
| --- | ---: | ---: |
| `tc_fixed_mul` | 64 | 65 |
| `tc_ofi` | 1 | 1 |
| `tc_microprice` | 193 | 194 |
| `tc_risk_gate` | 64 | 65 |

The multicycle modules include one synchronous observation edge in the
wrapper; the kernel latency itself matches the contract. These are fabric
clocks, not JTAG wall time.

Resource use on the xc7z010 fabric:

```
SLICE_LUTX:    8679 / 17600   49%
SLICE_FFX:     4583 / 35200   13%
CARRY4:         531 /  4400   12%
DSP48E1:          0 /    80    0%
RAMB18E1:         0 /   120    0%
```

---

## The ASIC blocks and their GDSII — IHP, not SKY130

The board is not the only artefact. The four kernels also have **block-level
GDSII** committed in the public repository under `asic/gds/`, built with
OpenLane on the **IHP SG13G2 130 nm open PDK** at a 50 MHz target:

| Block | Die (µm) | Std cells | Util | Setup slack | DRC / LVS / antenna |
| --- | --- | ---: | ---: | ---: | --- |
| `tc_fixed_mul` | 370.5 × 389.3 | 5,109 | 54.2% | +0.933 ns | 0 / 0 / 0 |
| `tc_ofi` | 363.8 × 382.6 | 5,116 | 51.5% | +2.851 ns | 0 / 0 / 0 |
| `tc_microprice` | 564.6 × 583.3 | 10,553 | 48.6% | +5.904 ns | 0 / 0 / 0 |
| `tc_risk_gate` | 781.4 × 800.1 | 18,813 | 41.9% | +6.305 ns | 0 / 0 / 0 |

`tc_microprice` is the G4 rerun matching the 129-bit canonical RTL; the other
three are the clean baseline block runs. Hashes and provenance are in
`asic/gds/MANIFEST.json`, and the screenshots below were rendered from the
shipped GDS files with KLayout 0.29.10.

![TradingCore block GDSII layouts on IHP SG13G2](img/asic-gds-layouts.jpg)

*The four block-level GDSII layouts: `tc_fixed_mul`, `tc_ofi`,
`tc_microprice`, `tc_risk_gate` — not a top-level die.*

![Detail of the tc_ofi GDSII layout](img/asic-gds-tc_ofi-detail.jpg)

*`tc_ofi` detail: standard-cell rows, power straps and routing.*

These are **block-level pre-silicon layouts on an open PDK**, not a full chip.
There is no top-level routed die, padframe/IO ring/ESD/DFT/seal ring, package,
mask set, foundry sign-off or silicon. And they are on **IHP SG13G2, not
SKY130**: the flow's OpenLane configs, libraries and evidence are all IHP; no
SKY130 PDK, config or run exists in the repository. A SKY130 port would be a
new physical target, not a relabelling.

---

## What is not proven

Stated plainly, because an FPGA board is exactly the kind of result that gets
over-read:

- **Power and thermal are NOT MEASURED.** There is no current probe, rail
  instrumentation, or thermal chamber. We do not have a watts number and will
  not invent one.
- **No sustained throughput or long-duration hardware soak.** Vectors are
  launched individually over JTAG. The host JTAG transfer time is not kernel
  latency or throughput. Initiation intervals are established by RTL
  simulation and formal contracts, not by a streaming hardware benchmark.
- **One board sample.** No voltage/temperature corners, no aging, no batch
  yield characterization.
- **Kernel-scoped JTAG top.** This is not a full SoC/AXI/DMA/PCIe/Ethernet/PTP
  or dual-clock fabric validation. The full G8/G9 SoC has its own pre-silicon
  and ECP5/iCE40 evidence with separate, still-pending physical flags.
- **Two of four FPGA kernels are target-specific equivalents.** `tc_microprice`
  and `tc_risk_gate` are the canonical RTL verbatim; `tc_ofi` and
  `tc_fixed_mul` are the timing-hardened equivalents above, proved bit-exact
  by transition proofs, Z3 lemmas and a 31,489-check equivalence simulation.
- **No top-level ASIC, foundry sign-off or silicon.** The ASIC lane has
  block-level pre-silicon GDSII on IHP SG13G2 (clean block DRC/LVS/antenna at
  50 MHz) plus `src/tc_top.sv` integration simulation (15 checks) and generic
  Yosys synthesis (23,745 cells). No top-level routed die, padframe, package,
  mask set, foundry-qualified DRC/LVS/STA, fabricated silicon or SKY130 run
  exists.
- **Bitstream provenance.** The archived bitstream was built from the same
  optimized RTL logic before the target-specific module rename; the committed
  scripts and repo-layout synthesis script are reproducible from the
  repository.

---

## How AI was used

AI was used throughout the bring-up: writing and refactoring the RTL, driving
the open-source FPGA flow, building the JTAG test runner, running the SBY/Z3
proofs, and drafting this write-up. The most useful thing it did was not
generating code; it was keeping the measurements legible and refusing to let a
green test stand in for a measured claim.

Where it was least useful was the same place it is always least useful:
plausible explanations for failures that had not been isolated. The dropped
JTAG write could have been "JTAG timing", "bad vector" or "RTL bug"; the
mailbox readback test turned a story into a measurement. The same rule runs
through the repository:

> **A number with no artefact behind it is not a result.** If a check was not
> run, it is `absent` or `NOT MEASURED`, never `pass`.

Every claim above points at a file in the repository or in
`fpga/evidence/`.

---

## Where to check it yourself

| | |
| --- | --- |
| the repository | `https://github.com/pryzmatpl/tradingcore` |
| canonical RTL | `src/tc_fixed_mul.sv`, `src/tc_microprice.sv`, `src/tc_ofi.sv`, `src/tc_risk_gate.sv`, `src/tc_top.sv` |
| FPGA RTL and flow | `fpga/`, `fpga/README.md` |
| full hardware record | `fpga/evidence/README.md`, `fpga/evidence/MANIFEST.json` |
| verification approach | `docs/VERIFICATION.md` |
| architecture and contracts | `docs/ARCHITECTURE.md`, `tools/spec/` |
| ASIC-lane boundary | `docs/ASIC.md` |

```bash
# Re-verify the pinned evidence without a board
npm run boundary
npm run evidence
npm test

# Re-run host simulation, equivalence and lint (Docker)
bash fpga/sim.sh

# Re-run the FPGA transition proofs and Z3 lemmas
TRADINGCORE_FORMAL_CPUSET=8-9 bash fpga/formal.sh
python3 fpga/math-proofs.py

# Build, program and run the 82 vectors on an AX7010
TRADINGCORE_FPGA_WORK=/tmp/tradingcore-fpga bash fpga/run.sh
```

The board said yes on 2026-12-31. The evidence above is how we know it was the
board we think it is, running the design we think it is, and answering the
questions we think we asked.

*Published on the Pryzm insights site: https://pryzm.at/insights/tradingcore-real-fpga-three-bugs.*
