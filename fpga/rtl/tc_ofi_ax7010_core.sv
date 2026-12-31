// AX7010 FPGA implementation of the TradingCore tc_ofi contract.
// Same interface, timing, reset and bit-exact outputs as src/finance/rtl/tc_ofi.sv,
// with exact signed 66/67-bit intermediates instead of 128-bit adders to close
// the 50 MHz FPGA timing constraint (see docs/tradingcore/evidence/fpga-ax7010).
// TradingCore streaming Order Flow Imbalance (Cont–Kukanov–Stoikov).
//   bidTerm = (bidP >= prevBidP ? bidQ : 0) - (bidP <= prevBidP ? prevBidQ : 0)
//   askTerm = (askP <= prevAskP ? askQ : 0) - (askP >= prevAskP ? prevAskQ : 0)
//   delta   = bidTerm - askTerm (0 on the first event)
// Accumulator is signed 64-bit, saturating. Exact narrow intermediates:
//   bidTerm/askTerm in signed 66 bits (+/-(2^64-1)),
//   delta in signed 67 bits (+/-(2^65-2)),
//   total = sign_extend(acc,67) + delta in signed 67 bits,
// which are sufficient for the full 64-bit unsigned/64-bit signed domain
// and shortens the single-cycle FPGA critical path vs 128-bit adders.
// Output is bit-identical to the original 128-bit-intermediate formulation.
`timescale 1ns/1ps
module tc_ofi_ax7010_core (
  input  wire               clk,
  input  wire               rst_n,
  input  wire               in_valid,
  output wire               in_ready,
  input  wire [63:0]        bid_price,
  input  wire [63:0]        bid_qty,
  input  wire [63:0]        ask_price,
  input  wire [63:0]        ask_qty,
  output reg                out_valid,
  input  wire               out_ready,
  output reg  signed [63:0] accumulator
`ifdef FORMAL
  , output wire [63:0]        dbg_prev_bid_price
  , output wire [63:0]        dbg_prev_bid_qty
  , output wire [63:0]        dbg_prev_ask_price
  , output wire [63:0]        dbg_prev_ask_qty
  , output wire               dbg_has_prev
`endif
);
`ifdef FORMAL
  assign dbg_prev_bid_price = prev_bid_price;
  assign dbg_prev_bid_qty = prev_bid_qty;
  assign dbg_prev_ask_price = prev_ask_price;
  assign dbg_prev_ask_qty = prev_ask_qty;
  assign dbg_has_prev = has_prev;
`endif
  reg [63:0] prev_bid_price;
  reg [63:0] prev_bid_qty;
  reg [63:0] prev_ask_price;
  reg [63:0] prev_ask_qty;
  reg        has_prev;

  wire signed [65:0] bid_qty_ext      = $signed({2'b00, bid_qty});
  wire signed [65:0] ask_qty_ext      = $signed({2'b00, ask_qty});
  wire signed [65:0] prev_bid_qty_ext = $signed({2'b00, prev_bid_qty});
  wire signed [65:0] prev_ask_qty_ext = $signed({2'b00, prev_ask_qty});
  wire signed [65:0] bid_term =
    !has_prev ? 66'sd0 :
      ((bid_price >= prev_bid_price) ? bid_qty_ext : 66'sd0) -
      ((bid_price <= prev_bid_price) ? prev_bid_qty_ext : 66'sd0);
  wire signed [65:0] ask_term =
    !has_prev ? 66'sd0 :
      ((ask_price <= prev_ask_price) ? ask_qty_ext : 66'sd0) -
      ((ask_price >= prev_ask_price) ? prev_ask_qty_ext : 66'sd0);
  wire signed [66:0] delta = $signed({bid_term[65], bid_term}) - $signed({ask_term[65], ask_term});
  wire signed [66:0] acc_ext = {{3{accumulator[63]}}, accumulator};
  wire signed [66:0] total = acc_ext + delta;
  wire signed [63:0] acc_next =
    (total > 67'sd9223372036854775807) ? 64'sh7fffffffffffffff :
    (total < -67'sd9223372036854775808) ? 64'sh8000000000000000 : total[63:0];

  assign in_ready = !out_valid || out_ready;

  always @(posedge clk) begin
    if (!rst_n) begin
      out_valid      <= 1'b0;
      accumulator    <= 64'sd0;
      prev_bid_price <= 64'd0;
      prev_bid_qty   <= 64'd0;
      prev_ask_price <= 64'd0;
      prev_ask_qty   <= 64'd0;
      has_prev       <= 1'b0;
    end else begin
      if (out_valid && out_ready) out_valid <= 1'b0;
      if (in_valid && in_ready) begin
        accumulator    <= acc_next;
        prev_bid_price <= bid_price;
        prev_bid_qty   <= bid_qty;
        prev_ask_price <= ask_price;
        prev_ask_qty   <= ask_qty;
        has_prev       <= 1'b1;
        out_valid      <= 1'b1;
      end
    end
  end
endmodule
