// TradingCore G4 FPGA top for ALINX AX7010 (Zynq-7000 xc7z010clg400).
// Exposes all four TradingCore fixed-point modules over the proven
// BSCANE2 JTAG register bridge (same 39-bit frame protocol as the CORDIC
// probe): 4-bit word address + 32-bit data, indirect 32x32-bit argument
// mailbox, result/flags/timestamps/latency registers.
`timescale 1ns/1ps
module tradingcore_top_jtag_x (
    input  wire clk,
    input  wire rst_n,
    output wire status_valid,
    output wire status_busy
);
  // ── heartbeat LEDs ────────────────────────────────────────────────
  reg [24:0] heartbeat;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) heartbeat <= 25'd0;
    else heartbeat <= heartbeat + 25'd1;
  end
  assign status_valid = ~heartbeat[24];
  assign status_busy  = ~heartbeat[21];

  // ── reset generator (same pattern proven on AX7010) ───────────────
  reg [7:0] reset_count = 8'd0;
  reg       reset_release = 1'b0;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      reset_count   <= 8'd0;
      reset_release <= 1'b0;
    end else if (!reset_release) begin
      if (reset_count == 8'd255) reset_release <= 1'b1;
      else reset_count <= reset_count + 8'd1;
    end
  end
  wire design_rst_n = reset_release && rst_n;

  // ── scan bridge ───────────────────────────────────────────────────
  wire [3:0]  scan_wr_addr;
  wire [31:0] scan_wr_data;
  wire        scan_wr_req;
  reg         scan_wr_ack;
  wire [3:0]  scan_rd_addr;
  wire [31:0] rdata;

  reg [3:0] rd_addr_sync1, rd_addr_sync2;
  always @(posedge clk or negedge design_rst_n) begin
    if (!design_rst_n) begin
      rd_addr_sync1 <= 4'd0;
      rd_addr_sync2 <= 4'd0;
    end else begin
      rd_addr_sync1 <= scan_rd_addr;
      rd_addr_sync2 <= rd_addr_sync1;
    end
  end

  tc_scan_x u_scan (
    .clk(clk), .rst_n(design_rst_n),
    .wr_req(scan_wr_req), .wr_addr(scan_wr_addr), .wr_data(scan_wr_data),
    .wr_ack(scan_wr_ack), .rd_addr(scan_rd_addr), .rdata(rdata)
  );

  // ── register file / argument mailbox ──────────────────────────────
  localparam [3:0] MOD_OFI = 4'd1, MOD_FIX = 4'd2, MOD_MICRO = 4'd3, MOD_RISK = 4'd4;

  reg [31:0] arg_words [0:31];
  reg [4:0]  arg_ptr;
  reg [3:0]  active_module;
  reg        start_pending;
  reg        busy_s;
  reg        done_flag;
  reg [3:0]  last_module;
  reg [15:0] job_count;
  reg [63:0] cycle_counter;
  reg [63:0] start_cycle_reg;
  reg [63:0] done_cycle_reg;
  reg [63:0] latency_last;
  reg [63:0] result_reg;
  reg [31:0] flags_reg;
  integer i;

  wire [63:0] A64 = {arg_words[1],  arg_words[0]};
  wire [63:0] B64 = {arg_words[3],  arg_words[2]};
  wire [63:0] C64 = {arg_words[5],  arg_words[4]};
  wire [63:0] D64 = {arg_words[7],  arg_words[6]};
  wire [63:0] E64 = {arg_words[9],  arg_words[8]};
  wire [63:0] F64 = {arg_words[11], arg_words[10]};
  wire [63:0] G64 = {arg_words[13], arg_words[12]};
  wire [63:0] H64 = {arg_words[15], arg_words[14]};
  wire [63:0] I64 = {arg_words[17], arg_words[16]};
  wire [63:0] J64 = {arg_words[19], arg_words[18]};
  wire [31:0] RFLAGS = arg_words[20];
  wire signed [63:0] A64_s = A64;
  wire signed [63:0] B64_s = B64;
  wire signed [63:0] E64_s = E64;

  // ── TradingCore modules ───────────────────────────────────────────
  // tc_fixed_mul
  wire fix_in_ready, fix_out_valid, fix_overflow;
  wire signed [63:0] fix_result;
  wire fix_in_valid = start_pending && !busy_s && (active_module == MOD_FIX) && fix_in_ready;
  tc_fixed_mul_ax7010_core u_fixed_mul (
    .clk(clk), .rst_n(design_rst_n),
    .in_valid(fix_in_valid), .in_ready(fix_in_ready),
    .a(A64_s), .b(B64_s),
    .out_valid(fix_out_valid), .out_ready(1'b1),
    .result(fix_result), .overflow(fix_overflow)
  );

  // tc_ofi
  wire ofi_in_ready, ofi_out_valid;
  wire signed [63:0] ofi_acc;
  wire ofi_in_valid = start_pending && !busy_s && (active_module == MOD_OFI) && ofi_in_ready;
  tc_ofi_ax7010_core u_ofi (
    .clk(clk), .rst_n(design_rst_n),
    .in_valid(ofi_in_valid), .in_ready(ofi_in_ready),
    .bid_price(A64), .bid_qty(B64), .ask_price(C64), .ask_qty(D64),
    .out_valid(ofi_out_valid), .out_ready(1'b1), .accumulator(ofi_acc)
  );

  // tc_microprice
  wire micro_in_ready, micro_out_valid, micro_div_zero;
  wire [63:0] micro_value;
  wire micro_in_valid = start_pending && !busy_s && (active_module == MOD_MICRO) && micro_in_ready;
  tc_microprice u_microprice (
    .clk(clk), .rst_n(design_rst_n),
    .in_valid(micro_in_valid), .in_ready(micro_in_ready),
    .bid_price(A64), .bid_qty(B64), .ask_price(C64), .ask_qty(D64),
    .out_valid(micro_out_valid), .out_ready(1'b1),
    .microprice(micro_value), .div_by_zero(micro_div_zero)
  );

  // tc_risk_gate
  wire risk_in_ready, risk_out_valid, risk_accept;
  wire [7:0] risk_code;
  wire risk_in_valid = start_pending && !busy_s && (active_module == MOD_RISK) && risk_in_ready;
  tc_risk_gate u_risk_gate (
    .clk(clk), .rst_n(design_rst_n),
    .in_valid(risk_in_valid), .in_ready(risk_in_ready),
    .side_buy(RFLAGS[0]), .quantity(A64), .price(B64),
    .max_order_qty(C64), .max_order_notional(D64),
    .position(E64_s), .max_position(F64),
    .exposure(G64), .max_exposure(H64),
    .kill_switch(RFLAGS[1]), .stale_feed(RFLAGS[2]),
    .price_tick(I64), .quantity_lot(J64),
    .out_valid(risk_out_valid), .out_ready(1'b1),
    .accept(risk_accept), .reject_code(risk_code)
  );

  wire any_out_valid = (last_module == MOD_OFI   && ofi_out_valid) ||
                       (last_module == MOD_FIX   && fix_out_valid) ||
                       (last_module == MOD_MICRO && micro_out_valid) ||
                       (last_module == MOD_RISK  && risk_out_valid);
  wire start_fire = start_pending && !busy_s &&
                    ((active_module == MOD_OFI   && ofi_in_ready) ||
                     (active_module == MOD_FIX   && fix_in_ready) ||
                     (active_module == MOD_MICRO && micro_in_ready) ||
                     (active_module == MOD_RISK  && risk_in_ready));

  // ── write path ────────────────────────────────────────────────────
  always @(posedge clk or negedge design_rst_n) begin
    if (!design_rst_n) begin
      scan_wr_ack    <= 1'b0;
      arg_ptr        <= 5'd0;
      active_module  <= 4'd0;
      start_pending  <= 1'b0;
      busy_s         <= 1'b0;
      done_flag      <= 1'b0;
      last_module    <= 4'd0;
      job_count      <= 16'd0;
      cycle_counter  <= 64'd0;
      start_cycle_reg<= 64'd0;
      done_cycle_reg <= 64'd0;
      latency_last   <= 64'd0;
      result_reg     <= 64'd0;
      flags_reg      <= 32'd0;
      for (i = 0; i < 32; i = i + 1) arg_words[i] <= 32'd0;
    end else begin
      cycle_counter <= cycle_counter + 64'd1;

      // JTAG write handshake (same level handshake as CORDIC design).
      if (scan_wr_req && !scan_wr_ack) begin
        case (scan_wr_addr)
          4'h3: begin
            if (scan_wr_data[8] && !busy_s && !start_pending) begin
              active_module <= scan_wr_data[3:0];
              start_pending <= 1'b1;
              done_flag     <= 1'b0;
            end
          end
          4'h4: arg_ptr <= scan_wr_data[4:0];
          4'h5: begin
            if (!busy_s && !start_pending) begin
              arg_words[arg_ptr] <= scan_wr_data;
              arg_ptr <= arg_ptr + 5'd1;
            end
          end
          default: ;
        endcase
        scan_wr_ack <= 1'b1;
      end else if (!scan_wr_req) begin
        scan_wr_ack <= 1'b0;
      end

      // Launch selected module.
      if (start_fire) begin
        start_pending   <= 1'b0;
        busy_s          <= 1'b1;
        last_module     <= active_module;
        start_cycle_reg <= cycle_counter;
      end

      // Capture result when selected module asserts out_valid.
      if (busy_s && any_out_valid) begin
        busy_s         <= 1'b0;
        done_flag      <= 1'b1;
        done_cycle_reg <= cycle_counter;
        latency_last   <= cycle_counter - start_cycle_reg;
        job_count      <= job_count + 16'd1;
        case (last_module)
          MOD_FIX: begin
            result_reg <= fix_result;
            flags_reg  <= {31'd0, fix_overflow};
          end
          MOD_OFI: begin
            result_reg <= ofi_acc;
            flags_reg  <= 32'd0;
          end
          MOD_MICRO: begin
            result_reg <= micro_value;
            flags_reg  <= {30'd0, micro_div_zero, 1'b0};
          end
          MOD_RISK: begin
            result_reg <= {56'd0, risk_code};
            flags_reg  <= {16'd0, risk_code, 4'd0, 1'b0, risk_accept, 1'b0, 1'b0};
          end
          default: begin
            result_reg <= 64'd0;
            flags_reg  <= 32'd0;
          end
        endcase
      end
    end
  end

  // ── read mux ──────────────────────────────────────────────────────
  reg [31:0] rdata_mux;
  always @(*) begin
    case (rd_addr_sync2)
      4'h0: rdata_mux = 32'h5443_4734; // "TCG4"
      4'h1: rdata_mux = 32'h0004_0000; // version 4.0
      4'h2: rdata_mux = {job_count, 10'd0, last_module, done_flag, busy_s};
      4'h3: rdata_mux = 32'd0;
      4'h4: rdata_mux = {27'd0, arg_ptr};
      4'h5: rdata_mux = arg_words[arg_ptr];
      4'h6: rdata_mux = result_reg[31:0];
      4'h7: rdata_mux = result_reg[63:32];
      4'h8: rdata_mux = flags_reg;
      4'h9: rdata_mux = cycle_counter[31:0];
      4'ha: rdata_mux = cycle_counter[63:32];
      4'hb: rdata_mux = start_cycle_reg[31:0];
      4'hc: rdata_mux = start_cycle_reg[63:32];
      4'hd: rdata_mux = done_cycle_reg[31:0];
      4'he: rdata_mux = done_cycle_reg[63:32];
      4'hf: rdata_mux = latency_last[31:0];
      default: rdata_mux = 32'd0;
    endcase
  end
  assign rdata = rdata_mux;
endmodule
