# The verification approach

## What has to be verified

TradingCore makes one claim that matters more than all the others:

> Four fixed-point kernels — OFI accumulation, microprice, pre-trade risk and
> Q32.32 multiplication — compute the exact contract for the full 64-bit input
> domain, and the same logic executes correctly on a real FPGA.

Everything else — latency, handshakes, reject-code priority, timing closure,
resource use — is in service of that. The verification is therefore built as a
chain of independent checks from the mathematical contract up to the physical
board, and each layer names what it does not prove.

## The layers

### 1. The machine-checkable specification

`tools/spec/tradingcore-spec.ts`, `tools/spec/tradingcore-registers.ts` and
`tools/spec/tiers.ts` pin the kernel identifiers, port contracts, latency
bounds, risk reject codes (0–7) and claim tiers. `test/spec.test.ts` runs
without a simulator and checks that every non-absent claim points at an
artefact that exists in this repository.

This is the layer that catches drift between prose, Sun/Spec tables and the RTL
it describes — for example, a stale latency number or a claim pointing at a
deleted log.

### 2. Deterministic RTL vectors

`evidence/rtl/rtl-iverilog-sim.log` is the output of iverilog/vvp running all
four kernels against the shared vector corpus (`evidence/rtl/rtl-vectors.txt`):
63 checks, 0 failures. It covers the arithmetic edge cases:
signed multiplication min/max/rounding/overflow, microprice zero denominator
and half-up rounding, risk-gate accept and reject codes, and first-event OFI.

### 3. Randomized RTL regression

`evidence/rtl/rtl-random-iverilog-sim.log` adds 416 deterministic
pseudo-random checks, with coverage recorded in
`evidence/rtl/rtl-random-coverage.json` (64 fixed_mul cases, 80 OFI cases, 80
microprice cases, 80 risk-gate cases, and all eight risk reject codes). These
are bounded generated vectors, not a proof of every input.

### 4. Bounded formal jobs and full-width transition proofs

The SymbiYosys + bitwuzla suite (`evidence/rtl/rtl-formal.log`) combines two
different kinds of proof:

- **Bounded control/latency BMC** for reset, handshake, backpressure, fixed
  latency and reject priority — explicitly labelled bounded, with depths
  recorded in `evidence/formal/proof-manifest.json`.
- **No-assumption local transition proofs** (`g4_tc_*_step`) that check every
  arbitrary previous register state and every input combination against the
  explicit operational contract.
- **Z3 full-width integer lemmas** (`evidence/formal/math-proofs.json`) that
  prove the canonical contract arithmetic over the full 64-bit domain, plus
  the AX7010-specific transformation proofs in
  `fpga/evidence/formal/math-proofs.json` (9/9 proved) described below.

The claim is compositional: bounded control + full-width arithmetic lemmas, not
a single unbounded monolithic RTL-vs-TypeScript proof. The manifest says so.

### 5. FPGA-specific cores: equivalence before build

Two kernels use AX7010-specific implementations (`fpga/rtl/`), because the
canonical 128-bit `tc_ofi` path and the post-multiply `tc_fixed_mul` chain did
not close 50 MHz timing on the FPGA fabric.

They are not unchecked rewrites:

- `ax7010_tc_fixed_mul_step` and `ax7010_tc_ofi_step` are no-assumption SBY +
  bitwuzla transition proofs comparing every transition of the FPGA cores to
  the explicit canonical contracts (`fpga/evidence/formal/ax7010-formal.log`:
  both `FORMAL_PROVED`).
- `fpga/math-proofs.py` proves the arithmetic transformations in Z3
  (`fpga/evidence/formal/math-proofs.json`: 9/9 proved) — folded-offset
  rounding identity and clamp/overflow equivalence for `tc_fixed_mul`;
  signed 66/67-bit intermediate bounds and saturation equivalence for
  `tc_ofi`.
- `test` simulation `AX7010_CORE_EQUIV_PASS checks=31489 failures=0` compares
  the FPGA cores cycle-by-cycle against canonical RTL over 216 fixed_mul
  operations and 761 OFI events with backpressure
  (`fpga/evidence/sim/ax7010-sim.log`).
- Verilator lint passes for both cores; the host BSCAN top testbench passes
  7/7 checks.

### 6. Physical FPGA execution on an ALINX AX7010

This is the layer that turns simulation into a hardware measurement.

`fpga/test.py` drives a BSCANE2 chain-1 JTAG scan master (39-bit frames:
4-bit register address + 32-bit data) and recomputes every expected value in
Python arbitrary precision — no TypeScript import, no RTL import. It tests:

| Group | Checks | Coverage |
| --- | ---: | --- |
| Identity + clock | 3 | ID `0x54434734`, version `0x00040000`, cycle counter vs wall clock |
| `tc_fixed_mul` | 12 | zero, signed extremes, rounding, saturation/overflow, random |
| `tc_ofi` | 37 | first event, zeros, asymmetric, repeated, random, all-max saturation |
| `tc_microprice` | 17 | all-max exact numerator, zero denominator, half-up, random |
| `tc_risk_gate` | 13 | accept + reject codes 1–7 precedence |

Result on the board: **82 / 82 checks, 0 failures**, measured fabric clock
**50.0548 MHz** (100,396,570 cycles / 2.005733 s), bitstream SHA-256
`a49ec23b1d1714c97a10084d869e11015350a987718e14eac4b3a6dff3043b80`.
Raw captures and the complete evidence manifest are under `fpga/evidence/`.

### 7. Pre-silicon ASIC lane — block GDSII on IHP SG13G2

`src/tc_top.sv` wires the four canonical kernels to independent valid/ready
channels. `asic/tb/tb_tc_top.sv` passes 15 integration checks
(`asic/evidence/tb-top.log`), and generic Yosys synthesis maps the tile to
23,745 generic cells with 204 MB peak memory (`asic/evidence/synth-top.log`).

Block-level GDSII for all four kernels is committed under `asic/gds/` with
hashes and provenance in `asic/gds/MANIFEST.json`: IHP SG13G2 130 nm open PDK,
OpenLane2 image, 50 MHz target, 0 Magic/KLayout DRC errors, 0 LVS errors, 0
antenna violations, 0 XOR differences, and positive setup/hold slack
(`tc_fixed_mul` +0.933 ns, `tc_ofi` +2.851 ns, `tc_microprice` +5.904 ns G4
rerun, `tc_risk_gate` +6.305 ns). Screenshots are in `asic/gds/screenshots/`
and `docs/img/asic-gds-*.jpg`.

This is block-level pre-silicon closure on an **open PDK** — not a top-level
routed die, padframe/IO ring/ESD/DFT/seal ring/package, foundry sign-off or
silicon. No SKY130 target/config/run exists; the flow is IHP SG13G2 only.

### 7. G11 PS-to-PL streaming and RF2 physical evidence

G11 adds a PS7-to-PL streaming top (`tc11_top`/`tc11_core`) with AXI4-Lite
control on MAXIGP0, an AXI3 HP0 DMA master, an 8 × 64-bit packet engine with
Mode A/B flows, and safety gating. Its selected `rf2_shared48` seed-2 build is
the exact **32-cycle latency / 33-cycle initiation-interval** risk gate sharing
one 16-DSP 64×64 multiplier with Mode B exposure (48 DSP total), routed at
**50.8311 MHz** (19.673 ns min period, +0.327 ns slack at 50 MHz) with
16,219/17,600 LUT, 6,657 FF, 1,038 CARRY4, 0 BRAM.

Offline evidence (explicitly simulation/formal, not physical):
`evidence/g11/opt6/` holds 50,000/50,000 exact risk vectors, 3,000/3,000
exposure vectors, the 20/20 core RTL suite, the 60-event shared-multiplier
Mode B stress, and bounded formal BMC logs (DMA depth 30, core depth 25;
cutpointed engines/exposure/DMA). `evidence/g11/opt/` holds the six-iteration
optimization history and routed `opt6` metadata.

Physical evidence (`evidence/g11/rf2/`, `evidence/g11/results.json`):
**`PHYSICAL_PARTIAL`**. The exact RF2 image was programmed (`openFPGALoader`
exit 0; `isc_done=1 isc_ena=0 init=1 done=1`), matching firmware started
(mailbox ID `0x54433131`, version `0x000b0000`, capabilities `0x000007ff`),
GP0 ID/version reads and register write/read passed, and the PL+DMA path
matched the independent Python reference on Mode A 67 packets (1,720 cycles),
Mode A 4,096 packets (99,092 cycles, 24.19 cycles/pkt, 1.982 ms, 2.067M
packets/s at 50 MHz nominal; full 262,144-byte output exact), Mode B 60-event
shared stress (42 accepted, 6 rejected, 48 risk checks, 0 errors, 9,418
cycles, 188.36 µs), and DMA size sweep 8/128/4096/32768 beats.

**Remaining boundaries are explicit:** full 50,000-vector physical corpus,
isolated physical 32/33 timing, extended safety matrix, 10M physical
operations, complete PS-to-PL end-to-end timing, ARM Cortex-A9 benchmark,
actual board clock and power/thermal are **NOT MEASURED**. Firmware `cmd=1`
reported overall status 1 (digest path) with safety sub-fields `estop_ok=1`,
`dma_abort_ok=1`, `reset_ok=1`; a validation-firmware load wedged the PS/debug
state (`JTAG-DP STICKY ERROR`, DSCR timeout), so the board needs a manual
KEY1 / 5 V power cycle. `node tools/verify-g11-evidence.mjs` re-checks these
markers and hashes.

## What the hardware found that the simulator did not

1. **`tc_ofi` 128-bit arithmetic missed 50 MHz.** The canonical 128-bit
   intermediate path routed at **46.55 MHz** against the 50 MHz constraint on
   the first build. The exact signed 66/67-bit FPGA core closes timing; its
   equivalence is the subject of the formal and Z3 proofs above.
2. **The JTAG scan bridge dropped writes.** Approximately **1 in 30** argument
   writes was lost because asynchronous TAP `CAPTURE`/`UPDATE` edges crossed
   into the 50 MHz fabric domain. Adding two-flop synchronizers before edge
   detection fixed it; all 82 checks passed afterwards.
3. **`tc_fixed_mul` became the worst path.** Folding the rounding offset into
   the initial accumulator removed the post-multiply 128-bit negate+add chain;
   routed timing rose to **52.96 MHz** at the 50 MHz constraint.

Each finding has a before/after number and an artefact in
`fpga/evidence/README.md`.

## What is not verified

Stated plainly, because a write-up that overclaims is worse than one that does
not:

- **Power and thermal are not measured.** There is no current probe, rail
  instrumentation or temperature chamber; power is **NOT MEASURED**.
- **No sustained hardware throughput or long-duration soak.** Vectors are
  launched individually over JTAG; host JTAG transfer overhead is not kernel
  latency or throughput.
- **One board sample.** No PVT corners, aging or batch yield characterization.
- **Kernel-scoped JTAG top.** Not a full SoC/AXI/DMA/PCIe/Ethernet/PTP or
  dual-clock fabric validation.
- **No top-level ASIC, foundry sign-off or silicon.** Block-level GDSII on the
  open IHP SG13G2 PDK is included and clean at block level; no top-level routed
  die, padframe, package, mask set, foundry-qualified sign-off, fabricated
  silicon or SKY130 run exists.
- **Formal scope is compositional and bounded where noted.** Control proofs
  are bounded BMC; arithmetic proofs are compositional full-width lemmas plus
  local transition proofs.
- **G11 is `PHYSICAL_PARTIAL`.** Not a full physical pass; the full risk
  corpus, isolated physical 32/33 timing, extended safety matrix, ARM CPU,
  complete PS-to-PL performance, measured board clock and power/thermal remain
  `NOT MEASURED`. Board needs a manual power cycle.
- **Bitstream provenance.** The archived bitstream was built from the same
  optimized RTL logic before the target-specific module rename; the committed
  scripts and repo-layout synthesis script are reproducible from this
  repository.
