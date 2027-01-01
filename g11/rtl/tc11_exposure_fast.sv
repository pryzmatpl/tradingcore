// G11-OPT fast exact sequential exposure unit (drop-in contract for
// tc11_exposure_unit): result = floor(price * qty / 100000000), overflow set
// if the exact quotient needs more than 64 bits.
//
// Optimization vs baseline (64-cycle shift-add multiply + 128-cycle divide):
//   - exact 64x64 unsigned product via DSP-inferred multiplier (16 DSP48E1)
//     registered on start instead of 64-cycle shift-add;
//   - exact radix-4 restoring divide by constant 100000000 (2 bits/cycle,
//     64 cycles for the 128-bit product) instead of 128-cycle radix-2.
// Latency: 64 cycles; initiation interval: 65 cycles (done/busy handshake).
`timescale 1ns/1ps
module tc11_exposure_fast (
  input  wire        clk,
  input  wire        rst_n,
  input  wire        start,
  input  wire [127:0] mul_result,
  output reg         busy,
  output reg         done,
  output reg  [63:0] result,
  output reg         overflow
);
  localparam [27:0] DEN = 28'd100000000;

  reg [127:0] dividend;
  reg [127:0] quot;
  reg [26:0]  rem;
  reg [6:0]   step;

  wire [27:0] s1 = {rem, dividend[127]};
  wire        sub1 = (s1 >= DEN);
  wire [27:0] r1_full = sub1 ? (s1 - DEN) : s1;
  wire [26:0] r1 = r1_full[26:0];
  wire [27:0] s2 = {r1, dividend[126]};
  wire        sub2 = (s2 >= DEN);
  wire [27:0] r2_full = sub2 ? (s2 - DEN) : s2;
  wire [26:0] rem_next = r2_full[26:0];
  wire [127:0] quot_next = {quot[125:0], sub1, sub2};

  always @(posedge clk) begin
    if (!rst_n) begin
      busy <= 1'b0; done <= 1'b0; result <= 64'd0; overflow <= 1'b0;
      dividend <= 128'd0; quot <= 128'd0; rem <= 27'd0; step <= 7'd0;
    end else begin
      done <= 1'b0;
      if (start) begin
        busy <= 1'b1;
        dividend <= mul_result;
        quot <= 128'd0;
        rem <= 27'd0;
        step <= 7'd0;
        result <= 64'd0;
        overflow <= 1'b0;
      end else if (busy) begin
        rem <= rem_next;
        quot <= quot_next;
        dividend <= {dividend[125:0], 2'b00};
        if (step == 7'd63) begin
          busy <= 1'b0;
          done <= 1'b1;
          result <= quot_next[63:0];
          overflow <= |quot_next[127:64];
          step <= 7'd0;
        end else begin
          step <= step + 7'd1;
        end
      end
    end
  end
endmodule
