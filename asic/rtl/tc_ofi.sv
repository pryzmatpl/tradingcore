// TradingCore streaming Order Flow Imbalance (Cont–Kukanov–Stoikov).
//   bidTerm = (bidP >= prevBidP ? bidQ : 0) - (bidP <= prevBidP ? prevBidQ : 0)
//   askTerm = (askP <= prevAskP ? askQ : 0) - (askP >= prevAskP ? prevAskQ : 0)
//   delta   = bidTerm - askTerm (0 on the first event)
// Accumulator is signed 64-bit, saturating. 128-bit intermediates prevent
// intermediate overflow; the output is the accumulator after each event.
`timescale 1ns/1ps
module tc_ofi (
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

  wire signed [127:0] bid_term =
    !has_prev ? 128'sd0 :
      ((bid_price >= prev_bid_price) ? $signed({64'd0, bid_qty}) : 128'sd0) -
      ((bid_price <= prev_bid_price) ? $signed({64'd0, prev_bid_qty}) : 128'sd0);
  wire signed [127:0] ask_term =
    !has_prev ? 128'sd0 :
      ((ask_price <= prev_ask_price) ? $signed({64'd0, ask_qty}) : 128'sd0) -
      ((ask_price >= prev_ask_price) ? $signed({64'd0, prev_ask_qty}) : 128'sd0);
  wire signed [127:0] delta = bid_term - ask_term;
  wire signed [127:0] total = $signed({{64{accumulator[63]}}, accumulator}) + delta;
  wire signed [63:0] acc_next =
    (total > 128'sd9223372036854775807) ? 64'sh7fffffffffffffff :
    (total < -128'sd9223372036854775808) ? 64'sh8000000000000000 : total[63:0];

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
