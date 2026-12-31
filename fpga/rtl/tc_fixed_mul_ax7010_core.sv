// AX7010 FPGA implementation of the TradingCore tc_fixed_mul contract.
// Same interface, 64-cycle latency / 65 II, reset and bit-exact outputs as
// src/finance/rtl/tc_fixed_mul.sv, with the rounding offset folded into the
// initial accumulator to remove the post-multiply 128-bit negate+add chain
// and close the 50 MHz FPGA timing constraint.
// TradingCore fixed-point multiplier — signed 64-bit Q32.32 -> Q32.32.
// Rounding: add 2^31 then arithmetic shift right by 32 (half-up); overflow
// saturates to INT64_MAX/MIN and raises `overflow`.
//
// Architecture (G4, FPGA timing-hardened): iterative radix-2 magnitude
// multiplier (64 steps). The rounding constant is folded into the initial
// accumulator: +2^31 for non-negative products and +2^31-1 for negative
// products, so floor((-M+2^31)/2^32) = -floor((M+2^31-1)/2^32) directly
// from acc_next[95:32] without a post-multiply 128-bit negate+add chain.
// Output is bit-identical to the canonical fixedMulKernel for all signed
// 64-bit inputs. Latency 64 cycles; initiation interval 65 cycles;
// in_ready is low while busy or while an unconsumed result is stalled.
`timescale 1ns/1ps
module tc_fixed_mul_ax7010_core (
  input  wire               clk,
  input  wire               rst_n,
  input  wire               in_valid,
  output wire               in_ready,
  input  wire signed [63:0] a,
  input  wire signed [63:0] b,
  output reg                out_valid,
  input  wire               out_ready,
  output reg  signed [63:0] result,
  output reg                overflow
`ifdef FORMAL
  , output wire               dbg_busy
  , output wire [5:0]         dbg_step
  , output wire               dbg_neg
  , output wire [63:0]        dbg_mult
  , output wire [127:0]       dbg_mcand
  , output wire [127:0]       dbg_acc
`endif
);
`ifdef FORMAL
  assign dbg_busy = busy;
  assign dbg_step = step;
  assign dbg_neg = neg;
  assign dbg_mult = mult;
  assign dbg_mcand = mcand;
  assign dbg_acc = acc;
`endif
  reg         busy;
  reg [5:0]   step;
  reg         neg;
  reg [63:0]  mult;
  reg [127:0] mcand;
  reg [127:0] acc;

  wire [127:0] acc_next = acc + (mult[0] ? mcand : 128'd0);
  // acc_next now holds the product magnitude M plus the rounding offset
  // (2^31 for non-negative, 2^31-1 for negative). max M = 2^126, so the
  // 128-bit sum never overflows. Signed rounded magnitude is bits [95:32].
  wire [63:0] mag_rounded = acc_next[95:32];
  wire        pos_overflow = |acc_next[127:95]; // floor((M+2^31)/2^32) >= 2^63
  wire        neg_overflow = (|acc_next[127:96]) || (acc_next[95] && (|acc_next[94:32]));
  wire [63:0] neg_result = (~mag_rounded) + 64'd1;

  assign in_ready = !busy && (!out_valid || out_ready);

  always @(posedge clk) begin
    if (!rst_n) begin
      busy      <= 1'b0;
      step      <= 6'd0;
      neg       <= 1'b0;
      mult      <= 64'd0;
      mcand     <= 128'd0;
      acc       <= 128'd0;
      out_valid <= 1'b0;
      result    <= 64'sd0;
      overflow  <= 1'b0;
    end else begin
      if (out_valid && out_ready) out_valid <= 1'b0;
      if (in_valid && in_ready) begin
        busy   <= 1'b1;
        step   <= 6'd0;
        neg    <= a[63] ^ b[63];
        mult   <= b[63] ? (~b + 64'd1) : b;
        mcand  <= {64'd0, (a[63] ? (~a + 64'd1) : a)};
        acc    <= (a[63] ^ b[63]) ? 128'd2147483647 : 128'd2147483648;
      end else if (busy) begin
        acc <= acc_next;
        if (step == 6'd63) begin
          if (neg) begin
            if (neg_overflow) begin
              result   <= 64'sh8000000000000000;
              overflow <= 1'b1;
            end else begin
              result   <= $signed(neg_result);
              overflow <= 1'b0;
            end
          end else begin
            if (pos_overflow) begin
              result   <= 64'sh7fffffffffffffff;
              overflow <= 1'b1;
            end else begin
              result   <= $signed(mag_rounded);
              overflow <= 1'b0;
            end
          end
          out_valid <= 1'b1;
          busy      <= 1'b0;
          step      <= 6'd0;
        end else begin
          mult  <= mult >> 1;
          mcand <= mcand << 1;
          step  <= step + 6'd1;
        end
      end
    end
  end
endmodule
