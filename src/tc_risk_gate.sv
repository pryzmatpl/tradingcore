// TradingCore hardware pre-trade risk gate.
// Priority: kill switch -> stale feed -> invalid price/qty -> tick/lot ->
// max qty -> max notional (price*qty/1e8 rounded up) -> max position ->
// max exposure.
// Codes: 0 OK, 1 KILL_SWITCH, 2 STALE_DATA, 3 MAX_ORDER_QTY,
//        4 MAX_ORDER_NOTIONAL, 5 MAX_POSITION, 6 MAX_EXPOSURE, 7 INVALID_INPUT.
//
// Architecture (G3): valid/ready sequential block, 64-cycle latency and
// 65-cycle initiation interval. Two
// parallel 64-cycle restoring modulo units verify price_tick/quantity_lot
// while a 64-cycle shift-add multiplier produces the exact 128-bit
// price*quantity product. Threshold cross-multiplication avoids division:
// ceil(price*qty/1e8) > limit <=> price*qty > limit*1e8.
`timescale 1ns/1ps
module tc_risk_gate (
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
`ifdef FORMAL
  , output wire               dbg_busy
  , output wire [5:0]         dbg_step
  , output wire               dbg_side_buy_r
  , output wire [63:0]        dbg_quantity_r
  , output wire [63:0]        dbg_price_r
  , output wire [63:0]        dbg_max_order_qty_r
  , output wire [63:0]        dbg_position_r
  , output wire [63:0]        dbg_max_position_r
  , output wire [63:0]        dbg_exposure_r
  , output wire [63:0]        dbg_max_exposure_r
  , output wire               dbg_kill_switch_r
  , output wire               dbg_stale_feed_r
  , output wire [63:0]        dbg_price_tick_r
  , output wire [63:0]        dbg_quantity_lot_r
  , output wire [63:0]        dbg_price_dividend
  , output wire [63:0]        dbg_quantity_dividend
  , output wire [63:0]        dbg_rem_p
  , output wire [63:0]        dbg_rem_q
  , output wire [63:0]        dbg_mul_a
  , output wire [127:0]       dbg_mul_b
  , output wire [127:0]       dbg_prod
  , output wire [91:0]        dbg_notional_scale_acc
  , output wire [91:0]        dbg_notional_scale_shift
  , output wire [91:0]        dbg_exposure_scale_acc
  , output wire [91:0]        dbg_exposure_scale_shift
`endif
);
`ifdef FORMAL
  assign dbg_busy = busy;
  assign dbg_step = step;
  assign dbg_side_buy_r = side_buy_r;
  assign dbg_quantity_r = quantity_r;
  assign dbg_price_r = price_r;
  assign dbg_max_order_qty_r = max_order_qty_r;
  assign dbg_position_r = position_r;
  assign dbg_max_position_r = max_position_r;
  assign dbg_exposure_r = exposure_r;
  assign dbg_max_exposure_r = max_exposure_r;
  assign dbg_kill_switch_r = kill_switch_r;
  assign dbg_stale_feed_r = stale_feed_r;
  assign dbg_price_tick_r = price_tick_r;
  assign dbg_quantity_lot_r = quantity_lot_r;
  assign dbg_price_dividend = price_dividend;
  assign dbg_quantity_dividend = quantity_dividend;
  assign dbg_rem_p = rem_p;
  assign dbg_rem_q = rem_q;
  assign dbg_mul_a = mul_a;
  assign dbg_mul_b = mul_b;
  assign dbg_prod = prod;
  assign dbg_notional_scale_acc = notional_scale_acc;
  assign dbg_notional_scale_shift = notional_scale_shift;
  assign dbg_exposure_scale_acc = exposure_scale_acc;
  assign dbg_exposure_scale_shift = exposure_scale_shift;
`endif
  reg        busy;
  reg [5:0]  step;

  reg               side_buy_r;
  reg [63:0]        quantity_r, price_r, max_order_qty_r;
  reg signed [63:0] position_r;
  reg [63:0]        max_position_r, exposure_r, max_exposure_r;
  reg               kill_switch_r, stale_feed_r;
  reg [63:0]        price_tick_r, quantity_lot_r;

  reg [63:0] price_dividend, quantity_dividend;
  reg [63:0] rem_p, rem_q;

  reg [63:0]  mul_a;
  reg [127:0] mul_b;
  reg [127:0] prod;
  // Sequential constant multiplication by 100000000 (1e8): 1e8 = 0x5F5E100,
  // 12 set bits. The 64-cycle busy window computes both threshold products
  // with shift-add registers instead of combinational multipliers.
  localparam [26:0] SCALE_MASK = 27'h5F5E100;
  reg [91:0]  notional_scale_acc;
  reg [91:0]  notional_scale_shift;
  reg [91:0]  exposure_scale_acc;
  reg [91:0]  exposure_scale_shift;

  wire [64:0] sp = (price_tick_r != 64'd0) ? {rem_p[63:0], price_dividend[63]} : 65'd0;
  wire [64:0] sq = (quantity_lot_r != 64'd0) ? {rem_q[63:0], quantity_dividend[63]} : 65'd0;
  wire        sub_p = (price_tick_r != 64'd0) && (sp >= {1'b0, price_tick_r});
  wire        sub_q = (quantity_lot_r != 64'd0) && (sq >= {1'b0, quantity_lot_r});
  wire [64:0] rem_p_next = sub_p ? (sp - {1'b0, price_tick_r}) : sp;
  wire [64:0] rem_q_next = sub_q ? (sq - {1'b0, quantity_lot_r}) : sq;

  wire [127:0] prod_next = prod + (mul_a[0] ? mul_b : 128'd0);
  wire [91:0]  notional_scale_next =
    notional_scale_acc + ((step < 6'd27 && SCALE_MASK[step[4:0]]) ? notional_scale_shift : 92'd0);
  wire [91:0]  exposure_scale_next =
    exposure_scale_acc + ((step < 6'd27 && SCALE_MASK[step[4:0]]) ? exposure_scale_shift : 92'd0);

  wire signed [127:0] resulting =
    side_buy_r
      ? ($signed({{64{position_r[63]}}, position_r}) + $signed({64'd0, quantity_r}))
      : ($signed({{64{position_r[63]}}, position_r}) - $signed({64'd0, quantity_r}));
  wire signed [127:0] abs_resulting = (resulting < 0) ? -resulting : resulting;
  wire [127:0] notional_limit_scaled = {36'd0, notional_scale_next};
  wire [127:0] exposure_limit_scaled = {36'd0, exposure_scale_next};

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
    end else if (price_tick_r != 64'd0 && rem_p_next != 65'd0) begin
      decision_code = 8'd7;
    end else if (quantity_lot_r != 64'd0 && rem_q_next != 65'd0) begin
      decision_code = 8'd7;
    end else if (quantity_r > max_order_qty_r) begin
      decision_code = 8'd3;
    end else if (prod_next > notional_limit_scaled) begin
      decision_code = 8'd4;
    end else if (abs_resulting > $signed({64'd0, max_position_r})) begin
      decision_code = 8'd5;
    end else if (exposure_r > max_exposure_r || prod_next > exposure_limit_scaled) begin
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
      step                 <= 6'd0;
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
      mul_a                <= 64'd0;
      mul_b                <= 128'd0;
      prod                 <= 128'd0;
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
        mul_a                <= price;
        mul_b                <= {64'd0, quantity};
        prod                 <= 128'd0;
        notional_scale_acc   <= 92'd0;
        notional_scale_shift <= {28'd0, max_order_notional};
        exposure_scale_acc   <= 92'd0;
        exposure_scale_shift <= {28'd0, (max_exposure > exposure) ? (max_exposure - exposure) : 64'd0};
        step                 <= 6'd0;
        busy                 <= 1'b1;
        accept               <= 1'b0;
        reject_code          <= 8'd0;
      end else if (busy) begin
        rem_p             <= rem_p_next[63:0];
        rem_q             <= rem_q_next[63:0];
        price_dividend    <= {price_dividend[62:0], 1'b0};
        quantity_dividend <= {quantity_dividend[62:0], 1'b0};
        prod              <= prod_next;
        mul_a             <= mul_a >> 1;
        mul_b             <= mul_b << 1;
        if (step < 6'd27) begin
          notional_scale_acc   <= notional_scale_next;
          exposure_scale_acc   <= exposure_scale_next;
        end
        notional_scale_shift <= notional_scale_shift << 1;
        exposure_scale_shift <= exposure_scale_shift << 1;

        if (step == 6'd63) begin
          accept      <= decision_accept;
          reject_code <= decision_code;
          out_valid   <= 1'b1;
          busy        <= 1'b0;
          step        <= 6'd0;
        end else begin
          step <= step + 6'd1;
        end
      end
    end
  end
endmodule
