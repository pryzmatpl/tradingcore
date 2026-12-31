// TradingCore microprice — 64-bit unsigned fixed-point (1e-8 scale).
//   microprice = round_half_up((bidP*askQ + askP*bidQ) / (bidQ + askQ))
// Division by zero yields value 0 with div_by_zero = 1.
//
// Architecture (G4): 64-cycle shift-add exact 129-bit weighted numerator
// (maximum value (2^64-1)*2*(2^64-1) < 2^129, no 128-bit wrap) followed by a
// 129-cycle sequential restoring divider. Non-zero-denominator latency is
// 193 cycles, initiation interval 194 cycles (257,732 ops/s at 50 MHz).
// Zero-denominator requests complete in 1 cycle on the request edge.
// The mathematical contract is exact for the full 64-bit unsigned input domain:
// weighted numerator N = bidP*askQ + askP*bidQ (exact 129-bit), D = bidQ+askQ
// (exact 65-bit), result = floor((N + floor(D/2)) / D) = round_half_up(N/D)
// (64-bit result; guaranteed <= max(bidP, askP) <= 2^64-1).
`timescale 1ns/1ps
module tc_microprice (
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
`ifdef FORMAL
  , output wire        dbg_busy
  , output wire        dbg_phase
  , output wire [5:0]  dbg_mul_step
  , output wire [7:0]  dbg_div_step
  , output wire [127:0] dbg_m1
  , output wire [127:0] dbg_m2
  , output wire [63:0] dbg_q1
  , output wire [63:0] dbg_q2
  , output wire [128:0] dbg_acc
  , output wire [128:0] dbg_dividend
  , output wire [63:0] dbg_quotient
  , output wire [64:0] dbg_den
  , output wire [64:0] dbg_rem
`endif
);
  localparam PHASE_MUL = 1'b0;
  localparam PHASE_DIV = 1'b1;

  reg         busy;
  reg         phase;
  reg [5:0]   mul_step;
  reg [7:0]   div_step;
  reg [127:0] m1, m2;
  reg [63:0]  q1, q2;
  reg [128:0] acc;

  reg [128:0] dividend;
  reg [63:0]  quotient;
  reg [64:0]  den;
  reg [64:0]  rem;

  wire [64:0]  denom_in = {1'b0, bid_qty} + {1'b0, ask_qty};

  wire [128:0] addend1 = q1[0] ? {1'b0, m1} : 129'd0;
  wire [128:0] addend2 = q2[0] ? {1'b0, m2} : 129'd0;
  wire [128:0] acc_next = acc + addend1 + addend2;

  wire [65:0]  shifted_rem = {rem[64:0], dividend[128]};
  wire         subtract = shifted_rem >= {1'b0, den};
  wire [64:0]  rem_diff = shifted_rem[64:0] - den;
  wire [64:0]  rem_next = subtract ? rem_diff : shifted_rem[64:0];
  wire [63:0]  q_shift = quotient << 1;
  wire [63:0]  qn = q_shift | {63'd0, subtract};
  wire [65:0]  twice_rem = {rem_next, 1'b0};
  wire         round_up = twice_rem >= {1'b0, den};
  wire [63:0]  rounded_out = qn + {63'd0, round_up};

  assign in_ready = !busy && (!out_valid || out_ready);

`ifdef FORMAL
  assign dbg_busy = busy;
  assign dbg_phase = phase;
  assign dbg_mul_step = mul_step;
  assign dbg_div_step = div_step;
  assign dbg_m1 = m1;
  assign dbg_m2 = m2;
  assign dbg_q1 = q1;
  assign dbg_q2 = q2;
  assign dbg_acc = acc;
  assign dbg_dividend = dividend;
  assign dbg_quotient = quotient;
  assign dbg_den = den;
  assign dbg_rem = rem;
`endif

  always @(posedge clk) begin
    if (!rst_n) begin
      busy        <= 1'b0;
      phase       <= PHASE_MUL;
      mul_step    <= 6'd0;
      div_step    <= 8'd0;
      m1          <= 128'd0;
      m2          <= 128'd0;
      q1          <= 64'd0;
      q2          <= 64'd0;
      acc         <= 129'd0;
      dividend    <= 129'd0;
      quotient    <= 64'd0;
      den         <= 65'd0;
      rem         <= 65'd0;
      out_valid   <= 1'b0;
      microprice  <= 64'd0;
      div_by_zero <= 1'b0;
    end else begin
      if (out_valid && out_ready) out_valid <= 1'b0;

      if (in_valid && in_ready) begin
        if (denom_in == 65'd0) begin
          microprice  <= 64'd0;
          div_by_zero <= 1'b1;
          out_valid   <= 1'b1;
          busy        <= 1'b0;
        end else begin
          busy        <= 1'b1;
          phase       <= PHASE_MUL;
          mul_step    <= 6'd0;
          div_step    <= 8'd0;
          m1          <= {64'd0, bid_price};
          m2          <= {64'd0, ask_price};
          q1          <= ask_qty;
          q2          <= bid_qty;
          acc         <= 129'd0;
          den         <= denom_in;
          div_by_zero <= 1'b0;
        end
      end else if (busy) begin
        if (phase == PHASE_MUL) begin
          if (mul_step == 6'd63) begin
            dividend <= acc_next;
            quotient <= 64'd0;
            rem      <= 65'd0;
            div_step <= 8'd0;
            phase    <= PHASE_DIV;
          end else begin
            acc      <= acc_next;
            m1       <= m1 << 1;
            m2       <= m2 << 1;
            q1       <= q1 >> 1;
            q2       <= q2 >> 1;
            mul_step <= mul_step + 6'd1;
          end
        end else begin
          rem      <= rem_next;
          quotient <= qn;
          dividend <= {dividend[127:0], 1'b0};
          if (div_step == 8'd128) begin
            microprice  <= rounded_out;
            div_by_zero <= 1'b0;
            out_valid   <= 1'b1;
            busy        <= 1'b0;
            div_step    <= 8'd0;
          end else begin
            div_step <= div_step + 8'd1;
          end
        end
      end
    end
  end
endmodule
