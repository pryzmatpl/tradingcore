// AX7010 FPGA core full-width operational transition proof for tc_fixed_mul_ax7010_core.
// Same no-assumption transition contract as G4 tc_fixed_mul, including the
// folded rounding offset and overflow extraction used by the FPGA core.
// No input or state assumptions: for every arbitrary previous state and every
// input/handshake combination, the next RTL state and outputs equal the
// explicit radix-2 operational contract. Combined with the Z3 integer proof
// of the 64-step recurrence and rounding/saturation contract, this establishes
// full-width signed Q32.32 equivalence.
`timescale 1ns/1ps
module ax7010_tc_fixed_mul_step_formal (
  input wire clk,
  input wire rst_n,
  input wire in_valid,
  input wire out_ready,
  input wire signed [63:0] a,
  input wire signed [63:0] b
);
  wire in_ready, out_valid, overflow;
  wire signed [63:0] result;
  wire dbg_busy, dbg_neg;
  wire [5:0] dbg_step;
  wire [63:0] dbg_mult;
  wire [127:0] dbg_mcand, dbg_acc;
  tc_fixed_mul_ax7010_core dut (
    .clk(clk), .rst_n(rst_n), .in_valid(in_valid), .in_ready(in_ready),
    .a(a), .b(b), .out_valid(out_valid), .out_ready(out_ready),
    .result(result), .overflow(overflow),
    .dbg_busy(dbg_busy), .dbg_step(dbg_step), .dbg_neg(dbg_neg),
    .dbg_mult(dbg_mult), .dbg_mcand(dbg_mcand), .dbg_acc(dbg_acc)
  );
  reg initialized = 1'b0;
  always @(posedge clk) initialized <= 1'b1;

  reg p_rst_n, p_in_valid, p_out_ready, p_in_ready;
  reg signed [63:0] p_a, p_b;
  reg p_busy, p_neg, p_out_valid, p_overflow;
  reg [5:0] p_step;
  reg [63:0] p_mult;
  reg [127:0] p_mcand, p_acc;
  reg signed [63:0] p_result;

  always @(posedge clk) begin
    p_rst_n <= rst_n;
    p_in_valid <= in_valid;
    p_out_ready <= out_ready;
    p_in_ready <= in_ready;
    p_a <= a; p_b <= b;
    p_busy <= dbg_busy; p_step <= dbg_step; p_neg <= dbg_neg;
    p_mult <= dbg_mult; p_mcand <= dbg_mcand; p_acc <= dbg_acc;
    p_out_valid <= out_valid; p_result <= result; p_overflow <= overflow;
  end

  reg e_busy, e_step_zero, e_neg, e_out_valid, e_overflow;
  reg [5:0] e_step;
  reg [63:0] e_mult;
  reg [127:0] e_mcand, e_acc;
  reg signed [63:0] e_result;
  reg [127:0] calc_acc;
  reg [63:0] mag_rounded, neg_result;
  reg pos_overflow, neg_overflow;

  always @* begin
    e_busy = p_busy; e_step = p_step; e_neg = p_neg;
    e_mult = p_mult; e_mcand = p_mcand; e_acc = p_acc;
    e_out_valid = p_out_valid; e_result = p_result; e_overflow = p_overflow;
    calc_acc = p_acc + (p_mult[0] ? p_mcand : 128'd0);
    mag_rounded = calc_acc[95:32];
    pos_overflow = |calc_acc[127:95];
    neg_overflow = (|calc_acc[127:96]) || (calc_acc[95] && (|calc_acc[94:32]));
    neg_result = (~mag_rounded) + 64'd1;
    if (!p_rst_n) begin
      e_busy = 1'b0; e_step = 6'd0; e_neg = 1'b0;
      e_mult = 64'd0; e_mcand = 128'd0; e_acc = 128'd0;
      e_out_valid = 1'b0; e_result = 64'sd0; e_overflow = 1'b0;
    end else begin
      if (p_out_valid && p_out_ready) e_out_valid = 1'b0;
      if (p_in_valid && p_in_ready) begin
        e_busy = 1'b1;
        e_step = 6'd0;
        e_neg = p_a[63] ^ p_b[63];
        e_mult = p_b[63] ? (~p_b + 64'd1) : p_b;
        e_mcand = {64'd0, (p_a[63] ? (~p_a + 64'd1) : p_a)};
        e_acc = (p_a[63] ^ p_b[63]) ? 128'd2147483647 : 128'd2147483648;
      end else if (p_busy) begin
        e_acc = calc_acc;
        if (p_step == 6'd63) begin
          if (p_neg) begin
            if (neg_overflow) begin
              e_result = 64'sh8000000000000000; e_overflow = 1'b1;
            end else begin
              e_result = neg_result; e_overflow = 1'b0;
            end
          end else begin
            if (pos_overflow) begin
              e_result = 64'sh7fffffffffffffff; e_overflow = 1'b1;
            end else begin
              e_result = mag_rounded; e_overflow = 1'b0;
            end
          end
          e_out_valid = 1'b1; e_busy = 1'b0; e_step = 6'd0;
        end else begin
          e_mult = p_mult >> 1;
          e_mcand = p_mcand << 1;
          e_step = p_step + 6'd1;
        end
      end
    end
  end

  always @* begin
    if (initialized) begin
      assert (in_ready == (!dbg_busy && (!out_valid || out_ready)));
      assert (dbg_busy == e_busy);
      assert (dbg_step == e_step);
      assert (dbg_neg == e_neg);
      assert (dbg_mult == e_mult);
      assert (dbg_mcand == e_mcand);
      assert (dbg_acc == e_acc);
      assert (out_valid == e_out_valid);
      assert (result == e_result);
      assert (overflow == e_overflow);
    end
  end
endmodule
