`timescale 1ns / 1ps
`default_nettype none
module tb_tc_host;
  reg clk = 0;
  reg rst_n = 0;
  always #10 clk = ~clk; // 50 MHz board clock
  reg capture=0, shift=0, update=0, sel=1, runtest=1, reset=0, tck=0, tdi=0, tms=0;
  bscan_tap bscan_tap_inst (.CAPTURE(capture), .SHIFT(shift), .UPDATE(update), .RESET(reset),
    .SEL(sel), .RUNTEST(runtest), .TCK(tck), .TDI(tdi), .TMS(tms));
  wire status_valid, status_busy;
  tradingcore_top_jtag_x dut (.clk(clk), .rst_n(rst_n), .status_valid(status_valid), .status_busy(status_busy));
  wire dut_tdo = dut.u_scan.bscan_tdo;
  reg [40:0] word;
  integer errors=0; integer checks=0;

  task shift_one_bit; input tdi_in; begin
    tdi = tdi_in;
    repeat (4) @(posedge clk);
    #5 tck = 1'b1; #5 tck = 1'b0;
  end endtask
  task shift_frame; input [38:0] frame_in; integer k; begin
    for (k = 0; k < 39; k = k + 1) begin
      shift_one_bit(frame_in[k]);
      word[k + 1] = dut_tdo;
    end
    shift_one_bit(1'b0);
    word[0] = 1'b0;
  end endtask
  task do_frame; input [38:0] frame_in; begin
    word = 41'd0; update = 0;
    capture = 1; shift = 0;
    repeat (4) @(posedge clk);
    #5 tck = 1'b1; #5 tck = 1'b0; capture = 0;
    shift = 1;
    shift_frame(frame_in);
    shift = 0; update = 1;
    repeat (4) @(posedge clk);
    #5 tck = 1'b1; #5 tck = 1'b0; update = 0;
  end endtask
  task host_write; input [3:0] addr; input [31:0] data; reg [38:0] f; begin
    f = 39'd1 | ({35'd0, addr} << 1) | ({7'd0, data} << 5);
    do_frame(f);
  end endtask
  task host_read; input [3:0] addr; output [31:0] data; integer n; begin
    for (n=0;n<8;n=n+1) do_frame({35'd0, addr} << 1);
    do_frame({35'd0, addr} << 1);
    do_frame({35'd0, addr} << 1);
    data = (word >> 5) & 32'hffffffff;
  end endtask
  task expect_read; input [3:0] addr; input [31:0] exp; input [8*32-1:0] label; reg [31:0] got; begin
    host_read(addr, got);
    if (got !== exp) begin $display("FAIL %0s addr=%0d got=0x%08x exp=0x%08x", label, addr, got, exp); errors=errors+1; end
    else begin $display("PASS %0s = 0x%08x", label, got); checks=checks+1; end
  end endtask
  task load_word; input [4:0] idx; input [31:0] val; begin
    host_write(4'd4, {27'd0, idx});
    host_write(4'd5, val);
  end endtask
  task load_arg64; input [4:0] idx; input [63:0] val; begin
    load_word(idx, val[31:0]);
    load_word(idx+1, val[63:32]);
  end endtask
  task wait_job;
    input [15:0] before_count;
    output [31:0] st_out;
    integer spins;
    begin
      spins=0; st_out=0;
      while (((st_out >> 16) & 16'hffff) == before_count && spins < 200) begin
        host_read(4'd2, st_out);
        spins=spins+1;
      end
      if (((st_out >> 16) & 16'hffff) == before_count) begin $display("FAIL job timeout"); errors=errors+1; end
    end
  endtask

  reg [31:0] st, lo, hi, fl, lat;
  initial begin
    repeat (400) @(posedge clk); // allow reset_release
    rst_n = 1;
    repeat (300) @(posedge clk);
    expect_read(4'd0, 32'h5443_4734, "ID");
    expect_read(4'd1, 32'h0004_0000, "VERSION");

    // tc_fixed_mul: 1.5 * 2.25 = 3.375 Q32.32
    load_arg64(5'd0, 64'h0000000180000000);
    load_arg64(5'd2, 64'h0000000240000000);
    host_write(4'd3, 32'h0000_0102); // module 2, start bit8
    host_read(4'd2, st); wait_job(st[31:16], st);
    host_read(4'd6, lo); host_read(4'd7, hi); host_read(4'd8, fl); host_read(4'd15, lat);
    if (lo !== 32'h60000000 || hi !== 32'h00000003 || fl[0] !== 1'b0) begin
      $display("FAIL fixed result lo=%08x hi=%08x flags=%08x", lo, hi, fl); errors=errors+1;
    end else begin $display("PASS fixed result = 0x%08x%08x latency=%0d", hi, lo, lat); checks=checks+1; end

    // tc_ofi first update: 100.0, qty 1.0, 101.0, qty 1.0 => accumulator 0
    load_arg64(5'd0, 64'd10000000000);
    load_arg64(5'd2, 64'd100000000);
    load_arg64(5'd4, 64'd10100000000);
    load_arg64(5'd6, 64'd100000000);
    host_write(4'd3, 32'h0000_0101);
    host_read(4'd2, st); wait_job(st[31:16], st);
    host_read(4'd6, lo); host_read(4'd7, hi); host_read(4'd15, lat);
    if (lo !== 0 || hi !== 0) begin $display("FAIL ofi first lo=%08x hi=%08x",lo,hi); errors=errors+1; end else begin $display("PASS ofi first acc=0 latency=%0d",lat); checks=checks+1; end
    // second update: bid up 1, qty 2 (delta +2 - prev 1? bidPrice 101 >=100 => +200e6, <=? no; ask price 102 >=101 => -prev askQty 100e6? bidTerm=+2e8; askTerm= -1e8? formula askTerm=(ap<=prev?aq:0)-(ap>=prev?prevAq:0)=0-1e8=-1e8 => delta=3e8; acc=300000000)
    load_arg64(5'd0, 64'd10100000000);
    load_arg64(5'd2, 64'd200000000);
    load_arg64(5'd4, 64'd10200000000);
    load_arg64(5'd6, 64'd100000000);
    host_write(4'd3, 32'h0000_0101);
    host_read(4'd2, st); wait_job(st[31:16], st);
    host_read(4'd6, lo); host_read(4'd7, hi);
    if (lo !== 32'd300000000 || hi !== 0) begin $display("FAIL ofi second lo=%0d hi=%08x",lo,hi); errors=errors+1; end else begin $display("PASS ofi second acc=%0d",lo); checks=checks+1; end

    // tc_microprice: (100*3 + 102*1)/4 = 100.5 -> 10050000000
    load_arg64(5'd0, 64'd10000000000);
    load_arg64(5'd2, 64'd100000000);
    load_arg64(5'd4, 64'd10200000000);
    load_arg64(5'd6, 64'd300000000);
    host_write(4'd3, 32'h0000_0103);
    host_read(4'd2, st); wait_job(st[31:16], st);
    host_read(4'd6, lo); host_read(4'd7, hi); host_read(4'd8, fl); host_read(4'd15, lat);
    if ({hi,lo} !== 64'd10050000000 || fl[1] !== 0) begin $display("FAIL micro result hi=%0d lo=%0d fl=%08x",hi,lo,fl); errors=errors+1; end else begin $display("PASS micro result=%0d latency=%0d",{hi,lo},lat); checks=checks+1; end

    // tc_risk_gate valid order accept code 0
    load_arg64(5'd0, 64'd100000000);  // quantity 1
    load_arg64(5'd2, 64'd2500000000000); // price 25000
    load_arg64(5'd4, 64'd500000000);  // max qty 5
    load_arg64(5'd6, 64'd10000000000000); // 100000 notional
    load_arg64(5'd8, 64'd0);          // position 0
    load_arg64(5'd10, 64'd1000000000); // max position 10
    load_arg64(5'd12, 64'd0);         // exposure
    load_arg64(5'd14, 64'd50000000000000); // max exposure 500000
    load_arg64(5'd16, 64'd1000000);   // tick 0.01
    load_arg64(5'd18, 64'd10000);     // lot 0.0001
    load_word(5'd20, 32'b001);        // side_buy=1
    host_write(4'd3, 32'h0000_0104);
    host_read(4'd2, st); wait_job(st[31:16], st);
    host_read(4'd6, lo); host_read(4'd8, fl); host_read(4'd15, lat);
    if (lo[7:0] !== 0 || fl[2] !== 1) begin $display("FAIL risk accept lo=%08x flags=%08x",lo,fl); errors=errors+1; end else begin $display("PASS risk accept code=0 latency=%0d",lat); checks=checks+1; end

    if (errors == 0) $display("TC_FPGA_SIM_PASS checks=%0d failures=0", checks);
    else $display("TC_FPGA_SIM_FAIL checks=%0d failures=%0d", checks, errors);
    $finish;
  end
  initial begin #50_000_000; $display("FAIL timeout"); $finish; end
endmodule
`default_nettype wire
