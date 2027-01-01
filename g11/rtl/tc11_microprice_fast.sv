// G11-OPT fast exact microprice (drop-in contract for tc_microprice).
//
//   microprice = round_half_up((bidP*askQ + askP*bidQ) / (bidQ + askQ))
//   division by zero => value 0, div_by_zero = 1 (1-cycle response)
//
// Optimization vs baseline tc_microprice (193-cycle multiply+divide, II 194):
//   - one time-multiplexed 64x64 unsigned DSP-inferred multiplier (16
//     DSP48E1) computes the two exact products on consecutive cycles instead
//     of a 64-cycle shift-add loop;
//   - exact radix-4 restoring divider (2 quotient bits/cycle, 65 cycles for
//     the 130-bit padded 129-bit numerator) instead of a 129-cycle radix-2
//     loop;
//   - same exact half-up rounding (2*remainder >= denominator) and same full
//     64-bit input-domain contract.
// Latency for non-zero denominator: 67 cycles; initiation interval: 68 cycles.
`timescale 1ns/1ps
module tc11_microprice_fast (
  input  wire        clk,
  input  wire        rst_n,
  input  wire        in_valid,
  output wire        in_ready,
  input  wire [63:0] bid_price,
  input  wire [63:0] bid_qty,
  input  wire [63:0] ask_price,
  input  wire [63:0] ask_qty,
  output reg         out_valid,
  input  wire        out_ready,
  output reg  [63:0] microprice,
  output reg         div_by_zero
);
  localparam [1:0] S_IDLE = 2'd0, S_MUL2 = 2'd1, S_SUM = 2'd2, S_DIV = 2'd3;

  reg [1:0]   state;
  reg [6:0]   div_step;
  reg [63:0]  ap_r, bq_r;
  reg [64:0]  den_r;
  reg [127:0] p1_r, prod_r;
  reg [129:0] dividend_r;
  reg [64:0]  rem_r;
  reg [63:0]  q_r;

  wire [64:0] denom_in = {1'b0, bid_qty} + {1'b0, ask_qty};
  // One shared 64x64 unsigned multiplier: product 1 is captured on the
  // accept edge from the raw inputs; product 2 is captured on the next cycle
  // from the latched ask_price/bid_qty operands.
  wire [63:0] mul_a = (state == S_IDLE) ? bid_price : ap_r;
  wire [63:0] mul_b = (state == S_IDLE) ? ask_qty : bq_r;
  wire [127:0] prod_comb = mul_a * mul_b;
  wire [128:0] num_sum = {1'b0, p1_r} + {1'b0, prod_r};

  // Two radix-2 restoring steps per cycle (radix-4).
  wire [65:0] rs1 = {rem_r[64:0], dividend_r[129]};
  wire        sub1 = (rs1 >= {1'b0, den_r});
  wire [64:0] r1 = sub1 ? (rs1 - {1'b0, den_r}) : rs1[64:0];
  wire [65:0] rs2 = {r1, dividend_r[128]};
  wire        sub2 = (rs2 >= {1'b0, den_r});
  wire [64:0] r2 = sub2 ? (rs2 - {1'b0, den_r}) : rs2[64:0];
  wire [63:0] qn = {q_r[61:0], sub1, sub2};

  wire [65:0] twice_rem = {r2, 1'b0};
  wire        round_up = (twice_rem >= {1'b0, den_r});
  wire [63:0] rounded_out = qn + {63'd0, round_up};

  assign in_ready = (state == S_IDLE) && (!out_valid || out_ready);

  always @(posedge clk) begin
    if (!rst_n) begin
      state        <= S_IDLE;
      div_step     <= 7'd0;
      ap_r         <= 64'd0;
      bq_r         <= 64'd0;
      p1_r         <= 128'd0;
      prod_r       <= 128'd0;
      den_r        <= 65'd0;
      dividend_r   <= 130'd0;
      rem_r        <= 65'd0;
      q_r          <= 64'd0;
      out_valid    <= 1'b0;
      microprice   <= 64'd0;
      div_by_zero  <= 1'b0;
    end else begin
      if (out_valid && out_ready) out_valid <= 1'b0;

      if (in_valid && in_ready) begin
        if (denom_in == 65'd0) begin
          microprice  <= 64'd0;
          div_by_zero <= 1'b1;
          out_valid   <= 1'b1;
          state       <= S_IDLE;
        end else begin
          prod_r      <= prod_comb; // p1 = bid_price * ask_qty
          ap_r        <= ask_price;
          bq_r        <= bid_qty;
          den_r       <= denom_in;
          div_by_zero <= 1'b0;
          state       <= S_MUL2;
        end
      end else if (state == S_MUL2) begin
        p1_r   <= prod_r;
        prod_r <= prod_comb; // p2 = ask_price_r * bid_qty_r
        state  <= S_SUM;
      end else if (state == S_SUM) begin
        dividend_r <= {1'b0, num_sum};
        rem_r      <= 65'd0;
        q_r        <= 64'd0;
        div_step   <= 7'd0;
        state      <= S_DIV;
      end else if (state == S_DIV) begin
        rem_r      <= r2;
        q_r        <= qn;
        dividend_r <= {dividend_r[127:0], 2'b00};
        if (div_step == 7'd64) begin
          microprice  <= rounded_out;
          div_by_zero <= 1'b0;
          out_valid   <= 1'b1;
          state       <= S_IDLE;
          div_step    <= 7'd0;
        end else begin
          div_step <= div_step + 7'd1;
        end
      end
    end
  end
endmodule
