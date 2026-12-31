// AX7010 FPGA core full-width operational transition proof for tc_ofi_ax7010_core.
// Checks the narrow 66/67-bit FPGA arithmetic against the explicit 128-bit
// canonical signed-saturating OFI contract for every prior state/input.
// No assumptions: every arbitrary previous state and input combination is checked
// against the explicit signed-saturating OFI contract.
`timescale 1ns/1ps
module ax7010_tc_ofi_step_formal (
  input wire clk, input wire rst_n, input wire in_valid, input wire out_ready,
  input wire [63:0] bid_price, input wire [63:0] bid_qty,
  input wire [63:0] ask_price, input wire [63:0] ask_qty
);
  wire in_ready, out_valid;
  wire signed [63:0] accumulator;
  wire [63:0] dbg_prev_bid_price, dbg_prev_bid_qty, dbg_prev_ask_price, dbg_prev_ask_qty;
  wire dbg_has_prev;
  tc_ofi_ax7010_core dut (
    .clk(clk), .rst_n(rst_n), .in_valid(in_valid), .in_ready(in_ready),
    .bid_price(bid_price), .bid_qty(bid_qty), .ask_price(ask_price), .ask_qty(ask_qty),
    .out_valid(out_valid), .out_ready(out_ready), .accumulator(accumulator),
    .dbg_prev_bid_price(dbg_prev_bid_price), .dbg_prev_bid_qty(dbg_prev_bid_qty),
    .dbg_prev_ask_price(dbg_prev_ask_price), .dbg_prev_ask_qty(dbg_prev_ask_qty),
    .dbg_has_prev(dbg_has_prev)
  );
  reg initialized = 1'b0;
  always @(posedge clk) initialized <= 1'b1;

  reg p_rst_n, p_in_valid, p_out_ready, p_in_ready;
  reg [63:0] p_bp, p_bq, p_ap, p_aq;
  reg p_ov, p_has;
  reg signed [63:0] p_acc;
  reg [63:0] p_pbp, p_pbq, p_pap, p_paq;

  always @(posedge clk) begin
    p_rst_n <= rst_n; p_in_valid <= in_valid; p_out_ready <= out_ready; p_in_ready <= in_ready;
    p_bp <= bid_price; p_bq <= bid_qty; p_ap <= ask_price; p_aq <= ask_qty;
    p_ov <= out_valid; p_acc <= accumulator; p_has <= dbg_has_prev;
    p_pbp <= dbg_prev_bid_price; p_pbq <= dbg_prev_bid_qty;
    p_pap <= dbg_prev_ask_price; p_paq <= dbg_prev_ask_qty;
  end

  reg signed [127:0] bid_term, ask_term, delta, total;
  reg signed [63:0] acc_next;
  reg e_ov, e_has;
  reg signed [63:0] e_acc;
  reg [63:0] e_pbp, e_pbq, e_pap, e_paq;

  always @* begin
    bid_term = !p_has ? 128'sd0 :
      ((p_bp >= p_pbp) ? $signed({64'd0, p_bq}) : 128'sd0) -
      ((p_bp <= p_pbp) ? $signed({64'd0, p_pbq}) : 128'sd0);
    ask_term = !p_has ? 128'sd0 :
      ((p_ap <= p_pap) ? $signed({64'd0, p_aq}) : 128'sd0) -
      ((p_ap >= p_pap) ? $signed({64'd0, p_paq}) : 128'sd0);
    delta = bid_term - ask_term;
    total = $signed({{64{p_acc[63]}}, p_acc}) + delta;
    acc_next = (total > 128'sd9223372036854775807) ? 64'sh7fffffffffffffff :
      (total < -128'sd9223372036854775808) ? 64'sh8000000000000000 : total[63:0];

    e_ov = p_ov; e_acc = p_acc; e_has = p_has;
    e_pbp = p_pbp; e_pbq = p_pbq; e_pap = p_pap; e_paq = p_paq;
    if (!p_rst_n) begin
      e_ov = 1'b0; e_acc = 64'sd0; e_has = 1'b0;
      e_pbp = 64'd0; e_pbq = 64'd0; e_pap = 64'd0; e_paq = 64'd0;
    end else begin
      if (p_ov && p_out_ready) e_ov = 1'b0;
      if (p_in_valid && p_in_ready) begin
        e_acc = acc_next; e_pbp = p_bp; e_pbq = p_bq; e_pap = p_ap; e_paq = p_aq;
        e_has = 1'b1; e_ov = 1'b1;
      end
    end
  end

  always @* begin
    if (initialized) begin
      assert (in_ready == (!out_valid || out_ready));
      assert (out_valid == e_ov);
      assert (accumulator == e_acc);
      assert (dbg_has_prev == e_has);
      assert (dbg_prev_bid_price == e_pbp);
      assert (dbg_prev_bid_qty == e_pbq);
      assert (dbg_prev_ask_price == e_pap);
      assert (dbg_prev_ask_qty == e_paq);
    end
  end
endmodule
