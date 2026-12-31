`timescale 1ns/1ps
// Integration testbench for tc_top: proves the four kernels are wired to the
// top-level ports and produce their specified outputs. Simulation only.
module tb_tc_top;
  reg clk = 1'b0;
  always #5 clk = ~clk;
  reg rst_n = 1'b0;

  reg               ofi_in_valid = 0;
  wire              ofi_in_ready;
  reg  [63:0]       ofi_bid_price = 0, ofi_bid_qty = 0, ofi_ask_price = 0, ofi_ask_qty = 0;
  wire              ofi_out_valid;
  wire signed [63:0] ofi_accumulator;

  reg               micro_in_valid = 0;
  wire              micro_in_ready;
  reg  [63:0]       micro_bid_price = 0, micro_bid_qty = 0, micro_ask_price = 0, micro_ask_qty = 0;
  wire              micro_out_valid;
  wire [63:0]       micro_price;
  wire              micro_div_by_zero;

  reg               risk_in_valid = 0;
  wire              risk_in_ready;
  reg               risk_side_buy = 0;
  reg  [63:0]       risk_quantity = 0, risk_price = 0;
  reg  [63:0]       risk_max_order_qty = 0, risk_max_order_notional = 0;
  reg  signed [63:0] risk_position = 0;
  reg  [63:0]       risk_max_position = 0, risk_exposure = 0, risk_max_exposure = 0;
  reg               risk_kill_switch = 0, risk_stale_feed = 0;
  reg  [63:0]       risk_price_tick = 0, risk_quantity_lot = 0;
  wire              risk_out_valid;
  wire              risk_accept;
  wire [7:0]        risk_reject_code;

  reg               mul_in_valid = 0;
  wire              mul_in_ready;
  reg  signed [63:0] mul_a = 0, mul_b = 0;
  wire              mul_out_valid;
  wire signed [63:0] mul_result;
  wire              mul_overflow;

  tc_top dut (
    .clk(clk), .rst_n(rst_n),
    .ofi_in_valid(ofi_in_valid), .ofi_in_ready(ofi_in_ready),
    .ofi_bid_price(ofi_bid_price), .ofi_bid_qty(ofi_bid_qty),
    .ofi_ask_price(ofi_ask_price), .ofi_ask_qty(ofi_ask_qty),
    .ofi_out_valid(ofi_out_valid), .ofi_out_ready(1'b1), .ofi_accumulator(ofi_accumulator),
    .micro_in_valid(micro_in_valid), .micro_in_ready(micro_in_ready),
    .micro_bid_price(micro_bid_price), .micro_bid_qty(micro_bid_qty),
    .micro_ask_price(micro_ask_price), .micro_ask_qty(micro_ask_qty),
    .micro_out_valid(micro_out_valid), .micro_out_ready(1'b1),
    .micro_price(micro_price), .micro_div_by_zero(micro_div_by_zero),
    .risk_in_valid(risk_in_valid), .risk_in_ready(risk_in_ready),
    .risk_side_buy(risk_side_buy), .risk_quantity(risk_quantity), .risk_price(risk_price),
    .risk_max_order_qty(risk_max_order_qty), .risk_max_order_notional(risk_max_order_notional),
    .risk_position(risk_position), .risk_max_position(risk_max_position),
    .risk_exposure(risk_exposure), .risk_max_exposure(risk_max_exposure),
    .risk_kill_switch(risk_kill_switch), .risk_stale_feed(risk_stale_feed),
    .risk_price_tick(risk_price_tick), .risk_quantity_lot(risk_quantity_lot),
    .risk_out_valid(risk_out_valid), .risk_out_ready(1'b1),
    .risk_accept(risk_accept), .risk_reject_code(risk_reject_code),
    .mul_in_valid(mul_in_valid), .mul_in_ready(mul_in_ready),
    .mul_a(mul_a), .mul_b(mul_b),
    .mul_out_valid(mul_out_valid), .mul_out_ready(1'b1),
    .mul_result(mul_result), .mul_overflow(mul_overflow)
  );

  integer checks = 0;
  integer failures = 0;
  integer cycle;

  task check(input cond, input [8*64-1:0] label);
    begin
      checks = checks + 1;
      if (!cond) begin
        failures = failures + 1;
        $display("FAIL %0s", label);
      end
    end
  endtask

  initial begin
    repeat (3) @(posedge clk);
    rst_n = 1;
    @(posedge clk);

    // 1) tc_fixed_mul: 1.5 * 2.0 = 3.0 in Q32.32 (64-cycle iterative core).
    @(negedge clk);
    mul_a = 64'sh0000000180000000;
    mul_b = 64'sh0000000200000000;
    mul_in_valid = 1'b1;
    #1 check(mul_in_ready === 1'b1, "mul in_ready");
    @(posedge clk); #1;
    mul_in_valid = 1'b0;
    cycle = 0;
    while (mul_out_valid !== 1'b1 && cycle < 100) begin
      @(posedge clk); #1; cycle = cycle + 1;
    end
    check(mul_out_valid === 1'b1, "mul out_valid within 100 cycles");
    check(mul_result === 64'sh0000000300000000, "mul result 1.5*2.0");
    check(mul_overflow === 1'b0, "mul overflow clear");
    @(posedge clk);

    // 2) tc_ofi: first event 0, second event +2.
    @(negedge clk);
    ofi_bid_price = 100; ofi_bid_qty = 5; ofi_ask_price = 101; ofi_ask_qty = 5;
    ofi_in_valid = 1'b1;
    @(posedge clk); #1;
    ofi_in_valid = 1'b0;
    check(ofi_out_valid === 1'b1, "ofi first out_valid");
    check(ofi_accumulator == 64'sd0, "ofi first delta zero");
    @(negedge clk);
    ofi_bid_price = 100; ofi_bid_qty = 7; ofi_ask_price = 101; ofi_ask_qty = 5;
    ofi_in_valid = 1'b1;
    @(posedge clk); #1;
    ofi_in_valid = 1'b0;
    check(ofi_accumulator == 64'sd2, "ofi second accumulator +2");
    @(posedge clk);

    // 3) tc_microprice: zero-denominator path and non-zero 101 result.
    @(negedge clk);
    micro_bid_price = 100; micro_bid_qty = 0; micro_ask_price = 102; micro_ask_qty = 0;
    micro_in_valid = 1'b1;
    @(posedge clk); #1;
    micro_in_valid = 1'b0;
    check(micro_out_valid === 1'b1 && micro_div_by_zero === 1'b1 && micro_price == 64'd0, "micro zero denom");
    @(posedge clk);
    @(negedge clk);
    micro_bid_price = 100; micro_bid_qty = 1; micro_ask_price = 102; micro_ask_qty = 1;
    micro_in_valid = 1'b1;
    @(posedge clk); #1;
    micro_in_valid = 1'b0;
    cycle = 0;
    while (micro_out_valid !== 1'b1 && cycle < 220) begin
      @(posedge clk); #1; cycle = cycle + 1;
    end
    check(micro_out_valid === 1'b1, "micro out_valid within 220 cycles");
    check(micro_div_by_zero === 1'b0, "micro div_by_zero clear");
    check(micro_price == 64'd101, "microprice 101");
    @(posedge clk);

    // 4) tc_risk_gate: accept OK, then kill switch priority code 1.
    @(negedge clk);
    risk_side_buy = 1; risk_quantity = 10; risk_price = 100;
    risk_max_order_qty = 1000; risk_max_order_notional = 64'd1000000000000;
    risk_position = 0; risk_max_position = 1000;
    risk_exposure = 0; risk_max_exposure = 64'd1000000000000;
    risk_kill_switch = 0; risk_stale_feed = 0;
    risk_price_tick = 1; risk_quantity_lot = 1;
    risk_in_valid = 1'b1;
    @(posedge clk); #1;
    risk_in_valid = 1'b0;
    cycle = 0;
    while (risk_out_valid !== 1'b1 && cycle < 80) begin
      @(posedge clk); #1; cycle = cycle + 1;
    end
    check(risk_out_valid === 1'b1, "risk out_valid within 80 cycles");
    check(risk_accept === 1'b1 && risk_reject_code == 8'd0, "risk accepts valid order");
    @(posedge clk);
    @(negedge clk);
    risk_kill_switch = 1;
    risk_in_valid = 1'b1;
    @(posedge clk); #1;
    risk_in_valid = 1'b0;
    cycle = 0;
    while (risk_out_valid !== 1'b1 && cycle < 80) begin
      @(posedge clk); #1; cycle = cycle + 1;
    end
    check(risk_out_valid === 1'b1, "risk kill out_valid");
    check(risk_accept === 1'b0 && risk_reject_code == 8'd1, "risk kill switch code 1");
    @(posedge clk);

    if (failures == 0)
      $display("TB_TOP PASS checks=%0d failures=0", checks);
    else
      $display("TB_TOP FAIL checks=%0d failures=%0d", checks, failures);
    $finish;
  end
endmodule
