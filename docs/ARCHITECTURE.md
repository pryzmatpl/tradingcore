# TradingCore — microarchitecture specification

**PRIZM TradingCore** · normative companion: `tools/spec/tradingcore-spec.ts`,
`tools/spec/tradingcore-registers.ts`, `tools/spec/tiers.ts`.

This document describes the four synthesizable TradingCore hardware kernels and
the four-kernel top-level tile implemented in `src/`. The AX7010 FPGA lane
in `fpga/` instantiates the same kernel contracts behind a BSCANE2 JTAG register
top. It does **not** claim a taped-out chip, foundry sign-off, or silicon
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

## 4. Evidence tiers

| Subject                          | Tier                      | Evidence |
| -------------------------------- | ------------------------- | -------- |
| deterministic RTL simulation     | measured                  | `evidence/rtl/rtl-iverilog-sim.log` |
| randomized RTL regression        | measured                  | `evidence/rtl/rtl-random-iverilog-sim.log`, `evidence/rtl/rtl-random-coverage.json` |
| bounded formal proofs            | measured (bounded scope)  | `evidence/rtl/rtl-formal.log`, `evidence/formal/proof-manifest.json` |
| Z3 full-width arithmetic lemmas  | measured (proved)         | `evidence/formal/math-proofs.json` |
| Yosys synthesis + Verilator lint | measured                  | `evidence/rtl/rtl-yosys-synth.log`, `evidence/rtl/rtl-verilator-lint.log` |
| AX7010 physical FPGA validation  | measured                  | `fpga/evidence/README.md`, `fpga/evidence/results.json`, `fpga/evidence/bitstream/tc4.bit` |
| ASIC top-level integration sim + generic synth | measured | `asic/evidence/tb-top.log`, `asic/evidence/synth-top.log` |
| top-level routed die / package / foundry sign-off / silicon | absent | not claimed; see `spec/tradingcore-asic-lane.md` |
