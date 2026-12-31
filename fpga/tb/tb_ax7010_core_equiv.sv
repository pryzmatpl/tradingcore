// Cycle-by-cycle equivalence testbench: AX7010 FPGA cores vs canonical RTL.
// Runs deterministic edge cases plus deterministic pseudo-random vectors for
// tc_fixed_mul and tc_ofi, with backpressure on OFI, and compares every output
// (valid/ready/result/overflow/accumulator) on every clock.
`timescale 1ns/1ps
module tb_ax7010_core_equiv;
  reg clk = 1'b0;
  reg rst_n = 1'b0;
  always #5 clk = ~clk;

  integer checks = 0;
  integer errors = 0;
  integer ofi_events = 0;
  integer fix_events = 0;
  integer i;
  reg [63:0] rng_state;

  // ── tc_fixed_mul canonical vs AX7010 core ─────────────────────────
  reg               fix_in_valid = 1'b0;
  wire              fix_in_ready_ref, fix_in_ready_ax;
  reg signed [63:0] fix_a, fix_b;
  reg               fix_out_ready = 1'b1;
  wire              fix_out_valid_ref, fix_out_valid_ax;
  wire signed [63:0] fix_result_ref, fix_result_ax;
  wire              fix_overflow_ref, fix_overflow_ax;

  tc_fixed_mul u_fix_ref (
    .clk(clk), .rst_n(rst_n), .in_valid(fix_in_valid), .in_ready(fix_in_ready_ref),
    .a(fix_a), .b(fix_b), .out_valid(fix_out_valid_ref), .out_ready(fix_out_ready),
    .result(fix_result_ref), .overflow(fix_overflow_ref)
  );
  tc_fixed_mul_ax7010_core u_fix_ax (
    .clk(clk), .rst_n(rst_n), .in_valid(fix_in_valid), .in_ready(fix_in_ready_ax),
    .a(fix_a), .b(fix_b), .out_valid(fix_out_valid_ax), .out_ready(fix_out_ready),
    .result(fix_result_ax), .overflow(fix_overflow_ax)
  );

  // ── tc_ofi canonical vs AX7010 core ───────────────────────────────
  reg         ofi_in_valid = 1'b0;
  wire        ofi_in_ready_ref, ofi_in_ready_ax;
  reg  [63:0] ofi_bp, ofi_bq, ofi_ap, ofi_aq;
  reg         ofi_out_ready = 1'b1;
  wire        ofi_out_valid_ref, ofi_out_valid_ax;
  wire signed [63:0] ofi_acc_ref, ofi_acc_ax;

  tc_ofi u_ofi_ref (
    .clk(clk), .rst_n(rst_n), .in_valid(ofi_in_valid), .in_ready(ofi_in_ready_ref),
    .bid_price(ofi_bp), .bid_qty(ofi_bq), .ask_price(ofi_ap), .ask_qty(ofi_aq),
    .out_valid(ofi_out_valid_ref), .out_ready(ofi_out_ready), .accumulator(ofi_acc_ref)
  );
  tc_ofi_ax7010_core u_ofi_ax (
    .clk(clk), .rst_n(rst_n), .in_valid(ofi_in_valid), .in_ready(ofi_in_ready_ax),
    .bid_price(ofi_bp), .bid_qty(ofi_bq), .ask_price(ofi_ap), .ask_qty(ofi_aq),
    .out_valid(ofi_out_valid_ax), .out_ready(ofi_out_ready), .accumulator(ofi_acc_ax)
  );

  function [63:0] xorshift64;
    input [63:0] s;
    reg [63:0] x;
    begin
      x = s;
      x = x ^ (x << 13);
      x = x ^ (x >> 7);
      x = x ^ (x << 17);
      xorshift64 = x;
    end
  endfunction

  function [63:0] rnd64;
    begin
      rng_state = xorshift64(rng_state);
      rnd64 = rng_state;
    end
  endfunction

  always @(negedge clk) begin
    #1;
    if (rst_n) begin
      checks = checks + 2;
      if (fix_in_ready_ref !== fix_in_ready_ax ||
          fix_out_valid_ref !== fix_out_valid_ax ||
          fix_result_ref !== fix_result_ax ||
          fix_overflow_ref !== fix_overflow_ax) begin
        errors = errors + 1;
        if (errors <= 20)
          $display("FAIL fixed mismatch t=%0t ref ready=%b valid=%b res=%h ovf=%b ax ready=%b valid=%b res=%h ovf=%b",
                   $time, fix_in_ready_ref, fix_out_valid_ref, fix_result_ref, fix_overflow_ref,
                   fix_in_ready_ax, fix_out_valid_ax, fix_result_ax, fix_overflow_ax);
      end
      if (ofi_in_ready_ref !== ofi_in_ready_ax ||
          ofi_out_valid_ref !== ofi_out_valid_ax ||
          ofi_acc_ref !== ofi_acc_ax) begin
        errors = errors + 1;
        if (errors <= 20)
          $display("FAIL ofi mismatch t=%0t ref ready=%b valid=%b acc=%h ax ready=%b valid=%b acc=%h",
                   $time, ofi_in_ready_ref, ofi_out_valid_ref, ofi_acc_ref,
                   ofi_in_ready_ax, ofi_out_valid_ax, ofi_acc_ax);
      end
    end
  end

  task run_fixed;
    input signed [63:0] a;
    input signed [63:0] b;
    integer timeout;
    begin
      @(negedge clk);
      timeout = 0;
      while (!(fix_in_ready_ref && fix_in_ready_ax) && timeout < 200) begin
        @(negedge clk);
        timeout = timeout + 1;
      end
      if (!(fix_in_ready_ref && fix_in_ready_ax)) begin
        errors = errors + 1;
        $display("FAIL fixed input timeout");
      end else begin
        fix_a = a;
        fix_b = b;
        fix_in_valid = 1'b1;
        @(negedge clk);
        fix_in_valid = 1'b0;
        fix_events = fix_events + 1;
        timeout = 0;
        while (!fix_out_valid_ref && timeout < 100) begin
          @(negedge clk);
          timeout = timeout + 1;
        end
        if (!fix_out_valid_ref) begin
          errors = errors + 1;
          $display("FAIL fixed output timeout a=%h b=%h", a, b);
        end
      end
    end
  endtask

  task run_ofi_hold;
    input [63:0] bp;
    input [63:0] bq;
    input [63:0] ap;
    input [63:0] aq;
    input integer stall_cycles;
    integer timeout;
    begin
      @(negedge clk);
      timeout = 0;
      while (!(ofi_in_ready_ref && ofi_in_ready_ax) && timeout < 100) begin
        @(negedge clk);
        timeout = timeout + 1;
      end
      if (!(ofi_in_ready_ref && ofi_in_ready_ax)) begin
        errors = errors + 1;
        $display("FAIL ofi input timeout");
      end else begin
        ofi_bp = bp; ofi_bq = bq; ofi_ap = ap; ofi_aq = aq;
        ofi_in_valid = 1'b1;
        @(negedge clk);
        ofi_in_valid = 1'b0;
        ofi_events = ofi_events + 1;
        if (stall_cycles > 0) begin
          ofi_out_ready = 1'b0;
          repeat (stall_cycles) @(negedge clk);
          ofi_out_ready = 1'b1;
        end
      end
    end
  endtask

  localparam signed [63:0] POS_MAX = 64'sh7fff_ffff_ffff_ffff;
  localparam signed [63:0] NEG_MIN = 64'sh8000_0000_0000_0000;
  localparam signed [63:0] QONE    = 64'sh0000_0001_0000_0000;
  localparam [63:0] U64MAX = 64'hffff_ffff_ffff_ffff;

  reg signed [63:0] va, vb;
  reg [63:0] r0, r1, r2, r3;

  initial begin
    rng_state = 64'h9e37_79b9_7f4a_7c15;
    rst_n = 1'b0;
    repeat (10) @(posedge clk);
    rst_n = 1'b1;
    repeat (5) @(posedge clk);

    // ── fixed_mul directed edges + random ───────────────────────────
    run_fixed(64'sd0, 64'sd0);
    run_fixed(QONE, QONE);
    run_fixed(POS_MAX, POS_MAX);
    run_fixed(NEG_MIN, NEG_MIN);
    run_fixed(NEG_MIN, POS_MAX);
    run_fixed(POS_MAX, NEG_MIN);
    run_fixed(NEG_MIN, 64'sd1);
    run_fixed(64'sd1, NEG_MIN);
    run_fixed(-QONE, QONE);
    run_fixed(QONE, -QONE);
    run_fixed(-QONE, -QONE);
    run_fixed(POS_MAX, 64'sd2);
    run_fixed(64'sd3 * QONE / 2, 64'sd9 * QONE / 4);
    run_fixed(-(64'sd3 * QONE / 2), 64'sd9 * QONE / 4);
    run_fixed(64'sh0000_0000_8000_0000, 64'sd1); // 2^-1 * 1
    run_fixed(64'sh0000_0000_0000_0001, 64'sh0000_0000_8000_0000);
    for (i = 0; i < 200; i = i + 1) begin
      va = rnd64();
      vb = rnd64();
      run_fixed(va, vb);
    end

    // ── ofi directed edges, first event, zeros, saturation ──────────
    run_ofi_hold(64'd0, 64'd0, 64'd0, 64'd0, 0);
    run_ofi_hold(64'd10000000000, 64'd100000000, 64'd10100000000, 64'd100000000, 2);
    run_ofi_hold(64'd10100000000, 64'd200000000, 64'd10200000000, 64'd100000000, 0);
    run_ofi_hold(U64MAX, U64MAX, U64MAX, U64MAX, 1);
    run_ofi_hold(U64MAX, U64MAX, 64'd0, 64'd0, 0);
    run_ofi_hold(U64MAX, 64'd1, 64'd0, 64'd1, 0);
    run_ofi_hold(64'd0, U64MAX, U64MAX, U64MAX, 0);
    run_ofi_hold(64'd0, 64'd0, 64'd0, 64'd0, 0);
    run_ofi_hold(U64MAX, U64MAX, 64'd0, U64MAX, 0);
    run_ofi_hold(64'd0, U64MAX, U64MAX, 64'd0, 0);
    for (i = 0; i < 150; i = i + 1) begin
      r0 = rnd64(); r1 = rnd64(); r2 = rnd64(); r3 = rnd64();
      run_ofi_hold(r0, r1, r2, r3, i % 3);
    end

    // Back-to-back OFI streaming with varying backpressure (II=1 test).
    @(negedge clk);
    for (i = 0; i < 1000; i = i + 1) begin
      if (ofi_in_ready_ref && ofi_in_ready_ax) begin
        ofi_bp = rnd64(); ofi_bq = rnd64(); ofi_ap = rnd64(); ofi_aq = rnd64();
        ofi_in_valid = 1'b1;
        ofi_events = ofi_events + 1;
      end else begin
        ofi_in_valid = 1'b0;
      end
      if ((i % 5) == 0) ofi_out_ready = 1'b0;
      else if ((i % 5) == 1) ofi_out_ready = 1'b1;
      else ofi_out_ready = ((i % 3) != 0);
      @(negedge clk);
    end
    ofi_in_valid = 1'b0;
    ofi_out_ready = 1'b1;
    repeat (10) @(negedge clk);

    if (fix_events != 216 || ofi_events < 700) begin
      errors = errors + 1;
      $display("FAIL insufficient coverage fix=%0d ofi=%0d", fix_events, ofi_events);
    end
    checks = checks + 1;
    if (errors == 0)
      $display("AX7010_CORE_EQUIV_PASS checks=%0d failures=0 fix_events=%0d ofi_events=%0d",
               checks, fix_events, ofi_events);
    else
      $display("AX7010_CORE_EQUIV_FAIL checks=%0d failures=%0d fix_events=%0d ofi_events=%0d",
               checks, errors, fix_events, ofi_events);
    $finish;
  end
endmodule
