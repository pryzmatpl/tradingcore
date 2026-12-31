/**
 * TradingCore — normative, machine-checkable specification.
 *
 * The human-readable half lives in `spec/tradingcore-microarchitecture-spec.md`.
 * This module owns the constants and claim tiers that tests and the release
 * gate evaluator read, so prose and code cannot drift silently.
 *
 * What this module is not: it is not RTL, not a golden-vector generator, not
 * an implementation of the OpenLane flow, and not a tape-out claim. Every
 * claim carries its `EnvelopeTier`; an absent artefact stays absent.
 */

import { type ClaimRecord, validateClaimRecord } from "./tiers.js";
import {
  RISK_REJECT_CODES,
  TC_TOP_PORTS,
  TRADINGCORE_KERNELS,
  type KernelIdentity,
  type PortContract,
} from "./tradingcore-registers.js";

export {
  RISK_REJECT_CODES,
  TC_TOP_PORTS,
  TRADINGCORE_KERNELS,
  rejectCodeName,
  type KernelIdentity,
  type PortContract,
  type RiskRejectCode,
} from "./tradingcore-registers.js";

export const TRADINGCORE_SPEC_VERSION = "tradingcore.spec/v1";

export const TRADINGCORE_FIXED_POINT = {
  /** Fixed-point representation on ports and in the software reference. */
  scale: 100_000_000n,
  decimals: 8,
  q32_32: {
    totalBits: 64,
    integerBits: 31,
    fractionBits: 32,
    signed: true,
    rounding: "half-up (add 2^31 then arithmetic right shift 32)",
    saturation: "INT64_MAX / INT64_MIN with overflow flag",
  },
  priceQuantity: {
    totalBits: 64,
    signed: false,
    decimals: 8,
  },
} as const;

export interface KernelSpec {
  readonly module: KernelIdentity["module"];
  readonly id: number;
  readonly purpose: string;
  /** Maximum handshake cycles from accepted input to presented output. */
  readonly latencyCycles: { readonly min: number; readonly max: number; readonly note: string };
  readonly inputs: readonly string[];
  readonly outputs: readonly string[];
  readonly equations: readonly string[];
  readonly source: string;
}

export const TRADINGCORE_KERNEL_SPECS: readonly KernelSpec[] = [
  {
    module: "tc_ofi",
    id: 0,
    purpose: "streaming order-flow imbalance accumulator",
    latencyCycles: { min: 1, max: 1, note: "single-cycle valid/ready accumulator update" },
    inputs: ["bid_price", "bid_qty", "ask_price", "ask_qty"],
    outputs: ["accumulator"],
    equations: [
      "first event: delta = 0",
      "bidTerm = (bidP >= prevBidP ? bidQ : 0) - (bidP <= prevBidP ? prevBidQ : 0)",
      "askTerm = (askP <= prevAskP ? askQ : 0) - (askP >= prevAskP ? prevAskQ : 0)",
      "delta = bidTerm - askTerm; accumulator = saturating_signed64(accumulator + delta)",
    ],
    source: "src/tc_ofi.sv",
  },
  {
    module: "tc_microprice",
    id: 1,
    purpose: "fixed-point microprice",
    latencyCycles: {
      min: 1,
      max: 193,
      note: "1 cycle for zero denominator; 64-cycle exact 129-bit numerator + 129-cycle restoring divider for non-zero denominator (II 194)",
    },
    inputs: ["bid_price", "bid_qty", "ask_price", "ask_qty"],
    outputs: ["microprice", "div_by_zero"],
    equations: [
      "denom = bidQ + askQ",
      "denom == 0: microprice = 0, div_by_zero = 1",
      "otherwise microprice = round_half_up((bidP*askQ + askP*bidQ) / denom)",
    ],
    source: "src/tc_microprice.sv",
  },
  {
    module: "tc_risk_gate",
    id: 2,
    purpose: "pre-trade risk validation",
    latencyCycles: {
      min: 64,
      max: 65,
      note: "two parallel 64-cycle restoring modulo checks then rule decision/output",
    },
    inputs: [
      "side_buy",
      "quantity",
      "price",
      "max_order_qty",
      "max_order_notional",
      "position",
      "max_position",
      "exposure",
      "max_exposure",
      "kill_switch",
      "stale_feed",
      "price_tick",
      "quantity_lot",
    ],
    outputs: ["accept", "reject_code"],
    equations: [
      "priority: kill_switch (1) -> stale_feed (2) -> invalid/zero/off-tick/off-lot (7) -> max_order_qty (3) -> max_order_notional (4) -> max_position (5) -> max_exposure (6) -> OK (0)",
      "notional/exposure compare cross-multiplied by 1e8: price*qty > limit*1e8",
    ],
    source: "src/tc_risk_gate.sv",
  },
  {
    module: "tc_fixed_mul",
    id: 3,
    purpose: "signed Q32.32 multiply",
    latencyCycles: { min: 64, max: 64, note: "64-cycle iterative radix-2 multiplier, 65-cycle initiation interval; saturation/overflow at output" },
    inputs: ["a", "b"],
    outputs: ["result", "overflow"],
    equations: [
      "product = signed64(a) * signed64(b)",
      "rounded = (product + 2^31) >>> 32",
      "saturate to INT64_MAX/MIN and set overflow when out of signed 64-bit range",
    ],
    source: "src/tc_fixed_mul.sv",
  },
];

export interface TradingCoreClaim extends ClaimRecord {
  readonly id: string;
}

/**
 * The honesty surface of this release tree. Paths are relative to the
 * repository root.
 */
export const TRADINGCORE_CLAIMS: readonly TradingCoreClaim[] = [
  {
    id: "rtl.simulation",
    subject: "RTL deterministic vector simulation (4 kernels)",
    tier: "measured",
    artefact: "evidence/rtl/rtl-iverilog-sim.log",
    tool: "iverilog 12 in ghcr.io/tinytapeout/openlane2:ihp-v3.0.0.dev23",
    note: "63 deterministic checks, 0 failures; simulation only, not silicon.",
  },
  {
    id: "rtl.randomized",
    subject: "RTL randomized regression (4 kernels)",
    tier: "measured",
    artefact: "evidence/rtl/rtl-random-iverilog-sim.log",
    tool: "iverilog 12",
    note: "416 randomized checks covering overflow/saturation/div-zero/reject codes; bounded to generated vectors.",
  },
  {
    id: "rtl.formal",
    subject: "RTL bounded formal proofs (5 harnesses) + step proofs",
    tier: "measured",
    artefact: "evidence/rtl/rtl-formal.log",
    tool: "SymbiYosys + bitwuzla",
    note: "Bounded control proofs plus no-assumption step proofs and Z3 arithmetic lemmas; not an unbounded monolithic RTL-vs-software proof.",
  },
  {
    id: "rtl.synthesis",
    subject: "RTL Yosys synthesis + Verilator lint (4 kernels)",
    tier: "measured",
    artefact: "evidence/rtl/rtl-yosys-synth.log",
    tool: "Yosys 0.46 + Verilator 5.018",
    note: "Synthesizability and lint measured; no timing/power claim.",
  },
  {
    id: "fpga.simulation",
    subject: "AX7010 FPGA lane host/JTAG simulation and core equivalence",
    tier: "measured",
    artefact: "fpga/evidence/sim/ax7010-sim.log",
    tool: "iverilog 12 + Verilator 5.018 (pinned openlane2 image)",
    note: "7/7 host BSCAN top checks, 31489 cycle-by-cycle equivalence checks (216 fixed_mul ops, 761 OFI events), Verilator lint pass.",
  },
  {
    id: "fpga.formal",
    subject: "AX7010 FPGA core no-assumption transition proofs + Z3 transformation proofs",
    tier: "measured",
    artefact: "fpga/evidence/formal/ax7010-formal.log",
    tool: "SymbiYosys 0.46 + bitwuzla; Z3 5.5.0",
    note: "ax7010_tc_fixed_mul_step and ax7010_tc_ofi_step PROVED; 9/9 Z3 lemmas PROVED (folded rounding + exact 66/67-bit OFI bounds).",
  },
  {
    id: "fpga.hardware",
    subject: "AX7010 physical FPGA validation of all four TradingCore kernels via JTAG top",
    tier: "measured",
    artefact: "fpga/evidence/results.json",
    tool: "Yosys 0.71 + nextpnr-xilinx/openXC7 + prjxray + openFPGALoader (JTAG-HS2)",
    note: "82/82 hardware checks, 0 failures; measured 50.0548 MHz; routed 52.96 MHz at 50 MHz; bitstream SHA-256 a49ec23b1d1714c97a10084d869e11015350a987718e14eac4b3a6dff3043b80. Kernel-scoped JTAG top; power/throughput/soak NOT measured.",
  },
  {
    id: "asic.top_integration_rtl",
    subject: "tc_top four-kernel integration simulation + generic Yosys synthesis",
    tier: "measured",
    artefact: "asic/evidence/tb-top.log",
    tool: "iverilog 12 + Yosys 0.46",
    note: "Block-level RTL integration only (15 simulation checks; 23,745 generic cells synthesized, 204 MB peak); not a routed top-level die or package.",
  },
  {
    id: "asic.block_physical",
    subject: "OpenLane pre-silicon block GDSII for all four kernels on IHP SG13G2",
    tier: "measured",
    artefact: "asic/gds/MANIFEST.json",
    tool: "OpenLane 3 Classic + IHP SG13G2 open PDK (pre-silicon, pinned openlane2 image)",
    note: "Block-level GDSII in asic/gds/: 0 Magic/KLayout DRC, 0 LVS, 0 antenna, 0 XOR, positive setup slack at 50 MHz. Pre-silicon open PDK only; no top-level routed die, foundry sign-off or silicon. No SKY130 run.",
  },
  {
    id: "asic.top_level",
    subject: "Top-level routed die with padframe/IO/power ring/package",
    tier: "absent",
    artefact: null,
    tool: null,
    note: "Only block-level RTL/top integration exists; no top-level OpenLane run, padframe, package or ESD sign-off.",
  },
  {
    id: "foundry.signoff",
    subject: "Foundry-qualified DRC/LVS/antenna/IR-EM sign-off",
    tier: "absent",
    artefact: null,
    tool: null,
    note: "No foundry PDK/NDA/sign-off decks; IHP open-PDK templates are pre-silicon only.",
  },
  {
    id: "silicon.fabrication",
    subject: "Mask generation, shuttle order, wafer fabrication, post-silicon bring-up",
    tier: "absent",
    artefact: null,
    tool: null,
    note: "No foundry order, mask set or fabricated silicon exists; the pre-silicon ASIC lane is not tapeout.",
  },
];

for (const claim of TRADINGCORE_CLAIMS) validateClaimRecord(claim);

export function kernelSpec(module: KernelIdentity["module"]): KernelSpec {
  const found = TRADINGCORE_KERNEL_SPECS.find((k) => k.module === module);
  if (!found) throw new RangeError(`unknown TradingCore kernel ${module}`);
  return found;
}

export function specSummary(): {
  version: string;
  kernels: readonly KernelSpec[];
  riskCodes: typeof RISK_REJECT_CODES;
  topPorts: readonly PortContract[];
  claims: readonly TradingCoreClaim[];
} {
  return {
    version: TRADINGCORE_SPEC_VERSION,
    kernels: TRADINGCORE_KERNEL_SPECS,
    riskCodes: RISK_REJECT_CODES,
    topPorts: TC_TOP_PORTS,
    claims: TRADINGCORE_CLAIMS,
  };
}
