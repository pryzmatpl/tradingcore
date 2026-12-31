/**
 * TradingCore machine-checkable interface definitions.
 *
 * This file is the host/integration contract that accompanies the RTL in
 * `asic/rtl/` and `fpga/rtl/`. It deliberately contains only values that are
 * implemented by that RTL (reject codes, kernel identifiers, top-level ports)
 * so the specification cannot claim a register block that does not exist.
 */

export const TRADINGCORE_KERNEL_IDS = {
  OFI: 0,
  MICROPRICE: 1,
  RISK_GATE: 2,
  FIXED_MUL: 3,
} as const;

export type TradingCoreKernelName = "tc_ofi" | "tc_microprice" | "tc_risk_gate" | "tc_fixed_mul";

export interface KernelIdentity {
  readonly id: number;
  readonly module: TradingCoreKernelName;
  readonly purpose: string;
}

export const TRADINGCORE_KERNELS: readonly KernelIdentity[] = [
  {
    id: TRADINGCORE_KERNEL_IDS.OFI,
    module: "tc_ofi",
    purpose: "streaming order-flow imbalance accumulator",
  },
  {
    id: TRADINGCORE_KERNEL_IDS.MICROPRICE,
    module: "tc_microprice",
    purpose: "fixed-point microprice (129-cycle restoring divider, 193-cycle non-zero latency)",
  },
  {
    id: TRADINGCORE_KERNEL_IDS.RISK_GATE,
    module: "tc_risk_gate",
    purpose: "pre-trade risk validation and reject code",
  },
  {
    id: TRADINGCORE_KERNEL_IDS.FIXED_MUL,
    module: "tc_fixed_mul",
    purpose: "signed Q32.32 multiply with half-up rounding and saturation",
  },
];

export const RISK_REJECT_CODES = [
  { code: 0, name: "OK", description: "order accepted" },
  { code: 1, name: "KILL_SWITCH", description: "kill switch engaged (highest priority)" },
  { code: 2, name: "STALE_DATA", description: "market data marked stale" },
  { code: 3, name: "MAX_ORDER_QTY", description: "quantity exceeds max_order_qty" },
  {
    code: 4,
    name: "MAX_ORDER_NOTIONAL",
    description: "price*quantity exceeds max_order_notional (fixed 1e8 notional)",
  },
  { code: 5, name: "MAX_POSITION", description: "resulting position exceeds max_position" },
  {
    code: 6,
    name: "MAX_EXPOSURE",
    description: "exposure exceeds max_exposure or exposure budget",
  },
  {
    code: 7,
    name: "INVALID_INPUT",
    description: "zero price/quantity, off-tick price or off-lot quantity",
  },
] as const;

export type RiskRejectCode = (typeof RISK_REJECT_CODES)[number]["code"];

export function rejectCodeName(code: number): string {
  return RISK_REJECT_CODES.find((entry) => entry.code === code)?.name ?? "UNKNOWN";
}

export interface PortContract {
  readonly name: string;
  readonly direction: "input" | "output";
  readonly width: number;
  readonly signed?: boolean;
}

/** Top-level four-kernel tile ports implemented by `asic/rtl/tc_top.sv`. */
export const TC_TOP_PORTS: readonly PortContract[] = [
  { name: "clk", direction: "input", width: 1 },
  { name: "rst_n", direction: "input", width: 1 },
  // tc_ofi
  { name: "ofi_in_valid", direction: "input", width: 1 },
  { name: "ofi_in_ready", direction: "output", width: 1 },
  { name: "ofi_bid_price", direction: "input", width: 64 },
  { name: "ofi_bid_qty", direction: "input", width: 64 },
  { name: "ofi_ask_price", direction: "input", width: 64 },
  { name: "ofi_ask_qty", direction: "input", width: 64 },
  { name: "ofi_out_valid", direction: "output", width: 1 },
  { name: "ofi_out_ready", direction: "input", width: 1 },
  { name: "ofi_accumulator", direction: "output", width: 64, signed: true },
  // tc_microprice
  { name: "micro_in_valid", direction: "input", width: 1 },
  { name: "micro_in_ready", direction: "output", width: 1 },
  { name: "micro_bid_price", direction: "input", width: 64 },
  { name: "micro_bid_qty", direction: "input", width: 64 },
  { name: "micro_ask_price", direction: "input", width: 64 },
  { name: "micro_ask_qty", direction: "input", width: 64 },
  { name: "micro_out_valid", direction: "output", width: 1 },
  { name: "micro_out_ready", direction: "input", width: 1 },
  { name: "micro_price", direction: "output", width: 64 },
  { name: "micro_div_by_zero", direction: "output", width: 1 },
  // tc_risk_gate
  { name: "risk_in_valid", direction: "input", width: 1 },
  { name: "risk_in_ready", direction: "output", width: 1 },
  { name: "risk_side_buy", direction: "input", width: 1 },
  { name: "risk_quantity", direction: "input", width: 64 },
  { name: "risk_price", direction: "input", width: 64 },
  { name: "risk_max_order_qty", direction: "input", width: 64 },
  { name: "risk_max_order_notional", direction: "input", width: 64 },
  { name: "risk_position", direction: "input", width: 64, signed: true },
  { name: "risk_max_position", direction: "input", width: 64 },
  { name: "risk_exposure", direction: "input", width: 64 },
  { name: "risk_max_exposure", direction: "input", width: 64 },
  { name: "risk_kill_switch", direction: "input", width: 1 },
  { name: "risk_stale_feed", direction: "input", width: 1 },
  { name: "risk_price_tick", direction: "input", width: 64 },
  { name: "risk_quantity_lot", direction: "input", width: 64 },
  { name: "risk_out_valid", direction: "output", width: 1 },
  { name: "risk_out_ready", direction: "input", width: 1 },
  { name: "risk_accept", direction: "output", width: 1 },
  { name: "risk_reject_code", direction: "output", width: 8 },
  // tc_fixed_mul
  { name: "mul_in_valid", direction: "input", width: 1 },
  { name: "mul_in_ready", direction: "output", width: 1 },
  { name: "mul_a", direction: "input", width: 64, signed: true },
  { name: "mul_b", direction: "input", width: 64, signed: true },
  { name: "mul_out_valid", direction: "output", width: 1 },
  { name: "mul_out_ready", direction: "input", width: 1 },
  { name: "mul_result", direction: "output", width: 64, signed: true },
  { name: "mul_overflow", direction: "output", width: 1 },
];
