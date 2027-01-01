# TradingCore — microarchitecture specification

**PRIZM TradingCore** · normative companion: `tools/spec/tradingcore-spec.ts`,
`tools/spec/tradingcore-registers.ts`, `tools/spec/tiers.ts`.

This document describes the four synthesizable TradingCore hardware kernels,
the four-kernel top-level tile in `src/`, and the G11 PS-to-PL streaming top
in `g11/`. The base AX7010 FPGA lane in `fpga/` instantiates the same kernel
contracts behind a BSCANE2 JTAG register top; G11 adds a Zynq PS7 AXI-Lite
control plane, an AXI3 HP0 DMA master and integrated Mode A/B packet engine.
Nothing here claims a taped-out chip, foundry sign-off, or silicon
measurements.

## 1. Fixed-point contract

| Quantity               | Representation                 | Scale                             |
| ---------------------- | ------------------------------ | --------------------------------- |
| price / quantity       | unsigned 64-bit fixed point    | `1e-8` (`100_000_000`)            |
| notional / limits      | unsigned 64-bit fixed point    | `1e-8`                            |
| signed Q32.32 multiply | signed 64-bit two's complement | 32 integer bits, 32 fraction bits |
| OFI accumulator        | signed 64-bit saturating       | integer quantity units            |

Rules:

- `tc_fixed_mul` rounds half-up (`+ 2^31` then arithmetic shift right 32) and
  saturates to `INT64_MAX` / `INT64_MIN` with `overflow = 1`. The canonical RTL is a
  64-cycle iterative radix-2 magnitude multiplier (latency 64, initiation
  interval 65).
- `tc_ofi` saturates its signed 64-bit accumulator. Canonical RTL uses 128-bit
  signed intermediates; the AX7010-specific core uses exact signed 66/67-bit
  intermediates and is proved equivalent.
- `tc_microprice` computes
  `round_half_up((bidP*askQ + askP*bidQ) / (bidQ + askQ))`; a zero denominator
  returns `0` with `div_by_zero = 1` in 1 cycle. The canonical RTL uses a 64-cycle
  shift-add exact 129-bit numerator and a 129-cycle sequential restoring
  divider: latency 193 cycles, initiation interval 194 cycles for non-zero
  denominators.
- `tc_risk_gate` uses cross-multiplication by `1e8` instead of division for
  notional and exposure checks, with two parallel 64-cycle restoring modulo
  units for tick/lot checks. Latency 64 cycles, initiation interval 65 cycles.

## 2. Kernels

All kernels use a `valid/ready` handshake and synchronous active-low reset
(`rst_n`). Port names and widths are fixed by `tools/spec/tradingcore-registers.ts`.

### 2.1 `tc_ofi` — streaming order-flow imbalance

Inputs: `bid_price`, `bid_qty`, `ask_price`, `ask_qty` (64-bit unsigned).
Output: signed 64-bit `accumulator`, 1-cycle latency / 1-cycle initiation
interval.

```
first event: delta = 0
bidTerm = (bidP >= prevBidP ? bidQ : 0) - (bidP <= prevBidP ? prevBidQ : 0)
askTerm = (askP <= prevAskP ? askQ : 0) - (askP >= prevAskP ? prevAskQ : 0)
delta   = bidTerm - askTerm
acc'    = saturating_signed64(acc + delta)
```

### 2.2 `tc_microprice` — microprice

Inputs: `bid_price`, `bid_qty`, `ask_price`, `ask_qty`.
Outputs: 64-bit `microprice`, 1-bit `div_by_zero`.

- zero denominator: 1 cycle, `microprice = 0`, `div_by_zero = 1`;
- otherwise a 64-cycle shift-add exact 129-bit numerator followed by a
  129-cycle restoring divider produces `out_valid` at 193 cycles after the
  request handshake (initiation interval 194 cycles).

The mathematical contract is exact for the full 64-bit unsigned input domain:
`N = bidP*askQ + askP*bidQ` (exact 129-bit), `D = bidQ + askQ` (exact 65-bit),
result = `floor((N + floor(D/2)) / D)`.

### 2.3 `tc_risk_gate` — pre-trade risk validation

Inputs: side, quantity, price, order/position/exposure limits, kill switch,
stale-feed flag, price tick and quantity lot.
Outputs: `accept`, 8-bit `reject_code` after 64 cycles.

Priority order (higher priority first):

| Code | Name                 | Condition                                             |
| ---: | -------------------- | ----------------------------------------------------- |
|    1 | `KILL_SWITCH`        | `kill_switch = 1`                                     |
|    2 | `STALE_DATA`         | `stale_feed = 1`                                      |
|    7 | `INVALID_INPUT`      | zero price/qty, off-tick price, off-lot quantity      |
|    3 | `MAX_ORDER_QTY`      | `quantity > max_order_qty`                            |
|    4 | `MAX_ORDER_NOTIONAL` | `price*quantity > max_order_notional * 1e8`           |
|    5 | `MAX_POSITION`       | `abs(resulting position) > max_position`              |
|    6 | `MAX_EXPOSURE`       | `exposure > max_exposure` or exposure budget exceeded |
|    0 | `OK`                 | accepted (`accept = 1`)                               |

### 2.4 `tc_fixed_mul` — signed Q32.32 multiply

Inputs: signed 64-bit `a`, `b`. Outputs: signed 64-bit `result`, `overflow`.
64-cycle latency (65-cycle initiation interval); half-up rounding; saturating
overflow flag.

## 3. Top-level integration (`src/tc_top.sv`)

`tc_top` instantiates the four kernels as a four-kernel tile with independent
valid/ready channels and shared `clk`/`rst_n`. Port contract:
`TC_TOP_PORTS` in `tools/spec/tradingcore-registers.ts` (verified by
`asic/evidence/tb-top.log` and generic synthesis `asic/evidence/synth-top.log`).

This is **block-level integration only**. It has no padframe, IO ring, ESD,
DFT/scan, seal ring, JTAG host register block, package or top-level routed
physical implementation. The AX7010 FPGA lane (`fpga/`) adds a JTAG register
top around the same kernels for physical hardware validation; it is also not a
full SoC/AXI/DMA/PCIe integration.

## 4. G11 PS-to-PL streaming top (`g11/`)

`g11/rtl/tc11_top.sv` wraps the Zynq PS7 hard block and `tc11_core` on the
ALINX AX7010 (`xc7z010clg400-1`). It keeps the board's 50 MHz PL reference on
U18 and implements two PS-PL paths:

- **Control plane:** PS `MAXIGP0` (32-bit AXI3) → AXI4-Lite slave in
  `tc11_core`, base `0x40000000`. The register map is `g11/register-map.json`
  (ID `0x54433131`, version `0x000b0000`, capabilities `0x000007ff`).
- **Data plane:** `tc11_dma_axi3_master` on `SAXIHP0` (64-bit AXI3 master,
  8-beat 64-byte INCR bursts, 16 × 64-bit input and output FIFOs). Every
  8 × 64-bit input packet produces exactly one output packet. AXI
  errors/abort set sticky status/counters and drain accepted bursts rather
  than dropping responses.

The packet engine has two flows:

- **Mode A:** independent tagged requests to `tc_ofi`
  (`fpga/rtl/tc_ofi_ax7010_core.sv`), `tc11_fixed_mul_dsp`,
  `tc11_microprice_fast` and `tc11_risk_gate_fast2`; a 4-entry descriptor
  queue allows up to four engines in flight with completions emitted in global
  submission order.
- **Mode B:** integrated market-data flow. A Mode B packet waits for Mode A
  work to drain, runs OFI and microprice, applies the risk decision with the
  configured limits and position/exposure state, updates exposure on
  acceptance, and emits a full decision packet.

**Shared multiplier and risk-gate contract.** `tc11_risk_gate_fast2.sv`
implements exact **32-cycle latency / 33-cycle initiation interval** risk
validation. One core-level 16-DSP 64×64 multiplier is time-shared between the
risk gate's `price*qty`, `max_notional*1e8` and
`(max_exposure-exposure)*1e8` products and the Mode B exposure unit. The two
owners are never concurrent: Mode B completes risk before starting exposure,
and Mode B blocks Mode A dispatch while active. Total DSP usage is 48/80.
Check ordering and reject codes stay identical to the canonical risk gate
(kill 1, stale 2, invalid/tick/lot 7, max quantity 3, max notional 4, max
position 5, max exposure 6, accept 0).

**Safety.** Sticky emergency-stop survives ordinary soft reset and clears only
on the magic `0xA5A50001` write; watchdog, stale-feed and disabled-engine
states block risk acceptance. See `g11/README.md`, `g11/rtl/` and
`evidence/g11/` for the 32-cycle implementation, the six-iteration optimization
history, and the RF2 physical-partial record.

**Evidence tiers:** the G11 routed build is static nextpnr timing
(`50.8311 MHz`, 16,219/17,600 LUT, 48/80 DSP); the RF2 hardware run is
**`PHYSICAL_PARTIAL`** with exact PL+DMA Mode A/B outputs on tested streams,
while the full 50,000-vector risk corpus, isolated physical 32/33 timing,
extended safety matrix, ARM Cortex-A9 benchmark, complete PS-to-PL timing,
actual board clock and power/thermal remain `NOT_MEASURED`.

## 5. Evidence tiers

| Subject                          | Tier                      | Evidence |
| -------------------------------- | ------------------------- | -------- |
| deterministic RTL simulation     | measured                  | `evidence/rtl/rtl-iverilog-sim.log` |
| randomized RTL regression        | measured                  | `evidence/rtl/rtl-random-iverilog-sim.log`, `evidence/rtl/rtl-random-coverage.json` |
| bounded formal proofs            | measured (bounded scope)  | `evidence/rtl/rtl-formal.log`, `evidence/formal/proof-manifest.json` |
| Z3 full-width arithmetic lemmas  | measured (proved)         | `evidence/formal/math-proofs.json` |
| Yosys synthesis + Verilator lint | measured                  | `evidence/rtl/rtl-yosys-synth.log`, `evidence/rtl/rtl-verilator-lint.log` |
| AX7010 four-kernel physical FPGA validation | measured | `fpga/evidence/README.md`, `fpga/evidence/results.json`, `fpga/evidence/bitstream/tc4.bit` |
| G11 routed build (rf2_shared48 seed 2) | measured (static route) | `evidence/g11/results.json`, `evidence/g11/opt6/G11-OPT6-CANDIDATES.json` |
| G11-RF2 physical FPGA run | **`PHYSICAL_PARTIAL`** (tested PL+DMA streams exact; full risk corpus/ARM/end-to-end `NOT_MEASURED`) | `evidence/g11/rf2/`, `docs/fpga-validation/README.md` |
| ASIC top-level integration sim + generic synth | measured | `asic/evidence/tb-top.log`, `asic/evidence/synth-top.log` |
| top-level routed die / package / foundry sign-off / silicon | absent | not claimed; see `docs/ASIC.md` |
