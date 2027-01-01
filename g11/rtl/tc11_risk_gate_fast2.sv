// G11-OPT6-RECOVERY risk-fast v2 (exact drop-in contract for tc_risk_gate).
//
// Priority/contract unchanged: kill -> stale -> invalid price/qty ->
// tick/lot -> max qty -> max notional (ceil(price*qty/1e8) > limit <=>
// price*qty > limit*1e8) -> max position -> max exposure.
//
// Area/performance changes vs tc11_risk_gate_fast:
//   - exact 128-bit price*quantity product uses the same 16 DSP48E1 inferred
//     64x64 multiplier, time-multiplexed on the following two cycles to
//     compute max_order_notional*1e8 and (max_exposure-exposure)*1e8;
//   - removes the two 92-bit sequential shift-add accumulators/shift regs and
//     the wide 128-bit decision-time limit comparators (only one shared
//     91-bit product register and two registered compare flags remain);
//   - tick/lot modulo still runs exact radix-4 restoring (2 bits/cycle,
//     32 cycles), written as one subtractor per restoring step;
//   - simple checks (zero/invalid, qty > max_qty, position bound, exposure
//     bound) are evaluated at accept and stored as single-bit flags so the
//     large input operand registers are not duplicated.
// Latency: 32 cycles; initiation interval: 33 cycles (out_ready=1).
`timescale 1ns/1ps
module tc11_risk_gate_fast2 (
  input  wire               clk,
  input  wire               rst_n,
  input  wire               in_valid,
  output wire               in_ready,
  input  wire               side_buy,
  input  wire [63:0]        quantity,
  input  wire [63:0]        price,
  input  wire [63:0]        max_order_qty,
  input  wire [63:0]        max_order_notional,
  input  wire signed [63:0] position,
  input  wire [63:0]        max_position,
  input  wire [63:0]        exposure,
  input  wire [63:0]        max_exposure,
  input  wire               kill_switch,
  input  wire               stale_feed,
  input  wire [63:0]        price_tick,
  input  wire [63:0]        quantity_lot,
  output reg                out_valid,
  input  wire               out_ready,
  output reg                accept,
  output reg  [7:0]         reject_code,
  // Shared 64x64 unsigned multiplier operands (product returned combinational
  // by the core-level shared multiplier; never shared concurrently with the
  // Mode B exposure start pulse).
  output wire [63:0]        mul_a,
  output wire [63:0]        mul_b,
  input  wire [127:0]       mul_result
);
  localparam [63:0] SCALE_1E8 = 64'd100000000;

  reg        busy;
  reg [4:0]  step;

  reg        kill_r, stale_r;
  reg        invalid_zero_r;
  reg        qty_gt_max_r;
  reg        pos_over_r;
  reg        exp_over_r;
  reg        notional_over_r, exposure_over_r;

  reg [63:0] price_div_r, qty_div_r;
  reg [63:0] rem_p, rem_q;
  reg [63:0] price_tick_r, quantity_lot_r;
  reg [63:0] max_notional_r, exp_diff_r;
  reg [127:0] prod_r;
  reg [90:0]  mul_reg;

  // Shared 64x64 unsigned multiplier (instantiated once in the core):
  //   accept cycle : price * quantity
  //   step 0       : max_order_notional * 1e8
  //   step 1       : (max_exposure - exposure) * 1e8 (when positive)
  wire accept_now = in_valid && in_ready;
  assign mul_a = accept_now ? price :
                 ((busy && (step == 5'd0)) ? max_notional_r : exp_diff_r);
  assign mul_b = accept_now ? quantity : SCALE_1E8;

  // Two exact radix-4 restoring modulo steps per cycle.  Each restoring step
  // is written as one subtraction: the MSB of the 66-bit difference is the
  // borrow flag, and the low 64 bits are the remainder when no borrow.
  wire [64:0] sp1 = {rem_p, price_div_r[63]};
  wire [65:0] dp1 = {1'b0, sp1} - {2'b00, price_tick_r};
  wire        sub_p1 = ~dp1[65];
  wire [63:0] rp1 = sub_p1 ? dp1[63:0] : sp1[63:0];
  wire [64:0] sp2 = {rp1, price_div_r[62]};
  wire [65:0] dp2 = {1'b0, sp2} - {2'b00, price_tick_r};
  wire        sub_p2 = ~dp2[65];
  wire [63:0] rem_p_next = sub_p2 ? dp2[63:0] : sp2[63:0];

  wire [64:0] sq1 = {rem_q, qty_div_r[63]};
  wire [65:0] dq1 = {1'b0, sq1} - {2'b00, quantity_lot_r};
  wire        sub_q1 = ~dq1[65];
  wire [63:0] rq1 = sub_q1 ? dq1[63:0] : sq1[63:0];
  wire [64:0] sq2 = {rq1, qty_div_r[62]};
  wire [65:0] dq2 = {1'b0, sq2} - {2'b00, quantity_lot_r};
  wire        sub_q2 = ~dq2[65];
  wire [63:0] rem_q_next = sub_q2 ? dq2[63:0] : sq2[63:0];

  // Exact narrow signed position check at accept:
  // position in [-2^63, 2^63-1] +/- unsigned 64-bit quantity stays in signed
  // 66 bits; |resulting| < 2^65 fits unsigned 65 bits.
  wire signed [65:0] pos_ext = {{2{position[63]}}, position};
  wire signed [65:0] qty_ext = $signed({2'b00, quantity});
  wire signed [65:0] resulting = side_buy ? (pos_ext + qty_ext) : (pos_ext - qty_ext);
  wire [65:0] abs_resulting = resulting[65] ? (~resulting + 66'd1) : resulting;
  wire pos_over_now = abs_resulting > {2'b00, max_position};

  // Compare 128-bit product against the 91-bit scaled limit (product high
  // bits above bit 90, if any, make the product strictly larger).
  wire prod_gt_mul = (|prod_r[127:91]) || (prod_r[90:0] > mul_reg);

  reg       decision_accept;
  reg [7:0] decision_code;
  always @* begin
    decision_accept = 1'b0;
    decision_code   = 8'd0;
    if (kill_r) begin
      decision_code = 8'd1;
    end else if (stale_r) begin
      decision_code = 8'd2;
    end else if (invalid_zero_r) begin
      decision_code = 8'd7;
    end else if (price_tick_r != 64'd0 && rem_p_next != 64'd0) begin
      decision_code = 8'd7;
    end else if (quantity_lot_r != 64'd0 && rem_q_next != 64'd0) begin
      decision_code = 8'd7;
    end else if (qty_gt_max_r) begin
      decision_code = 8'd3;
    end else if (notional_over_r) begin
      decision_code = 8'd4;
    end else if (pos_over_r) begin
      decision_code = 8'd5;
    end else if (exp_over_r || exposure_over_r) begin
      decision_code = 8'd6;
    end else begin
      decision_accept = 1'b1;
      decision_code   = 8'd0;
    end
  end

  assign in_ready = !busy && (!out_valid || out_ready);

  always @(posedge clk) begin
    if (!rst_n) begin
      busy                 <= 1'b0;
      step                 <= 5'd0;
      out_valid            <= 1'b0;
      accept               <= 1'b0;
      reject_code          <= 8'd0;
      kill_r               <= 1'b0;
      stale_r              <= 1'b0;
      invalid_zero_r       <= 1'b0;
      qty_gt_max_r         <= 1'b0;
      pos_over_r           <= 1'b0;
      exp_over_r           <= 1'b0;
      notional_over_r      <= 1'b0;
      exposure_over_r      <= 1'b0;
      price_div_r          <= 64'd0;
      qty_div_r            <= 64'd0;
      rem_p                <= 64'd0;
      rem_q                <= 64'd0;
      price_tick_r         <= 64'd0;
      quantity_lot_r       <= 64'd0;
      max_notional_r       <= 64'd0;
      exp_diff_r           <= 64'd0;
      prod_r               <= 128'd0;
      mul_reg              <= 91'd0;
    end else begin
      if (out_valid && out_ready) out_valid <= 1'b0;

      if (accept_now) begin
        kill_r          <= kill_switch;
        stale_r         <= stale_feed;
        invalid_zero_r  <= (price == 64'd0) || (quantity == 64'd0);
        qty_gt_max_r    <= (quantity > max_order_qty);
        pos_over_r      <= pos_over_now;
        exp_over_r      <= (exposure > max_exposure);
        price_div_r     <= price;
        qty_div_r       <= quantity;
        rem_p           <= 64'd0;
        rem_q           <= 64'd0;
        price_tick_r    <= price_tick;
        quantity_lot_r  <= quantity_lot;
        max_notional_r  <= max_order_notional;
        exp_diff_r      <= (max_exposure > exposure) ? (max_exposure - exposure) : 64'd0;
        prod_r          <= mul_result;
        notional_over_r <= 1'b0;
        exposure_over_r <= 1'b0;
        step            <= 5'd0;
        busy            <= 1'b1;
        accept          <= 1'b0;
        reject_code     <= 8'd0;
      end else if (busy) begin
        price_div_r <= {price_div_r[61:0], 2'b00};
        qty_div_r   <= {qty_div_r[61:0], 2'b00};
        rem_p       <= rem_p_next;
        rem_q       <= rem_q_next;
        if (step == 5'd0) begin
          mul_reg <= mul_result[90:0];
        end else if (step == 5'd1) begin
          notional_over_r <= prod_gt_mul;
          mul_reg         <= mul_result[90:0];
        end else if (step == 5'd2) begin
          exposure_over_r <= prod_gt_mul;
        end
        if (step == 5'd31) begin
          accept      <= decision_accept;
          reject_code <= decision_code;
          out_valid   <= 1'b1;
          busy        <= 1'b0;
          step        <= 5'd0;
        end else begin
          step <= step + 5'd1;
        end
      end
    end
  end
endmodule
