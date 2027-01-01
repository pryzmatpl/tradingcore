// G11-OPT DSP fixed multiplier (drop-in contract for tc_fixed_mul_ax7010_core).
//
// Exact signed 64-bit Q32.32 multiply with half-up rounding and saturation:
//   p = a * b (signed 128-bit exact)
//   rounded = (p + 2^31) >>> 32
//   saturate to INT64_MAX / INT64_MIN and assert overflow.
// Uses 16 DSP48E1 inferred from the 64x64 signed multiply, with an elastic
// 2-stage pipeline (latency 2 cycles, initiation interval 1 when out_ready=1)
// instead of the baseline 64-cycle shift-add LUT multiplier.
`timescale 1ns/1ps
module tc11_fixed_mul_dsp (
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
);
  reg signed [127:0] prod_r;
  reg                v1;

  wire signed [127:0] prod_comb = a * b;
  wire signed [127:0] p_round = prod_r + 128'sd2147483648;
  wire signed [95:0]  rounded = $signed(p_round[127:32]);
  wire ovf_pos = (rounded > 96'sd9223372036854775807);
  wire ovf_neg = (rounded < -96'sd9223372036854775808);

  wire stage2_take = !out_valid || out_ready;
  assign in_ready = !v1 || stage2_take;

  always @(posedge clk) begin
    if (!rst_n) begin
      prod_r    <= 128'sd0;
      v1        <= 1'b0;
      out_valid <= 1'b0;
      result    <= 64'sd0;
      overflow  <= 1'b0;
    end else begin
      if (stage2_take) begin
        out_valid <= v1;
        if (v1) begin
          if (ovf_pos) begin
            result   <= 64'sh7fffffffffffffff;
            overflow <= 1'b1;
          end else if (ovf_neg) begin
            result   <= 64'sh8000000000000000;
            overflow <= 1'b1;
          end else begin
            result   <= rounded[63:0];
            overflow <= 1'b0;
          end
        end
      end
      if (in_valid && in_ready) begin
        prod_r <= prod_comb;
        v1     <= 1'b1;
      end else if (stage2_take) begin
        v1     <= 1'b0;
      end
    end
  end
endmodule
