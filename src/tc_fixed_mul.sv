// TradingCore fixed-point multiplier — signed 64-bit Q32.32 -> Q32.32.
// Rounding: add 2^31 then arithmetic shift right by 32 (half-up); overflow
// saturates to INT64_MAX/MIN and raises `overflow`.
//
// Architecture (G3): iterative radix-2 magnitude multiplier (64 steps) to
// keep the synthesized footprint routable on the IHP SG13G2 open PDK. The
// input handshake, output handshake, rounding and saturation semantics are
// identical to the G2 combinational reference; latency is 64 cycles instead
// of 1 (64-cycle handshake-to-valid latency; initiation interval 65 cycles,
// 769,231 ops/s at 50 MHz). in_ready is low while busy or while an
// unconsumed result is stalled.
`timescale 1ns/1ps
module tc_fixed_mul (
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
  // Signed two's-complement product from unsigned magnitude. The largest
  // magnitude is 2^63 * 2^63 = 2^126, which fits signed 128-bit.
  wire signed [127:0] signed_product = neg ? -$signed(acc_next) : $signed(acc_next);
  wire signed [128:0] rounded = ($signed({signed_product[127], signed_product}) + 129'sd2147483648) >>> 32;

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
        acc    <= 128'd0;
      end else if (busy) begin
        acc <= acc_next;
        if (step == 6'd63) begin
          if (rounded > 129'sd9223372036854775807) begin
            result   <= 64'sh7fffffffffffffff;
            overflow <= 1'b1;
          end else if (rounded < -129'sd9223372036854775808) begin
            result   <= 64'sh8000000000000000;
            overflow <= 1'b1;
          end else begin
            result   <= rounded[63:0];
            overflow <= 1'b0;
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
