// TradingCore four-kernel tile — top-level integration wrapper.
//
// This is block-level integration only: the four kernels share clk/rst_n and
// expose independent valid/ready channels. It is NOT a padframe, IO ring,
// package, DFT/ESD or foundry-signed die.
`timescale 1ns/1ps
module tc_top (
  input  wire               clk,
  input  wire               rst_n,

  // tc_ofi — order flow imbalance
  input  wire               ofi_in_valid,
  output wire               ofi_in_ready,
  input  wire [63:0]        ofi_bid_price,
  input  wire [63:0]        ofi_bid_qty,
  input  wire [63:0]        ofi_ask_price,
  input  wire [63:0]        ofi_ask_qty,
  output wire               ofi_out_valid,
  input  wire               ofi_out_ready,
  output wire signed [63:0] ofi_accumulator,

  // tc_microprice
  input  wire               micro_in_valid,
  output wire               micro_in_ready,
  input  wire [63:0]        micro_bid_price,
  input  wire [63:0]        micro_bid_qty,
  input  wire [63:0]        micro_ask_price,
  input  wire [63:0]        micro_ask_qty,
  output wire               micro_out_valid,
  input  wire               micro_out_ready,
  output wire [63:0]        micro_price,
  output wire               micro_div_by_zero,

  // tc_risk_gate
  input  wire               risk_in_valid,
  output wire               risk_in_ready,
  input  wire               risk_side_buy,
  input  wire [63:0]        risk_quantity,
  input  wire [63:0]        risk_price,
  input  wire [63:0]        risk_max_order_qty,
  input  wire [63:0]        risk_max_order_notional,
  input  wire signed [63:0] risk_position,
  input  wire [63:0]        risk_max_position,
  input  wire [63:0]        risk_exposure,
  input  wire [63:0]        risk_max_exposure,
  input  wire               risk_kill_switch,
  input  wire               risk_stale_feed,
  input  wire [63:0]        risk_price_tick,
  input  wire [63:0]        risk_quantity_lot,
  output wire               risk_out_valid,
  input  wire               risk_out_ready,
  output wire               risk_accept,
  output wire [7:0]         risk_reject_code,

  // tc_fixed_mul
  input  wire               mul_in_valid,
  output wire               mul_in_ready,
  input  wire signed [63:0] mul_a,
  input  wire signed [63:0] mul_b,
  output wire               mul_out_valid,
  input  wire               mul_out_ready,
  output wire signed [63:0] mul_result,
  output wire               mul_overflow
);
  tc_ofi u_ofi (
    .clk(clk), .rst_n(rst_n),
    .in_valid(ofi_in_valid), .in_ready(ofi_in_ready),
    .bid_price(ofi_bid_price), .bid_qty(ofi_bid_qty),
    .ask_price(ofi_ask_price), .ask_qty(ofi_ask_qty),
    .out_valid(ofi_out_valid), .out_ready(ofi_out_ready),
    .accumulator(ofi_accumulator)
  );

  tc_microprice u_microprice (
    .clk(clk), .rst_n(rst_n),
    .in_valid(micro_in_valid), .in_ready(micro_in_ready),
    .bid_price(micro_bid_price), .bid_qty(micro_bid_qty),
    .ask_price(micro_ask_price), .ask_qty(micro_ask_qty),
    .out_valid(micro_out_valid), .out_ready(micro_out_ready),
    .microprice(micro_price), .div_by_zero(micro_div_by_zero)
  );

  tc_risk_gate u_risk_gate (
    .clk(clk), .rst_n(rst_n),
    .in_valid(risk_in_valid), .in_ready(risk_in_ready),
    .side_buy(risk_side_buy), .quantity(risk_quantity), .price(risk_price),
    .max_order_qty(risk_max_order_qty), .max_order_notional(risk_max_order_notional),
    .position(risk_position), .max_position(risk_max_position),
    .exposure(risk_exposure), .max_exposure(risk_max_exposure),
    .kill_switch(risk_kill_switch), .stale_feed(risk_stale_feed),
    .price_tick(risk_price_tick), .quantity_lot(risk_quantity_lot),
    .out_valid(risk_out_valid), .out_ready(risk_out_ready),
    .accept(risk_accept), .reject_code(risk_reject_code)
  );

  tc_fixed_mul u_fixed_mul (
    .clk(clk), .rst_n(rst_n),
    .in_valid(mul_in_valid), .in_ready(mul_in_ready),
    .a(mul_a), .b(mul_b),
    .out_valid(mul_out_valid), .out_ready(mul_out_ready),
    .result(mul_result), .overflow(mul_overflow)
  );
endmodule
