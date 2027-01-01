# Risk-Gate 32-Cycle Optimization Report

Branch: `feat/tradingcore-g11-opt6-recovery`; implementation commit: `297d5d7b44`.

## 1. Objective and result summary

Goal: re-enable the exact 32-cycle risk-fast gate while keeping routed
utilization ≤ ~17,300 / 17,600 LUT (≥300 LUT free), Fmax ≥ 50 MHz, positive
slack at the 50 MHz constraint, no arithmetic/protocol regression and no
safety/e-stop/watchdog/reset regression.

**Result: achieved in routed build `rf2_shared48`, seed 2.**
Final physical status remains **`ROUTED_NOT_PHYSICALLY_VALIDATED` /
`BLOCKED_BY_HARDWARE`** because the AX7010 cannot be programmed/accessed in
this campaign (see `PHYSICAL-RECOVERY-REPORT.md`).

| Metric | G11 opt6 (baseline risk) | risk-fast v1 (G11-OPT) | risk-fast v2 dedicated DSP | **risk-fast v2 shared DSP (`rf2_shared48`)** |
|---|---:|---:|---:|---:|
| Risk latency / II (RTL) | 64 cycles / 65 | 32 / 33 | 32 / 33 | **32 / 33** |
| Risk pipeline design | 64-cycle LFSR multiply+mod | DSP multiply + radix-4 mod | DSP time-mux scale + radix-4 mod | **same, shared 16-DSP multiplier** |
| Pack LUT | 16,948 | 17,558 | 16,638 | **16,219** |
| Routed LUT | 16,982 / 17,600 (96.49%) | not routed | **build failed placement** | **16,219 / 17,600 (92.15%)** |
| Routed FF | 7,250 | — | — | **6,657 / 35,200 (18.91%)** |
| Routed CARRY4 | 1,107 | — | — | **1,038 / 4,400 (23.59%)** |
| DSP48E1 | 48 / 80 | 64 | 64 | **48 / 80 (60.00%)** |
| BRAM | 0 | 0 | 0 | **0** |
| Fmax @ 50 MHz constraint | 52.5679 MHz | — | — | **50.8311 MHz** |
| Min period / slack | 19.023 ns / +0.977 ns | — | — | **19.673 ns / +0.327 ns** |
| Bitstream SHA-256 | `caee1b13…485a` | — | — | **`26fc44c4d55ebaa9d39e680b6d8b76d00567c93e7d0591cf975c49e8790b5089`** |
| Risk-only sim (256 pkts) | 17,187 cycles (67.14/pkt) | 35.2/pkt | not separately measured | **8,995 cycles (35.14/pkt, 1.91x)** |
| Edge sim (349 events) | 13,369 cycles | 9,529 | not separately measured | **9,529 cycles (1.40x)** |
| Physical validation | NOT_PHYSICALLY_VALIDATED | NOT_PHYSICALLY_VALIDATED | NOT_PHYSICALLY_VALIDATED | **NOT_PHYSICALLY_VALIDATED / BLOCKED_BY_HARDWARE** |

Headroom in the routed shared-DSP build: **1,381 LUT free** (7.85% of 17,600),
16 DSP free (20%), 28,543 FF free, 3,362 CARRY4 free, 120 BRAM18 free. This is
well beyond the ≥300 LUT target; routed LUT is 1,081 below the ~17,300 aim.

Hierarchy synthesis (`raw/candidates/rf2_shared48/rf2s_hier.log`) also shows the
new risk gate module is smaller than the baseline risk gate, not just faster:
`tc_risk_gate` (baseline) 1,736 primitive LUT cells / 1,471 FDRE / 236 CARRY4
vs `tc11_risk_gate_fast2` **1,442 primitive LUT cells / 750 FDRE / 168
CARRY4** (0 dedicated DSP; uses the shared core multiplier). The shared
multiplier is inferred once in `tc11_core` (16 DSP48E1 total in core; the
fixed multiplier and microprice retain 16 DSP each; exposure now uses the
shared product instead of a fourth 16-DSP multiplier).

## 2. Bottleneck and hypotheses

Measured opt6 (RTL simulation, 50 MHz PL): risk-only 67.14 cycles/pkt while
the engine itself is documented 64 cycles/65 II; the DMA/packet floor is
~13.1 cycles/pkt. The risk gate was one of the two slowest engines
(microprice ~70.1, risk ~67.1 cycles/pkt). G11-OPT's 32-cycle v1 reduced
risk-only to 35.2 cycles/pkt (1.91x) and edge to 1.40x, but increased pack
LUT to 17,558/17,600 (+581 over opt6) and DSP to 64/80, leaving no area
margin.

Hypotheses for v2:
1. The 32-cycle v1 kept two 92-bit sequential shift-add accumulators/shift
   registers for `limit*1e8` plus two wide decision-time comparators and
   duplicated wide operand registers. Time-multiplexing the already-required
   16-DSP 64x64 multiplier over three initial cycles (product, notional scale,
   exposure scale) removes both areasequential scalers and only stores a
   shared 91-bit product plus two single-bit compare flags.
2. Evaluating simple priority checks (zero/invalid, max qty, position bound,
   exposure>max_exposure) at accept shrinks stored operands and decision path,
   while preserving full 64-bit exactness.
3. The Mode B exposure unit's 16-DSP multiply is never concurrent with the
   risk gate multiplier: Mode B runs risk to completion before starting
   exposure, and Mode B blocks Mode A dispatch while active; Mode A never
   starts the exposure unit. Sharing that multiplier reduces total DSP from
   64 to 48/80, matching opt6's proven placeable DSP footprint.

## 3. Implemented RTL

New module: `g11/rtl/tc11_risk_gate_fast2.sv`
(module `tc11_risk_gate_fast2`).

Key implementation details:
- Exact 128-bit unsigned product `price*quantity`; shared 64x64 unsigned
  multiplier operands:
  - accept cycle: `price * quantity` captured into `prod_r[127:0]`;
  - busy step 0: `max_order_notional_r * 100000000` into `mul_reg[90:0]`;
  - busy step 1: `(max_exposure - exposure)_r * 100000000` into `mul_reg[90:0]`
    while registering `notional_over_r = prod_r > old mul_reg`;
  - busy step 2: register `exposure_over_r = prod_r > new mul_reg`.
  Since both limits are 64-bit, `limit*1e8 < 2^91`, so the 91-bit scaled
  register and `prod_r[127:91] | prod_r[90:0] > mul_reg` comparison are exact.
- Exact radix-4 restoring modulo for `price % price_tick` and
  `quantity % quantity_lot`, 2 bits/cycle over 32 cycles (64 dividend bits),
  each restoring step expressed as a single 66-bit subtract whose borrow is
  the MSB, avoiding separate comparator+subtractor chains. Divisor zero
  skips the check in decision priority exactly as the reference.
- At accept: `kill`, `stale`, invalid zero price/qty, `quantity > max_qty`,
  exact signed 66-bit `abs(position ± quantity) > max_position`, and
  `exposure > max_exposure` are captured into single-bit flags. Position
  arithmetic is exact: position [-2^63,2^63-1] ± unsigned 64-bit quantity
  fits signed 66 bits; |resulting| < 2^65 fits unsigned 65 bits.
- Decision priority unchanged: `kill(1) → stale(2) → invalid/zero(7) →
  tick(7) → lot(7) → max_order_qty(3) → max_notional(4) → max_position(5) →
  max_exposure(6) → accept(0)`. Exposure uses the exact cross-multiplied form
  `exposure > max_exposure || price*qty > (max_exposure-exposure)*1e8`.
- Core change: `tc11_core.sv` instantiates one core-level shared multiplier
  (`shared_mul_result = shared_mul_a * shared_mul_b`, 16 DSP48E1) muxed
  between risk operands and Mode B exposure `exp_price/exp_qty` when
  `exp_start_pulse` is asserted. `tc11_exposure_fast.sv` now receives the
  shared product at `start` instead of instantiating a second multiplier.
  Interface/build/sim/formal file lists updated to fast2.

Safety/e-stop/watchdog/reset logic in `tc11_core.sv` was not weakened; the
risk gate contract/ports and reject semantics match the baseline, and all
safety regression scenarios pass.

## 4. Verification

All verification below is RTL simulation or bounded formal, not physical.

| Check | Result | Evidence |
|---|---|---|
| Risk-fast2 standalone exact vectors | **PASS**: 50,000/50,000 (5,000 structured tick/lot/limit edge + 45,000 random full/edge-domain), 0 errors | `raw/sim/rf2s/risk_fast2_50k.log` |
| Exposure-fast exact vectors (shared product model) | **PASS**: 3,000/3,000, 0 errors | `raw/sim/rf2s/exposure_fast_3k.log` |
| Mode B accepted-candidate stress (shared multiplier/exposure path) | **PASS**: 60 events, 42 accepted, 6 rejected; output hex exact vs Python reference | `raw/sim/rf2s/modeb_accept_stress.log` |
| Full G11 core RTL suite | **PASS 20/20**: mixa, modeb, modeb_rej, edge, mixa_bp, mixa4096, modeb1024, fault, s2_norm, s2_estop, s2_estop2, s2_clear, s3_norm, s3_estop, s3_clear, s4_norm, s4_stale, s4_wd, s4_clear, s5_disabled | `raw/sim/rf2s/results.txt`, logs |
| Full-suite output digests | exact match to reference outputs (all `PASS` diffs) | `raw/sim/rf2s/` |
| Bounded formal — DMA AXI safety BMC depth 30 | **PASS** (bounded BMC; assumptions incl. producer contract) | `raw/formal/dma.log` |
| Bounded formal — core integration BMC depth 25 | **PASS** (bounded BMC; engines/exposure/DMA cutpointed) | `raw/formal/core.log` |
| Synthesis | PASS; pack 16,219 LUT, 6,657 FF, 1,038 CARRY4, 48 DSP, 0 BRAM | `raw/candidates/rf2_shared48/synth.log` |
| Place & route, seed 2 heap | **PASS**: Fmax 50.8311 MHz (min period 19.673 ns, slack +0.327 ns), 16,219 LUT, 6,657 FF, 1,038 CARRY4, 48 DSP, 0 BRAM, 1 PS7 | `raw/candidates/rf2_shared48/nextpnr.log`, `report.json` |
| Bitstream | SHA-256 `26fc44c4d55ebaa9d39e680b6d8b76d00567c93e7d0591cf975c49e8790b5089`, size 2,083,887 bytes | `raw/candidates/rf2_shared48/tc11.bit` |
| Physical validation | **NOT_PHYSICALLY_VALIDATED / BLOCKED_BY_HARDWARE** | `PHYSICAL-RECOVERY-REPORT.md` |

RTL simulation-only cycle changes vs opt6 (50 MHz PL, same testbench):
- `risk_only` 256 pkts: 17,187 → 8,995 cycles (35.14 vs 67.14 cycles/pkt,
  **1.91x**);
- single risk DMA job: 102 → 70 cycles (engine decision 64→32 cycles);
- `edge` 349 events: 13,369 → 9,529 cycles (**1.40x**);
- `mixa4096`, `modeb1024`, OFI/fixed/micro isolated: unchanged in this
  simulation (dominated by microprice/DMA; modeb1024 had 0 accepted candidates
  in this vector, no regression in outputs/cycles).
- `modeb` 80 events: 6,849 → 6,721 cycles (-128 cycles, 1.9%; 4 accepted
  candidates x 32-cycle risk-gate reduction; output digests exact).

## 5. Rejected candidate: dedicated 64-DSP fast2

`rf2_dedicated64` (fast2 with a dedicated risk 16-DSP multiplier and the
exposure unit's separate 16-DSP multiplier) passed unit vectors (10k/10k) and
the full 20-test RTL simulation, and packed at **16,638 LUT, 6,529 FF, 1,100
CARRY4, 64/80 DSP, 0 BRAM**. Full place & route with the default `heap`
placer failed before placement:

```text
ERROR: Failed to expand region (0, 0) |_> (127, 103) of 64 DSP48E1s
```

Logs retained in `raw/candidates/rf2_dedicated64/` (`pack.log`, `nextpnr.log`,
`synth.log`). It was rejected because it could not be placed/routed with the
reproducible default flow; no timing/bitstream exists. The shared-DSP design
avoids this by keeping the opt6-proven 48-DSP footprint.

## 6. Remaining caveats

- Timing margin is +0.327 ns (+0.33 ns) at 50 MHz; critical path is the
  microprice radix-4 divider (`u_microprice.rem_r` through two 65-bit
  subtract stages), not the new risk gate. A seed-3 reroute attempt to see
  placement-dependent margin failed in nextpnr region expansion for the
  48 DSPs (`ERROR: Failed to expand region ... of 48 DSP48E1s`); the verified
  seed-2 build above is retained and its logs/bitstream are preserved. This
  placer sensitivity is recorded as a remaining implementation risk; the
  committed seed-2 bitstream itself routed cleanly with positive slack.
- No physical validation, ARM CPU benchmark, power/thermal or p99.9 physical
  measurement exists; board recovery remains the gating next step.
