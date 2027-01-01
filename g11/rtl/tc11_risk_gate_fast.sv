// G11-OPT fast exact pre-trade risk gate (drop-in contract for tc_risk_gate).
//
// Priority unchanged: kill -> stale -> invalid price/qty -> tick/lot ->
// max qty -> max notional (ceil(price*qty/1e8) > limit <=> price*qty >
// limit*1e8) -> max position -> max exposure.
//
// Optimization vs baseline 64-cycle risk gate:
//   - price*quantity exact 128-bit product via DSP-inferred 64x64 multiplier
//     (16 DSP48E1) registered at accept instead of 64-cycle shift-add;
//   - tick/lot modulo via radix-4 restoring modulo (2 bits/cycle, 32 cycles)
//     instead of 64-cycle radix-2;
//   - notional/exposure limit scaling by 1e8 remains an exact 27-cycle
//     shift-add constant multiply running in parallel (fits under 32 cycles).
// Latency: 32 cycles; initiation interval: 33 cycles (out_ready=1).
`timescale 1ns/1ps
module tc11_risk_gate_fast (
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
  output reg  [7:0]         reject_code
);
  reg        busy;
  reg [4:0]  step;

  reg               side_buy_r;
  reg [63:0]        quantity_r, price_r, max_order_qty_r;
  reg signed [63:0] position_r;
  reg [63:0]        max_position_r, exposure_r, max_exposure_r;
  reg               kill_switch_r, stale_feed_r;
  reg [63:0]        price_tick_r, quantity_lot_r;

  reg [63:0] price_dividend, quantity_dividend;
  reg [63:0] rem_p, rem_q;
  reg [127:0] prod_r;

  localparam [26:0] SCALE_MASK = 27'h5F5E100;
  reg [91:0]  notional_scale_acc, notional_scale_shift;
  reg [91:0]  exposure_scale_acc, exposure_scale_shift;

  // Two binary restoring modulo steps per cycle (radix-4).
  wire [64:0] sp1 = (price_tick_r != 64'd0) ? {rem_p, price_dividend[63]} : 65'd0;
  wire        sub_p1 = (price_tick_r != 64'd0) && (sp1 >= {1'b0, price_tick_r});
  wire [63:0] rp1 = sub_p1 ? (sp1 - {1'b0, price_tick_r}) : sp1[63:0];
  wire [64:0] sp2 = (price_tick_r != 64'd0) ? {rp1, price_dividend[62]} : 65'd0;
  wire        sub_p2 = (price_tick_r != 64'd0) && (sp2 >= {1'b0, price_tick_r});
  wire [63:0] rem_p_next = sub_p2 ? (sp2 - {1'b0, price_tick_r}) : sp2[63:0];

  wire [64:0] sq1 = (quantity_lot_r != 64'd0) ? {rem_q, quantity_dividend[63]} : 65'd0;
  wire        sub_q1 = (quantity_lot_r != 64'd0) && (sq1 >= {1'b0, quantity_lot_r});
  wire [63:0] rq1 = sub_q1 ? (sq1 - {1'b0, quantity_lot_r}) : sq1[63:0];
  wire [64:0] sq2 = (quantity_lot_r != 64'd0) ? {rq1, quantity_dividend[62]} : 65'd0;
  wire        sub_q2 = (quantity_lot_r != 64'd0) && (sq2 >= {1'b0, quantity_lot_r});
  wire [63:0] rem_q_next = sub_q2 ? (sq2 - {1'b0, quantity_lot_r}) : sq2[63:0];

  wire [91:0] notional_scale_next =
    notional_scale_acc + ((step < 5'd27 && SCALE_MASK[step]) ? notional_scale_shift : 92'd0);
  wire [91:0] exposure_scale_next =
    exposure_scale_acc + ((step < 5'd27 && SCALE_MASK[step]) ? exposure_scale_shift : 92'd0);

  // Exact narrow signed arithmetic: position in [-2^63,2^63-1] plus/minus
  // unsigned 64-bit quantity stays within signed 66 bits; |resulting| < 2^65.
  wire signed [65:0] pos_ext = {{2{position_r[63]}}, position_r};
  wire signed [65:0] qty_ext = $signed({2'b00, quantity_r});
  wire signed [65:0] resulting = side_buy_r ? (pos_ext + qty_ext) : (pos_ext - qty_ext);
  wire signed [65:0] abs_resulting = resulting[65] ? -resulting : resulting;
  // notional/exposure limits are < 2^92; compare prod_r against them without
  // a full 128-bit comparator.
  wire prod_high_nonzero = |prod_r[127:92];
  wire prod_gt_notional = prod_high_nonzero || (prod_r[91:0] > notional_scale_next);
  wire prod_gt_exposure = prod_high_nonzero || (prod_r[91:0] > exposure_scale_next);

  reg       decision_accept;
  reg [7:0] decision_code;
  always @* begin
    decision_accept = 1'b0;
    decision_code   = 8'd0;
    if (kill_switch_r) begin
      decision_code = 8'd1;
    end else if (stale_feed_r) begin
      decision_code = 8'd2;
    end else if (price_r == 64'd0 || quantity_r == 64'd0) begin
      decision_code = 8'd7;
    end else if (price_tick_r != 64'd0 && rem_p_next != 64'd0) begin
      decision_code = 8'd7;
    end else if (quantity_lot_r != 64'd0 && rem_q_next != 64'd0) begin
      decision_code = 8'd7;
    end else if (quantity_r > max_order_qty_r) begin
      decision_code = 8'd3;
    end else if (prod_gt_notional) begin
      decision_code = 8'd4;
    end else if (abs_resulting > $signed({2'b00, max_position_r})) begin
      decision_code = 8'd5;
    end else if (exposure_r > max_exposure_r || prod_gt_exposure) begin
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
      side_buy_r           <= 1'b0;
      quantity_r           <= 64'd0;
      price_r              <= 64'd0;
      max_order_qty_r      <= 64'd0;
      position_r           <= 64'sd0;
      max_position_r       <= 64'd0;
      exposure_r           <= 64'd0;
      max_exposure_r       <= 64'd0;
      kill_switch_r        <= 1'b0;
      stale_feed_r         <= 1'b0;
      price_tick_r         <= 64'd0;
      quantity_lot_r       <= 64'd0;
      price_dividend       <= 64'd0;
      quantity_dividend    <= 64'd0;
      rem_p                <= 64'd0;
      rem_q                <= 64'd0;
      prod_r               <= 128'd0;
      notional_scale_acc   <= 92'd0;
      notional_scale_shift <= 92'd0;
      exposure_scale_acc   <= 92'd0;
      exposure_scale_shift <= 92'd0;
    end else begin
      if (out_valid && out_ready) out_valid <= 1'b0;
      if (in_valid && in_ready) begin
        side_buy_r           <= side_buy;
        quantity_r           <= quantity;
        price_r              <= price;
        max_order_qty_r      <= max_order_qty;
        position_r           <= position;
        max_position_r       <= max_position;
        exposure_r           <= exposure;
        max_exposure_r       <= max_exposure;
        kill_switch_r        <= kill_switch;
        stale_feed_r         <= stale_feed;
        price_tick_r         <= price_tick;
        quantity_lot_r       <= quantity_lot;
        price_dividend       <= price;
        quantity_dividend    <= quantity;
        rem_p                <= 64'd0;
        rem_q                <= 64'd0;
        prod_r               <= price * quantity;
        notional_scale_acc   <= 92'd0;
        notional_scale_shift <= {28'd0, max_order_notional};
        exposure_scale_acc   <= 92'd0;
        exposure_scale_shift <= {28'd0, (max_exposure > exposure) ? (max_exposure - exposure) : 64'd0};
        step                 <= 5'd0;
        busy                 <= 1'b1;
        accept               <= 1'b0;
        reject_code          <= 8'd0;
      end else if (busy) begin
        rem_p                <= rem_p_next;
        rem_q                <= rem_q_next;
        price_dividend       <= {price_dividend[61:0], 2'b00};
        quantity_dividend    <= {quantity_dividend[61:0], 2'b00};
        if (step < 5'd27) begin
          notional_scale_acc   <= notional_scale_next;
          exposure_scale_acc   <= exposure_scale_next;
        end
        notional_scale_shift <= notional_scale_shift << 1;
        exposure_scale_shift <= exposure_scale_shift << 1;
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
