// TradingCore G11 sequential exposure unit (Mode B integrated flow).
//
// Computes floor(price * qty / 1e8) exactly using the same 64-step shift-add
// multiply followed by 128-step restoring divide used by the G9 SoC.  The
// caller adds the quotient to the running exposure and saturates on overflow.
`timescale 1ns/1ps
module tc11_exposure_unit (
  input  wire        clk,
  input  wire        rst_n,
  input  wire        start,
  input  wire [63:0] price,
  input  wire [63:0] qty,
  output reg         busy,
  output reg         done,
  output reg  [63:0] result,
  output reg         overflow
);
  reg        phase;
  reg [6:0]  step;
  reg [127:0] mcand, acc, dividend, quot;
  reg [63:0]  mult;
  reg [26:0]  rem;

  wire [127:0] acc_next = acc + (mult[0] ? mcand : 128'd0);
  wire [27:0]  rem_shift = {rem, dividend[127]};
  wire         div_sub = (rem_shift >= 28'd100000000);
  wire [27:0]  rem_next = div_sub ? (rem_shift - 28'd100000000) : rem_shift;
  wire [127:0] quot_next = {quot[126:0], div_sub};

  always @(posedge clk) begin
    if (!rst_n) begin
      busy <= 1'b0; done <= 1'b0; phase <= 1'b0; step <= 7'd0;
      mcand <= 128'd0; acc <= 128'd0; dividend <= 128'd0; quot <= 128'd0;
      mult <= 64'd0; rem <= 27'd0; result <= 64'd0; overflow <= 1'b0;
    end else begin
      done <= 1'b0;
      if (start) begin
        busy <= 1'b1; phase <= 1'b0; step <= 7'd0;
        mcand <= {64'd0, price};
        mult <= qty;
        acc <= 128'd0;
        dividend <= 128'd0;
        quot <= 128'd0;
        rem <= 27'd0;
        result <= 64'd0;
        overflow <= 1'b0;
      end else if (busy) begin
        if (!phase) begin
          acc <= acc_next;
          mcand <= mcand << 1;
          mult <= mult >> 1;
          if (step == 7'd63) begin
            dividend <= acc_next;
            phase <= 1'b1;
            step <= 7'd0;
          end else begin
            step <= step + 7'd1;
          end
        end else begin
          rem <= rem_next[26:0];
          dividend <= {dividend[126:0], 1'b0};
          quot <= quot_next;
          if (step == 7'd127) begin
            busy <= 1'b0;
            done <= 1'b1;
            result <= quot_next[63:0];
            overflow <= |quot_next[127:64];
            phase <= 1'b0;
            step <= 7'd0;
          end else begin
            step <= step + 7'd1;
          end
        end
      end
    end
  end
endmodule
