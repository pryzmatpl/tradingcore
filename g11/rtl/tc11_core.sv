// TradingCore G11 core: AXI4-Lite control plane, AXI3 HP0 DMA, packet engine,
// and the four physically validated TradingCore engines.
//
// Two operating modes share one instance of each engine:
//   Mode A: independent tagged requests to OFI / FIXED_MUL / MICROPRICE / RISK
//           with up to four engines in flight and globally ordered completions.
//   Mode B: integrated market-data flow OFI + MICROPRICE -> strategy candidate
//           -> RISK -> accepted decision / reject, with G9-compatible position
//           and sequential exposure accounting.
//
// All arithmetic is delegated to the G10-validated AX7010 engine cores
// (tc_ofi_ax7010_core, tc_fixed_mul_ax7010_core, tc_microprice, tc_risk_gate);
// this file does not re-implement or alter their arithmetic semantics.
`timescale 1ns/1ps
`include "tc11_regs.svh"
module tc11_core (
  input  wire        clk,
  input  wire        rst_n,

  // AXI4-Lite slave (PS MAXIGP0)
  input  wire [11:0] s_awaddr,
  /* verilator lint_off UNUSEDSIGNAL */
  input  wire [2:0]  s_awprot,
  /* verilator lint_on UNUSEDSIGNAL */
  input  wire        s_awvalid,
  output wire        s_awready,
  input  wire [31:0] s_wdata,
  input  wire [3:0]  s_wstrb,
  input  wire        s_wvalid,
  output wire        s_wready,
  output reg  [1:0]  s_bresp,
  output reg         s_bvalid,
  input  wire        s_bready,
  input  wire [11:0] s_araddr,
  /* verilator lint_off UNUSEDSIGNAL */
  input  wire [2:0]  s_arprot,
  /* verilator lint_on UNUSEDSIGNAL */
  input  wire        s_arvalid,
  output wire        s_arready,
  output reg  [31:0] s_rdata,
  output reg  [1:0]  s_rresp,
  output reg         s_rvalid,
  input  wire        s_rready,
  output wire        irq,

  // AXI3 master to PS SAXIHP0
  output wire [31:0] m_axi_araddr,
  output wire [3:0]  m_axi_arlen,
  output wire [2:0]  m_axi_arsize,
  output wire [1:0]  m_axi_arburst,
  output wire [5:0]  m_axi_arid,
  output wire [3:0]  m_axi_arcache,
  output wire [2:0]  m_axi_arprot,
  output wire [3:0]  m_axi_arqos,
  output wire        m_axi_arvalid,
  input  wire        m_axi_arready,
  input  wire [63:0] m_axi_rdata,
  input  wire [1:0]  m_axi_rresp,
  input  wire        m_axi_rlast,
  input  wire        m_axi_rvalid,
  output wire        m_axi_rready,
  input  wire [5:0]  m_axi_rid,
  output wire [31:0] m_axi_awaddr,
  output wire [3:0]  m_axi_awlen,
  output wire [2:0]  m_axi_awsize,
  output wire [1:0]  m_axi_awburst,
  output wire [5:0]  m_axi_awid,
  output wire [3:0]  m_axi_awcache,
  output wire [2:0]  m_axi_awprot,
  output wire [3:0]  m_axi_awqos,
  output wire        m_axi_awvalid,
  input  wire        m_axi_awready,
  output wire [63:0] m_axi_wdata,
  output wire [7:0]  m_axi_wstrb,
  output wire        m_axi_wlast,
  output wire [5:0]  m_axi_wid,
  output wire        m_axi_wvalid,
  input  wire        m_axi_wready,
  input  wire [5:0]  m_axi_bid,
  input  wire [1:0]  m_axi_bresp,
  input  wire        m_axi_bvalid,
  output wire        m_axi_bready
`ifdef FORMAL
  , output wire dbg_emergency_stop
  , output wire dbg_watchdog_expired
  , output wire dbg_safety_block
  , output wire dbg_risk_accept_eff
  , output wire dbg_risk_out_valid
  , output wire [7:0] dbg_risk_code_eff
  , output wire dbg_soft_reset_pulse
  , output wire dbg_emergency_clear_valid
  , output wire dbg_emergency_write_req
  , output wire dbg_emergency_set
  , output wire [2:0] dbg_parser_state
  , output wire [3:0] dbg_mode_b_state
  , output wire [2:0] dbg_q_count
  , output wire dbg_q_empty
  , output wire dbg_q_full
  , output wire dbg_push_q
  , output wire dbg_pop_q
  , output wire dbg_out_buf_valid
  , output wire [2:0] dbg_out_beat_idx
  , output wire [63:0] dbg_out_data
  , output wire [15:0] dbg_out_expected_seq
  , output wire dbg_dma_in_valid
  , output wire dbg_dma_in_ready
  , output wire [63:0] dbg_dma_in_data
  , output wire dbg_dma_out_valid
  , output wire dbg_dma_out_ready
  , output wire [63:0] dbg_dma_out_data
  , output wire dbg_dma_busy
  , output wire dbg_dma_done
  , output wire dbg_dma_error
  , output wire dbg_dma_aborted
  , output wire [31:0] dbg_dma_beats_read
  , output wire [31:0] dbg_dma_beats_written
  , output wire dbg_dma_fifo_overflow
  , output wire [31:0] dbg_packets_submitted
  , output wire [31:0] dbg_packets_completed
  , output wire [31:0] dbg_packets_error
  , output wire [31:0] dbg_fifo_overflow_count
  , output wire [31:0] dbg_irq_status
  , output wire [31:0] dbg_irq_mask
  , output wire dbg_irq
  , output wire [31:0] dbg_ctrl
  , output wire dbg_pkt_valid
  , output wire dbg_dma_in_full
  , output wire dbg_dma_out_full
`endif
);
  localparam [31:0] TC11_ID = 32'h54433131; // "TC11"
  localparam [31:0] TC11_VERSION = 32'h000B0000; // G11 v11.0
  localparam [31:0] TC11_BUILD_ID = 32'h00000001;
  localparam [31:0] TC11_CAPABILITIES = 32'h000007FF;
  localparam [31:0] TC11_CTRL_RESET = 32'h0000001F;
  localparam [31:0] TC11_EMERGENCY_RECOVERY_MAGIC = 32'hA5A50001;

  localparam [63:0] QUOTE_QTY_DEFAULT = 64'h0000000000989680;
  localparam [63:0] MAX_ORDER_QTY_DEFAULT = 64'h0000000005F5E100;
  localparam [63:0] MAX_ORDER_NOTIONAL_DEFAULT = 64'h000000E8D4A51000;
  localparam [63:0] MAX_POSITION_DEFAULT = 64'h000000000BEBC200;
  localparam [63:0] MAX_EXPOSURE_DEFAULT = 64'h000009184E72A000;
  localparam [63:0] PRICE_TICK_DEFAULT = 64'h00000000000F4240;
  localparam [63:0] QUANTITY_LOT_DEFAULT = 64'h0000000000002710;

  localparam [2:0] P_IDLE = 3'd0, P_FETCH = 3'd1, P_DECODE = 3'd2, P_A_ISSUE = 3'd3;
  localparam [3:0] B_IDLE = 4'd0, B_ISSUE = 4'd1, B_WAIT = 4'd2, B_CAND = 4'd3,
                   B_RISK_ISSUE = 4'd4, B_RISK_WAIT = 4'd5, B_EXP_WAIT = 4'd6,
                   B_EMIT = 4'd7, B_WAIT_EMIT = 4'd8;

  // ---------------- AXI4-Lite slave ----------------
  reg [31:0] read_data_comb;
  reg aw_pending, w_pending;
  reg [11:0] aw_addr_q;
  reg [31:0] w_data_q;
  reg [3:0]  w_strb_q;
  reg        wr_commit;
  reg [11:0] wr_addr;
  reg [31:0] wr_data;
  reg [3:0]  wr_strb;
  wire [31:0] wmask = {{8{wr_strb[3]}}, {8{wr_strb[2]}}, {8{wr_strb[1]}}, {8{wr_strb[0]}}};

  assign s_awready = !aw_pending && !s_bvalid;
  assign s_wready  = !w_pending && !s_bvalid;
  assign s_arready = !s_rvalid;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      aw_pending <= 1'b0; w_pending <= 1'b0;
      aw_addr_q <= 12'd0; w_data_q <= 32'd0; w_strb_q <= 4'd0;
      wr_commit <= 1'b0; wr_addr <= 12'd0; wr_data <= 32'd0; wr_strb <= 4'd0;
      s_bvalid <= 1'b0; s_bresp <= 2'b00;
      s_rvalid <= 1'b0; s_rdata <= 32'd0; s_rresp <= 2'b00;
    end else begin
      wr_commit <= 1'b0;
      if (s_awvalid && s_awready) begin aw_pending <= 1'b1; aw_addr_q <= s_awaddr; end
      if (s_wvalid && s_wready) begin w_pending <= 1'b1; w_data_q <= s_wdata; w_strb_q <= s_wstrb; end
      if (aw_pending && w_pending && !s_bvalid) begin
        wr_commit <= 1'b1; wr_addr <= aw_addr_q; wr_data <= w_data_q; wr_strb <= w_strb_q;
        s_bvalid <= 1'b1; s_bresp <= 2'b00; aw_pending <= 1'b0; w_pending <= 1'b0;
      end
      if (s_bvalid && s_bready) s_bvalid <= 1'b0;
      if (s_arvalid && s_arready) begin
        s_rdata <= read_data_comb;
        s_rvalid <= 1'b1; s_rresp <= 2'b00;
      end
      if (s_rvalid && s_rready) s_rvalid <= 1'b0;
    end
  end

  // ---------------- CSR / safety state ----------------
  reg [31:0] ctrl;
  reg [31:0] irq_status;
  reg [31:0] irq_mask;
  reg [31:0] watchdog_timeout;
  reg [31:0] watchdog_counter;
  reg        watchdog_expired;
  reg        emergency_stop;
  reg [2:0]  safety_ctrl;
  reg signed [63:0] ofi_threshold;
  reg [63:0] quote_qty, max_order_qty, max_order_notional, max_position, max_exposure;
  reg [63:0] price_tick, quantity_lot;
  reg [63:0] cycle_counter;
  reg [31:0] dma_src_reg, dma_dst_reg, dma_beats_reg;
  reg        fixed_mul_overflow_latched, dma_overflow_latched;
  reg [63:0] last_microprice, last_ofi;
  reg [7:0]  last_reject_code, last_reject_instrument;
  reg        last_reject_valid;
  reg [31:0] reset_count;
  reg [31:0] prev_dma_done, prev_dma_error, prev_dma_aborted;
  reg        soft_reset_pending;
  reg        core_soft_reset_pulse;

  wire ctrl_eff_risk_en = (wr_commit && (wr_addr == REG_CTRL)) ? ((ctrl[4] & ~wmask[4]) | (wr_data[4] & wmask[4])) : ctrl[4];
  wire ctrl_eff_exec_en = (wr_commit && (wr_addr == REG_CTRL)) ? ((ctrl[5] & ~wmask[5]) | (wr_data[5] & wmask[5])) : ctrl[5];
  wire ctrl_eff_wd_en   = (wr_commit && (wr_addr == REG_CTRL)) ? ((ctrl[6] & ~wmask[6]) | (wr_data[6] & wmask[6])) : ctrl[6];

  wire emergency_write_req = wr_commit && (wr_addr == REG_EMERGENCY_STOP) && wr_strb[0] && wr_data[0];
  wire soft_reset_req = wr_commit && (wr_addr == REG_CTRL) && wr_strb[0] && wr_data[7];
  wire emergency_clear_valid = wr_commit && (wr_addr == REG_EMERGENCY_CLEAR) &&
                               (wr_data == TC11_EMERGENCY_RECOVERY_MAGIC) && (wr_strb == 4'hF);
  wire ext_emergency_level = safety_ctrl[2];
  wire feed_stale_level = safety_ctrl[1];
  wire ptp_synced_level = safety_ctrl[0];

  wire watchdog_expiring = ctrl_eff_wd_en && !watchdog_expired &&
                           (watchdog_timeout == 32'd0 || watchdog_counter >= watchdog_timeout - 32'd1);
  wire safety_block = !rst_n || core_soft_reset_pulse || soft_reset_pending || soft_reset_req || emergency_stop ||
                      ext_emergency_level || emergency_write_req || watchdog_expired ||
                      watchdog_expiring || feed_stale_level ||
                      !ctrl_eff_risk_en || !ctrl_eff_exec_en;

  wire safety_kill = !ctrl_eff_risk_en || !ctrl_eff_exec_en || emergency_stop ||
                     ext_emergency_level || emergency_write_req || watchdog_expired ||
                     watchdog_expiring || soft_reset_pending || soft_reset_req;
  wire safety_stale = feed_stale_level || watchdog_expired;

  // ---------------- DMA master ----------------
  reg         dma_start_pulse, dma_abort_pulse, dma_clear_status_pulse;
  wire        dma_soft_reset;
  wire        dma_busy, dma_done, dma_error, dma_aborted;
  wire [7:0]  dma_error_code;
  wire [31:0] dma_beats_read, dma_beats_written, dma_job_cycles, dma_job_seq, dma_error_count;
  wire [63:0] dma_total_cycles;
  wire        dma_in_valid, dma_in_ready;
  wire [63:0] dma_in_data;
  wire        dma_out_valid, dma_out_ready;
  wire [63:0] dma_out_data;
  wire [4:0]  dma_in_count, dma_out_count;
  wire        dma_in_full, dma_out_full;
  wire        dma_fifo_overflow_pulse;
  wire        dma_abort_req = (soft_reset_pending && dma_busy) || dma_abort_pulse;

  tc11_dma_axi3_master u_dma (
    .clk(clk), .rst_n(rst_n),
    .start(dma_start_pulse), .abort_req(dma_abort_req), .clear_status(dma_clear_status_pulse),
    .soft_reset(dma_soft_reset),
    .src_addr(dma_src_reg), .dst_addr(dma_dst_reg), .total_beats(dma_beats_reg),
    .busy(dma_busy), .done(dma_done), .error(dma_error), .aborted(dma_aborted),
    .error_code(dma_error_code),
    .beats_read(dma_beats_read), .beats_written(dma_beats_written),
    .job_cycles(dma_job_cycles), .total_cycles(dma_total_cycles),
    .job_seq(dma_job_seq), .error_count(dma_error_count),
    .in_valid(dma_in_valid), .in_ready(dma_in_ready), .in_data(dma_in_data),
    .out_valid(dma_out_valid), .out_ready(dma_out_ready), .out_data(dma_out_data),
    .in_count(dma_in_count), .out_count(dma_out_count),
    .in_full(dma_in_full), .out_full(dma_out_full),
    .fifo_overflow_pulse(dma_fifo_overflow_pulse),
    .m_axi_araddr(m_axi_araddr), .m_axi_arlen(m_axi_arlen), .m_axi_arsize(m_axi_arsize),
    .m_axi_arburst(m_axi_arburst), .m_axi_arid(m_axi_arid), .m_axi_arcache(m_axi_arcache),
    .m_axi_arprot(m_axi_arprot), .m_axi_arqos(m_axi_arqos), .m_axi_arvalid(m_axi_arvalid),
    .m_axi_arready(m_axi_arready),
    .m_axi_rdata(m_axi_rdata), .m_axi_rresp(m_axi_rresp), .m_axi_rlast(m_axi_rlast),
    .m_axi_rvalid(m_axi_rvalid), .m_axi_rready(m_axi_rready), .m_axi_rid(m_axi_rid),
    .m_axi_awaddr(m_axi_awaddr), .m_axi_awlen(m_axi_awlen), .m_axi_awsize(m_axi_awsize),
    .m_axi_awburst(m_axi_awburst), .m_axi_awid(m_axi_awid), .m_axi_awcache(m_axi_awcache),
    .m_axi_awprot(m_axi_awprot), .m_axi_awqos(m_axi_awqos), .m_axi_awvalid(m_axi_awvalid),
    .m_axi_awready(m_axi_awready),
    .m_axi_wdata(m_axi_wdata), .m_axi_wstrb(m_axi_wstrb), .m_axi_wlast(m_axi_wlast),
    .m_axi_wid(m_axi_wid), .m_axi_wvalid(m_axi_wvalid), .m_axi_wready(m_axi_wready),
    .m_axi_bid(m_axi_bid), .m_axi_bresp(m_axi_bresp), .m_axi_bvalid(m_axi_bvalid),
    .m_axi_bready(m_axi_bready)
  );

  // ---------------- Engine instances ----------------
  // Inputs/outputs are muxed between Mode A packet dispatch and Mode B FSM.
  wire        ofi_in_valid, ofi_in_ready, ofi_out_valid;
  wire [63:0] ofi_bp, ofi_bq, ofi_ap, ofi_aq;
  wire signed [63:0] ofi_acc;
  wire        fix_in_valid, fix_in_ready, fix_out_valid, fix_overflow;
  wire signed [63:0] fix_a, fix_b, fix_result;
  wire        micro_in_valid, micro_in_ready, micro_out_valid, micro_dbz;
  wire [63:0] micro_bp, micro_bq, micro_ap, micro_aq, micro_val;
  wire        risk_in_valid, risk_in_ready, risk_out_valid, risk_accept_w;
  wire        risk_side_buy, risk_kill, risk_stale;
  wire [63:0] risk_quantity, risk_price, risk_max_order_qty, risk_max_order_notional;
  wire signed [63:0] risk_position;
  wire [63:0] risk_max_position, risk_exposure, risk_max_exposure, risk_price_tick, risk_quantity_lot;
  wire [7:0]  risk_reject_code_w;
  wire [63:0] risk_mul_a, risk_mul_b;
  wire [63:0] shared_mul_a, shared_mul_b;
  wire [127:0] shared_mul_result;

  // Mode B exposure start registers (declared before shared multiplier mux).
  reg         exp_start_pulse;
  reg  [63:0] exp_price, exp_qty;
  wire        exp_busy, exp_done, exp_overflow;
  wire [63:0] exp_result;

  // Risk gate and exposure unit never use the 64x64 multiplier in the same
  // cycle: exposure accepts only after a Mode B risk decision completes, and
  // Mode B blocks Mode A dispatch while active.  One shared 16-DSP multiplier
  // replaces two separate multipliers (48 DSP total vs 64).
  assign shared_mul_a = exp_start_pulse ? exp_price : risk_mul_a;
  assign shared_mul_b = exp_start_pulse ? exp_qty   : risk_mul_b;
  assign shared_mul_result = shared_mul_a * shared_mul_b;

  wire engine_rst_n = rst_n && !core_soft_reset_pulse;
  assign dma_soft_reset = core_soft_reset_pulse;

  wire [7:0] safety_reject_code =
    (!ctrl_eff_risk_en || !ctrl_eff_exec_en || emergency_stop || ext_emergency_level ||
     emergency_write_req || watchdog_expired || watchdog_expiring) ? 8'd1 :
    (feed_stale_level ? 8'd2 : risk_reject_code_w);
  wire risk_accept_eff = risk_accept_w && !safety_block;
  wire [7:0] risk_code_eff = (risk_accept_w && safety_block) ? safety_reject_code : risk_reject_code_w;

  tc_ofi_ax7010_core u_ofi (
    .clk(clk), .rst_n(engine_rst_n),
    .in_valid(ofi_in_valid), .in_ready(ofi_in_ready),
    .bid_price(ofi_bp), .bid_qty(ofi_bq), .ask_price(ofi_ap), .ask_qty(ofi_aq),
    .out_valid(ofi_out_valid), .out_ready(1'b1), .accumulator(ofi_acc)
  );

  tc11_fixed_mul_dsp u_fixed_mul (
    .clk(clk), .rst_n(engine_rst_n),
    .in_valid(fix_in_valid), .in_ready(fix_in_ready),
    .a(fix_a), .b(fix_b),
    .out_valid(fix_out_valid), .out_ready(1'b1),
    .result(fix_result), .overflow(fix_overflow)
  );

  tc11_microprice_fast u_microprice (
    .clk(clk), .rst_n(engine_rst_n),
    .in_valid(micro_in_valid), .in_ready(micro_in_ready),
    .bid_price(micro_bp), .bid_qty(micro_bq), .ask_price(micro_ap), .ask_qty(micro_aq),
    .out_valid(micro_out_valid), .out_ready(1'b1),
    .microprice(micro_val), .div_by_zero(micro_dbz)
  );

  tc11_risk_gate_fast2 u_risk_gate (
    .clk(clk), .rst_n(engine_rst_n),
    .in_valid(risk_in_valid), .in_ready(risk_in_ready),
    .side_buy(risk_side_buy), .quantity(risk_quantity), .price(risk_price),
    .max_order_qty(risk_max_order_qty), .max_order_notional(risk_max_order_notional),
    .position(risk_position), .max_position(risk_max_position),
    .exposure(risk_exposure), .max_exposure(risk_max_exposure),
    .kill_switch(risk_kill), .stale_feed(risk_stale),
    .price_tick(risk_price_tick), .quantity_lot(risk_quantity_lot),
    .out_valid(risk_out_valid), .out_ready(1'b1),
    .accept(risk_accept_w), .reject_code(risk_reject_code_w),
    .mul_a(risk_mul_a), .mul_b(risk_mul_b), .mul_result(shared_mul_result)
  );

  // Exposure unit for Mode B (shares the core-level 64x64 multiplier).
  tc11_exposure_fast u_exp (
    .clk(clk), .rst_n(engine_rst_n),
    .start(exp_start_pulse), .mul_result(shared_mul_result),
    .busy(exp_busy), .done(exp_done), .result(exp_result), .overflow(exp_overflow)
  );

  // ---------------- Packet engine state ----------------
  reg [63:0] hdr_word, pkt_w1, pkt_w2, pkt_w3, pkt_w4, pkt_w5;
  reg [2:0]  fetch_idx;
  reg        pkt_valid;
  reg [2:0]  parser_state;

  // Descriptor queue (4 entries, circular).
  reg [3:0]  q_valid, q_done;
  reg [7:0]  q_engine [0:3];
  reg [15:0] q_seq [0:3];
  reg [7:0]  q_status [0:3];
  reg [7:0]  q_err [0:3];
  reg [7:0]  q_aux [0:3];
  reg [63:0] q_result [0:3];
  reg [1:0]  q_head, q_tail;
  reg [2:0]  q_count;
  reg [3:0]  eng_busy;
  reg [1:0]  eng_slot [0:3];

  // Output packet buffer.
  reg [63:0] out_buf [0:7];
  reg        out_buf_valid;
  reg [2:0]  out_beat_idx;
  reg [15:0] out_expected_seq;
  wire       out_pkt_last_fire = out_buf_valid && dma_out_ready && (out_beat_idx == 3'd7);
  assign dma_out_valid = out_buf_valid;
  assign dma_out_data  = out_buf[out_beat_idx];
  assign dma_in_ready  = (parser_state == P_FETCH) && dma_in_valid;

  // Mode B state / event registers.
  reg [3:0]  mode_b_state;
  reg        mode_b_ofi_issued, mode_b_micro_issued;
  reg        mode_b_ofi_done, mode_b_micro_done, mode_b_risk_done;
  reg signed [63:0] mode_b_ofi_acc;
  reg [63:0] mode_b_micro_val;
  reg        mode_b_micro_dbz;
  reg        mode_b_risk_accept_eff;
  reg [7:0]  mode_b_risk_code;
  reg [63:0] mode_b_risk_price, mode_b_risk_qty;
  reg        mode_b_risk_kill, mode_b_risk_stale;
  reg        mode_b_candidate, mode_b_accept, mode_b_side;
  reg [7:0]  mode_b_reject_code;
  reg        mode_b_exp_overflow;
  reg [3:0]  book_valid;
  reg signed [63:0] position;
  reg [63:0] exposure;

  // Pulse registers consumed by the counter block.
  reg ev_packet_error_pulse;
  reg [7:0] last_packet_error;
  reg ev_mode_b_start_pulse;
  reg ev_mode_b_reject_pulse;
  reg ev_mode_b_done_pulse;
  reg ev_exp_overflow_pulse;

  wire mode_b_active = (mode_b_state != B_IDLE);
  wire q_empty = (q_count == 3'd0);
  wire q_full  = (q_count == 3'd4);

  // Header decode.
  wire [7:0]  hdr_ver   = hdr_word[63:56];
  wire [7:0]  hdr_eng   = hdr_word[55:48];
  wire [15:0] hdr_seq   = hdr_word[47:32];
  wire [15:0] hdr_flags = hdr_word[31:16];
  wire [15:0] hdr_len   = hdr_word[15:0];
  wire [7:0]  ev_instrument = hdr_word[23:16];
  wire [15:0] ev_seq = hdr_word[47:32];
  wire [63:0] ev_ts = pkt_w1, ev_bp = pkt_w2, ev_bq = pkt_w3, ev_ap = pkt_w4, ev_aq = pkt_w5;
  wire hdr_ver_ok = (hdr_ver == 8'h01);
  wire hdr_eng_ok = (hdr_eng <= 8'd4);
  wire hdr_len_ok = (hdr_eng == 8'd0) ? (hdr_len == 16'd4) :
                    (hdr_eng == 8'd1) ? (hdr_len == 16'd2) :
                    (hdr_eng == 8'd2) ? (hdr_len == 16'd4) :
                    (hdr_eng == 8'd3) ? (hdr_len == 16'd4) :
                    (hdr_eng == 8'd4) ? (hdr_len == 16'd5) : 1'b0;
  wire hdr_malformed = !hdr_ver_ok || !hdr_eng_ok || !hdr_len_ok;
  wire [7:0] hdr_error_status = !hdr_ver_ok ? 8'd1 : (!hdr_eng_ok ? 8'd2 : (!hdr_len_ok ? 8'd3 : 8'd0));
  wire hdr_engine_enabled = (hdr_eng == 8'd0) ? (ctrl[0] && ctrl[1]) :
                            (hdr_eng == 8'd1) ? (ctrl[0] && ctrl[3]) :
                            (hdr_eng == 8'd2) ? (ctrl[0] && ctrl[2]) :
                            (hdr_eng == 8'd3) ? (ctrl[0] && ctrl[4]) :
                            (hdr_eng == 8'd4) ? (ctrl[0] && ctrl[1] && ctrl[2]) : 1'b0;

  // Mode B candidate / risk datapath.
  wire book_valid_ev = (ev_instrument < 8'd4) ? book_valid[ev_instrument[1:0]] : 1'b0;
  wire signed [63:0] neg_ofi_threshold = -ofi_threshold;
  wire cand_buy = book_valid_ev && (ev_ap != 64'd0) && (mode_b_ofi_acc > ofi_threshold) && !mode_b_micro_dbz;
  wire cand_sell = book_valid_ev && (ev_bp != 64'd0) && (mode_b_ofi_acc < neg_ofi_threshold) &&
                   (position > 64'sd0) && !mode_b_micro_dbz;

  wire signed [64:0] pos_qty_signed = $signed({1'b0, mode_b_risk_qty});
  wire signed [64:0] pos_next_wide = mode_b_side
    ? ($signed({position[63], position}) + pos_qty_signed)
    : ($signed({position[63], position}) - pos_qty_signed);
  wire signed [64:0] pos_max65 = $signed({1'b0, 64'h7FFFFFFFFFFFFFFF});
  wire signed [64:0] pos_min65 = $signed({1'b1, 64'h8000000000000000});
  wire [63:0] pos_next_sat = (pos_next_wide > pos_max65) ? 64'h7FFFFFFFFFFFFFFF :
                             (pos_next_wide < pos_min65) ? 64'h8000000000000000 :
                             pos_next_wide[63:0];
  wire [64:0] exp_sum = {1'b0, exposure} + {1'b0, exp_result};
  wire exp_sum_overflow = exp_overflow || exp_sum[64];

  // Engine input muxes.
  wire mode_a_ofi = (parser_state == P_A_ISSUE) && (hdr_eng == 8'd0);
  wire mode_a_fix = (parser_state == P_A_ISSUE) && (hdr_eng == 8'd1);
  wire mode_a_micro = (parser_state == P_A_ISSUE) && (hdr_eng == 8'd2);
  wire mode_a_risk = (parser_state == P_A_ISSUE) && (hdr_eng == 8'd3);

  assign ofi_in_valid = mode_b_active ? (mode_b_state == B_ISSUE && !mode_b_ofi_issued) : mode_a_ofi;
  assign ofi_bp = mode_b_active ? ev_bp : pkt_w1;
  assign ofi_bq = mode_b_active ? ev_bq : pkt_w2;
  assign ofi_ap = mode_b_active ? ev_ap : pkt_w3;
  assign ofi_aq = mode_b_active ? ev_aq : pkt_w4;

  assign fix_in_valid = mode_a_fix;
  assign fix_a = pkt_w1;
  assign fix_b = pkt_w2;

  assign micro_in_valid = mode_b_active ? (mode_b_state == B_ISSUE && !mode_b_micro_issued) : mode_a_micro;
  assign micro_bp = mode_b_active ? ev_bp : pkt_w1;
  assign micro_bq = mode_b_active ? ev_bq : pkt_w2;
  assign micro_ap = mode_b_active ? ev_ap : pkt_w3;
  assign micro_aq = mode_b_active ? ev_aq : pkt_w4;

  wire mode_a_risk_kill = hdr_flags[1] || safety_kill;
  wire mode_a_risk_stale = hdr_flags[2] || safety_stale;
  assign risk_in_valid = mode_b_active ? (mode_b_state == B_RISK_ISSUE) : mode_a_risk;
  assign risk_side_buy = mode_b_active ? mode_b_side : hdr_flags[0];
  assign risk_quantity = mode_b_active ? mode_b_risk_qty : pkt_w1;
  assign risk_price = mode_b_active ? mode_b_risk_price : pkt_w2;
  assign risk_position = mode_b_active ? position : $signed(pkt_w3);
  assign risk_exposure = mode_b_active ? exposure : pkt_w4;
  assign risk_max_order_qty = max_order_qty;
  assign risk_max_order_notional = max_order_notional;
  assign risk_max_position = max_position;
  assign risk_max_exposure = max_exposure;
  assign risk_price_tick = price_tick;
  assign risk_quantity_lot = quantity_lot;
  assign risk_kill = mode_b_active ? mode_b_risk_kill : mode_a_risk_kill;
  assign risk_stale = mode_b_active ? mode_b_risk_stale : mode_a_risk_stale;

  // Queue push/pop combinational conditions.
  wire mode_a_engine_in_ready = (hdr_eng == 8'd0) ? ofi_in_ready :
                                (hdr_eng == 8'd1) ? fix_in_ready :
                                (hdr_eng == 8'd2) ? micro_in_ready :
                                (hdr_eng == 8'd3) ? risk_in_ready : 1'b0;
  wire push_from_mode_a = (parser_state == P_A_ISSUE) && mode_a_engine_in_ready;
  wire push_from_error = (parser_state == P_DECODE) && hdr_malformed && !q_full;
  wire push_from_disabled_mode_a = (parser_state == P_DECODE) && (hdr_eng <= 8'd3) &&
                                   !hdr_malformed && !hdr_engine_enabled && !q_full;
  wire push_from_disabled_mode_b = (parser_state == P_DECODE) && (hdr_eng == 8'd4) &&
                                   !hdr_malformed && !hdr_engine_enabled &&
                                   q_empty && !mode_b_active && (eng_busy == 4'd0);
  wire push_q = push_from_mode_a || push_from_error ||
                push_from_disabled_mode_a || push_from_disabled_mode_b;
  wire push_error_any = push_from_error || push_from_disabled_mode_a || push_from_disabled_mode_b;
  wire [7:0] push_error_status = push_from_error ? hdr_error_status : 8'd4;
  wire pop_q = !out_buf_valid && !q_empty && q_done[q_head] && !mode_b_active;

  wire [7:0] mode_a_risk_init_err = mode_a_risk ? {3'b000, mode_a_risk_stale, mode_a_risk_kill, 3'b000} : 8'd0;

  // Mode B output fields.
  wire [7:0] mode_b_err_flags = {mode_b_exp_overflow, mode_b_accept, mode_b_candidate,
                                 mode_b_risk_stale, mode_b_risk_kill,
                                 (mode_b_candidate && !mode_b_accept),
                                 mode_b_micro_dbz, 1'b0};
  wire [31:0] mode_b_decision_word = {8'd0, ev_instrument, mode_b_reject_code, 4'd0,
                                      mode_b_micro_dbz, mode_b_candidate, mode_b_side, mode_b_accept};

  // Engine completion events for counters.
  wire ev_eng0_done = ofi_out_valid && !mode_b_active && eng_busy[0];
  wire ev_eng1_done = fix_out_valid && !mode_b_active && eng_busy[1];
  wire ev_eng2_done = micro_out_valid && !mode_b_active && eng_busy[2];
  wire ev_eng3_done = risk_out_valid && !mode_b_active && eng_busy[3];
  wire ev_risk_accept = risk_out_valid && risk_accept_eff;
  wire ev_risk_reject = risk_out_valid && !risk_accept_eff;
  wire ev_mul_overflow = fix_out_valid && fix_overflow;
  wire ev_fifo_overflow = dma_fifo_overflow_pulse;

  // ---------------- Packet engine / queue / output ----------------
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      parser_state <= P_IDLE; fetch_idx <= 3'd0; pkt_valid <= 1'b0;
      out_buf_valid <= 1'b0; out_beat_idx <= 3'd0; out_expected_seq <= 16'd0;
      q_head <= 2'd0; q_tail <= 2'd0; q_count <= 3'd0;
      q_valid <= 4'd0; q_done <= 4'd0;
      eng_busy <= 4'd0;
      mode_b_state <= B_IDLE;
      mode_b_ofi_issued <= 1'b0; mode_b_micro_issued <= 1'b0;
      mode_b_ofi_done <= 1'b0; mode_b_micro_done <= 1'b0; mode_b_risk_done <= 1'b0;
      mode_b_micro_dbz <= 1'b0; mode_b_risk_accept_eff <= 1'b0; mode_b_risk_code <= 8'd0;
      mode_b_risk_kill <= 1'b0; mode_b_risk_stale <= 1'b0;
      mode_b_candidate <= 1'b0; mode_b_accept <= 1'b0; mode_b_side <= 1'b0;
      mode_b_reject_code <= 8'd0; mode_b_exp_overflow <= 1'b0;
      book_valid <= 4'd0; position <= 64'sd0; exposure <= 64'd0;
      ev_packet_error_pulse <= 1'b0; last_packet_error <= 8'd0;
      ev_mode_b_start_pulse <= 1'b0; ev_mode_b_reject_pulse <= 1'b0;
      ev_mode_b_done_pulse <= 1'b0; ev_exp_overflow_pulse <= 1'b0;
      exp_start_pulse <= 1'b0;
    end else if (core_soft_reset_pulse) begin
      parser_state <= P_IDLE; fetch_idx <= 3'd0; pkt_valid <= 1'b0;
      out_buf_valid <= 1'b0; out_beat_idx <= 3'd0; out_expected_seq <= 16'd0;
      q_head <= 2'd0; q_tail <= 2'd0; q_count <= 3'd0;
      q_valid <= 4'd0; q_done <= 4'd0;
      eng_busy <= 4'd0;
      mode_b_state <= B_IDLE;
      mode_b_ofi_issued <= 1'b0; mode_b_micro_issued <= 1'b0;
      mode_b_ofi_done <= 1'b0; mode_b_micro_done <= 1'b0; mode_b_risk_done <= 1'b0;
      mode_b_candidate <= 1'b0; mode_b_accept <= 1'b0; mode_b_exp_overflow <= 1'b0;
      book_valid <= 4'd0; position <= 64'sd0; exposure <= 64'd0;
      ev_packet_error_pulse <= 1'b0; ev_mode_b_start_pulse <= 1'b0;
      ev_mode_b_reject_pulse <= 1'b0; ev_mode_b_done_pulse <= 1'b0;
      ev_exp_overflow_pulse <= 1'b0;
      exp_start_pulse <= 1'b0;
    end else begin
      ev_packet_error_pulse <= 1'b0;
      ev_mode_b_start_pulse <= 1'b0;
      ev_mode_b_reject_pulse <= 1'b0;
      ev_mode_b_done_pulse <= 1'b0;
      ev_exp_overflow_pulse <= 1'b0;
      exp_start_pulse <= 1'b0;

      // Output stream handshake.
      if (dma_out_valid && dma_out_ready) begin
        if (out_beat_idx == 3'd7) begin
          out_buf_valid <= 1'b0;
          out_beat_idx <= 3'd0;
        end else begin
          out_beat_idx <= out_beat_idx + 3'd1;
        end
      end

      // Engine result capture.
      if (ofi_out_valid && !mode_b_active && eng_busy[0]) begin
        q_result[eng_slot[0]] <= ofi_acc;
        q_done[eng_slot[0]] <= 1'b1;
        eng_busy[0] <= 1'b0;
      end
      if (fix_out_valid && !mode_b_active && eng_busy[1]) begin
        q_result[eng_slot[1]] <= fix_result;
        q_err[eng_slot[1]][0] <= fix_overflow;
        q_done[eng_slot[1]] <= 1'b1;
        eng_busy[1] <= 1'b0;
      end
      if (micro_out_valid && !mode_b_active && eng_busy[2]) begin
        q_result[eng_slot[2]] <= micro_val;
        q_err[eng_slot[2]][1] <= micro_dbz;
        q_done[eng_slot[2]] <= 1'b1;
        eng_busy[2] <= 1'b0;
      end
      if (risk_out_valid && !mode_b_active && eng_busy[3]) begin
        q_result[eng_slot[3]] <= {63'd0, risk_accept_eff};
        q_err[eng_slot[3]][2] <= !risk_accept_eff;
        q_aux[eng_slot[3]] <= risk_code_eff;
        q_done[eng_slot[3]] <= 1'b1;
        eng_busy[3] <= 1'b0;
      end
      if (ofi_out_valid && mode_b_active) begin
        mode_b_ofi_acc <= ofi_acc;
        mode_b_ofi_done <= 1'b1;
      end
      if (micro_out_valid && mode_b_active) begin
        mode_b_micro_val <= micro_val;
        mode_b_micro_dbz <= micro_dbz;
        mode_b_micro_done <= 1'b1;
      end
      if (risk_out_valid && mode_b_active) begin
        mode_b_risk_accept_eff <= risk_accept_eff;
        mode_b_risk_code <= risk_code_eff;
        mode_b_risk_done <= 1'b1;
      end

      // Parser.
      case (parser_state)
        P_IDLE: begin
          // Mode B: the input packet buffer is free once B_EMIT has copied the
          // result into out_buf, so the next packet may be fetched while the
          // previous output packet is still draining (B_WAIT_EMIT).  This
          // overlaps the 8-beat input fetch with output DMA and microprice.
          if (!pkt_valid && (!mode_b_active || (mode_b_state == B_WAIT_EMIT)) && dma_in_valid) begin
            parser_state <= P_FETCH;
            fetch_idx <= 3'd0;
          end
        end
        P_FETCH: begin
          if (dma_in_valid && dma_in_ready) begin
            case (fetch_idx)
              3'd0: hdr_word <= dma_in_data;
              3'd1: pkt_w1 <= dma_in_data;
              3'd2: pkt_w2 <= dma_in_data;
              3'd3: pkt_w3 <= dma_in_data;
              3'd4: pkt_w4 <= dma_in_data;
              3'd5: pkt_w5 <= dma_in_data;
              default: ;
            endcase
            if (fetch_idx == 3'd7) begin
              parser_state <= P_DECODE;
              pkt_valid <= 1'b1;
            end else begin
              fetch_idx <= fetch_idx + 3'd1;
            end
          end
        end
        P_DECODE: begin
          if (hdr_malformed) begin
            if (!q_full) begin
              pkt_valid <= 1'b0;
              parser_state <= P_IDLE;
            end
          end else if (hdr_eng == 8'd4) begin
            if (!hdr_engine_enabled) begin
              if (q_empty && !mode_b_active && (eng_busy == 4'd0)) begin
                pkt_valid <= 1'b0;
                parser_state <= P_IDLE;
              end
            end else if (q_empty && !mode_b_active && (eng_busy == 4'd0)) begin
              mode_b_ofi_issued <= 1'b0; mode_b_micro_issued <= 1'b0;
              mode_b_ofi_done <= 1'b0; mode_b_micro_done <= 1'b0; mode_b_risk_done <= 1'b0;
              mode_b_candidate <= 1'b0; mode_b_accept <= 1'b0; mode_b_side <= 1'b0;
              mode_b_reject_code <= 8'd0;
              mode_b_exp_overflow <= 1'b0; mode_b_risk_kill <= 1'b0; mode_b_risk_stale <= 1'b0;
              if (hdr_flags[7:0] < 8'd4) book_valid[hdr_flags[1:0]] <= 1'b1;
              mode_b_state <= B_ISSUE;
              pkt_valid <= 1'b0;
              parser_state <= P_IDLE;
              ev_mode_b_start_pulse <= 1'b1;
            end
          end else begin
            if (!hdr_engine_enabled) begin
              if (!q_full) begin
                pkt_valid <= 1'b0;
                parser_state <= P_IDLE;
              end
            end else if (!q_full && !eng_busy[hdr_eng[1:0]] && !mode_b_active) begin
              parser_state <= P_A_ISSUE;
            end
          end
        end
        P_A_ISSUE: begin
          if (mode_a_engine_in_ready) begin
            pkt_valid <= 1'b0;
            parser_state <= P_IDLE;
          end
        end
        default: parser_state <= P_IDLE;
      endcase

      // Mode B FSM.
      case (mode_b_state)
        B_IDLE: ;
        B_ISSUE: begin
          if (ofi_in_valid && ofi_in_ready) mode_b_ofi_issued <= 1'b1;
          if (micro_in_valid && micro_in_ready) mode_b_micro_issued <= 1'b1;
          if ((mode_b_ofi_issued || (ofi_in_valid && ofi_in_ready)) &&
              (mode_b_micro_issued || (micro_in_valid && micro_in_ready))) begin
            mode_b_state <= B_WAIT;
          end
        end
        B_WAIT: begin
          if (mode_b_ofi_done && mode_b_micro_done) mode_b_state <= B_CAND;
        end
        B_CAND: begin
          if (cand_buy || cand_sell) begin
            mode_b_side <= cand_buy;
            mode_b_risk_price <= cand_buy ? ev_ap : ev_bp;
            mode_b_risk_qty <= cand_buy ? quote_qty :
              ((quote_qty < $unsigned(position)) ? quote_qty : $unsigned(position));
            mode_b_risk_kill <= safety_kill;
            mode_b_risk_stale <= safety_stale;
            mode_b_candidate <= 1'b1;
            mode_b_side <= cand_buy;
            mode_b_state <= B_RISK_ISSUE;
          end else begin
            mode_b_candidate <= 1'b0;
            mode_b_accept <= 1'b0;
            mode_b_side <= 1'b0;
            mode_b_reject_code <= 8'd0;
            mode_b_state <= B_EMIT;
          end
        end
        B_RISK_ISSUE: begin
          if (risk_in_valid && risk_in_ready) mode_b_state <= B_RISK_WAIT;
        end
        B_RISK_WAIT: begin
          if (mode_b_risk_done) begin
            if (mode_b_risk_accept_eff) begin
              position <= pos_next_sat;
              mode_b_accept <= 1'b1;
              mode_b_reject_code <= 8'd0;
              mode_b_exp_overflow <= 1'b0;
              exp_start_pulse <= 1'b1;
              exp_price <= mode_b_risk_price;
              exp_qty <= mode_b_risk_qty;
              mode_b_state <= B_EXP_WAIT;
            end else begin
              mode_b_accept <= 1'b0;
              mode_b_reject_code <= mode_b_risk_code;
              ev_mode_b_reject_pulse <= 1'b1;
              mode_b_state <= B_EMIT;
            end
          end
        end
        B_EXP_WAIT: begin
          if (exp_done) begin
            if (exp_sum_overflow) begin
              exposure <= 64'hFFFFFFFFFFFFFFFF;
              mode_b_exp_overflow <= 1'b1;
              ev_exp_overflow_pulse <= 1'b1;
            end else begin
              exposure <= exp_sum[63:0];
              mode_b_exp_overflow <= 1'b0;
            end
            mode_b_state <= B_EMIT;
          end
        end
        B_EMIT: begin
          if (!out_buf_valid) begin
            out_buf[0] <= {8'h01, 8'd4, ev_seq, 8'd0, mode_b_err_flags,
                           mode_b_reject_code, ev_instrument};
            out_buf[1] <= mode_b_micro_val;
            out_buf[2] <= mode_b_ofi_acc;
            out_buf[3] <= {32'd0, mode_b_decision_word};
            out_buf[4] <= mode_b_accept ? mode_b_risk_price : 64'd0;
            out_buf[5] <= mode_b_accept ? mode_b_risk_qty : 64'd0;
            out_buf[6] <= ev_ts;
            out_buf[7] <= position;
            out_buf_valid <= 1'b1;
            out_beat_idx <= 3'd0;
            out_expected_seq <= ev_seq;
            mode_b_state <= B_WAIT_EMIT;
          end
        end
        B_WAIT_EMIT: begin
          if (out_pkt_last_fire) begin
            ev_mode_b_done_pulse <= 1'b1;
            mode_b_state <= B_IDLE;
          end
        end
        default: mode_b_state <= B_IDLE;
      endcase

      // Queue push/pop.
      if (push_q) begin
        q_valid[q_tail] <= 1'b1;
        q_tail <= q_tail + 2'd1;
        if (push_from_mode_a) begin
          q_engine[q_tail] <= hdr_eng;
          q_seq[q_tail] <= hdr_seq;
          q_status[q_tail] <= 8'd0;
          q_err[q_tail] <= mode_a_risk_init_err;
          q_aux[q_tail] <= 8'd0;
          q_result[q_tail] <= 64'd0;
          q_done[q_tail] <= 1'b0;
          eng_busy[hdr_eng[1:0]] <= 1'b1;
          eng_slot[hdr_eng[1:0]] <= q_tail;
        end else begin
          q_engine[q_tail] <= hdr_eng;
          q_seq[q_tail] <= hdr_seq;
          q_status[q_tail] <= push_error_status;
          q_err[q_tail] <= 8'd0;
          q_aux[q_tail] <= 8'd0;
          q_result[q_tail] <= 64'd0;
          q_done[q_tail] <= 1'b1;
          last_packet_error <= push_error_status;
          ev_packet_error_pulse <= 1'b1;
        end
      end
      if (pop_q) begin
        q_valid[q_head] <= 1'b0;
        q_done[q_head] <= 1'b0;
        q_head <= q_head + 2'd1;
        out_buf[0] <= {8'h01, q_engine[q_head], q_seq[q_head], q_status[q_head],
                       q_err[q_head], q_aux[q_head], 8'h00};
        out_buf[1] <= q_result[q_head];
        out_buf[2] <= 64'd0;
        out_buf[3] <= 64'd0;
        out_buf[4] <= 64'd0;
        out_buf[5] <= 64'd0;
        out_buf[6] <= 64'd0;
        out_buf[7] <= 64'd0;
        out_buf_valid <= 1'b1;
        out_beat_idx <= 3'd0;
        out_expected_seq <= q_seq[q_head];
      end
      case ({push_q, pop_q})
        2'b10: q_count <= q_count + 3'd1;
        2'b01: q_count <= q_count - 3'd1;
        default: q_count <= q_count;
      endcase
    end
  end

  // ---------------- Safety / config / IRQ registers ----------------
  wire ev_emergency_set = (ext_emergency_level || emergency_write_req) && !emergency_stop;
  wire ev_watchdog_expire = ctrl_eff_wd_en && !watchdog_expired &&
                            (watchdog_timeout == 32'd0 || watchdog_counter >= watchdog_timeout - 32'd1);
  wire ev_dma_done_rise = dma_done && !prev_dma_done;
  wire ev_dma_error_rise = dma_error && !prev_dma_error;
  wire ev_dma_abort_rise = dma_aborted && !prev_dma_aborted;

  reg wr_addr_recognized;
  always @* begin
    case (wr_addr)
      REG_CTRL, REG_IRQ_STATUS, REG_IRQ_MASK, REG_WATCHDOG_CTRL, REG_WATCHDOG_TIMEOUT,
      REG_EMERGENCY_STOP, REG_EMERGENCY_CLEAR, REG_OFI_THRESHOLD_LO, REG_OFI_THRESHOLD_HI,
      REG_QUOTE_QTY_LO, REG_QUOTE_QTY_HI, REG_MAX_ORDER_QTY_LO, REG_MAX_ORDER_QTY_HI,
      REG_MAX_ORDER_NOTIONAL_LO, REG_MAX_ORDER_NOTIONAL_HI, REG_MAX_POSITION_LO,
      REG_MAX_POSITION_HI, REG_MAX_EXPOSURE_LO, REG_MAX_EXPOSURE_HI, REG_PRICE_TICK_LO,
      REG_PRICE_TICK_HI, REG_QUANTITY_LOT_LO, REG_QUANTITY_LOT_HI,
      REG_DMA_SRC, REG_DMA_DST, REG_DMA_BEATS, REG_DMA_CTRL, REG_SAFETY_CTRL:
        wr_addr_recognized = 1'b1;
      default: wr_addr_recognized = 1'b0;
    endcase
  end
  wire ev_wr_error = wr_commit && !wr_addr_recognized;
  wire ev_protocol_error = ev_packet_error_pulse || ev_wr_error || ev_exp_overflow_pulse;

  // Soft reset sequencing: abort DMA cleanly, then pulse core reset.
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      soft_reset_pending <= 1'b0;
      core_soft_reset_pulse <= 1'b0;
      reset_count <= 32'd0;
    end else begin
      core_soft_reset_pulse <= 1'b0;
      if (soft_reset_req) soft_reset_pending <= 1'b1;
      if (soft_reset_pending && !dma_busy) begin
        core_soft_reset_pulse <= 1'b1;
        soft_reset_pending <= 1'b0;
        reset_count <= reset_count + 32'd1;
      end
    end
  end

  // Emergency stop is sticky through ordinary soft reset; only the documented
  // magic write clears it.
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) emergency_stop <= 1'b0;
    else begin
      if (ev_emergency_set) emergency_stop <= 1'b1;
      else if (emergency_clear_valid) emergency_stop <= 1'b0;
    end
  end

  // IRQ status/mask and config registers.
  wire ev_any_irq = ev_fifo_overflow || ev_risk_accept || ev_risk_reject ||
                    ev_watchdog_expire || ev_emergency_set || ev_mul_overflow ||
                    ev_protocol_error || ev_dma_done_rise || ev_dma_error_rise;
  reg [31:0] irq_status_next;
  always @* begin
    irq_status_next = irq_status;
    if (wr_commit && (wr_addr == REG_IRQ_STATUS)) irq_status_next = irq_status_next & ~(wr_data & wmask);
    if (ev_fifo_overflow) irq_status_next[0] = 1'b1;
    if (ev_risk_accept) irq_status_next[1] = 1'b1;
    if (ev_risk_reject) irq_status_next[2] = 1'b1;
    if (ev_watchdog_expire) irq_status_next[3] = 1'b1;
    if (ev_emergency_set) irq_status_next[4] = 1'b1;
    if (ev_mul_overflow) irq_status_next[5] = 1'b1;
    if (ev_protocol_error) irq_status_next[6] = 1'b1;
    if (ev_dma_done_rise) irq_status_next[7] = 1'b1;
    if (ev_dma_error_rise) irq_status_next[8] = 1'b1;
  end

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      ctrl <= TC11_CTRL_RESET;
      irq_status <= 32'd0; irq_mask <= 32'd0;
      watchdog_timeout <= 32'h00010000; watchdog_counter <= 32'd0;
      watchdog_expired <= 1'b0; safety_ctrl <= 3'd0;
      ofi_threshold <= 64'sd0; quote_qty <= QUOTE_QTY_DEFAULT;
      max_order_qty <= MAX_ORDER_QTY_DEFAULT; max_order_notional <= MAX_ORDER_NOTIONAL_DEFAULT;
      max_position <= MAX_POSITION_DEFAULT; max_exposure <= MAX_EXPOSURE_DEFAULT;
      price_tick <= PRICE_TICK_DEFAULT; quantity_lot <= QUANTITY_LOT_DEFAULT;
      cycle_counter <= 64'd0;
      dma_src_reg <= 32'd0; dma_dst_reg <= 32'd0; dma_beats_reg <= 32'd0;
      dma_start_pulse <= 1'b0; dma_abort_pulse <= 1'b0; dma_clear_status_pulse <= 1'b0;
      fixed_mul_overflow_latched <= 1'b0; dma_overflow_latched <= 1'b0;
      last_microprice <= 64'd0; last_ofi <= 64'd0;
      last_reject_code <= 8'd0; last_reject_instrument <= 8'd0; last_reject_valid <= 1'b0;
      prev_dma_done <= 1'b0; prev_dma_error <= 1'b0; prev_dma_aborted <= 1'b0;
    end else begin
      dma_start_pulse <= 1'b0;
      dma_abort_pulse <= 1'b0;
      dma_clear_status_pulse <= 1'b0;
      prev_dma_done <= dma_done;
      prev_dma_error <= dma_error;
      prev_dma_aborted <= dma_aborted;

      if (core_soft_reset_pulse) begin
        ctrl <= TC11_CTRL_RESET;
        irq_status <= 32'd0; irq_mask <= 32'd0;
        watchdog_timeout <= 32'h00010000; watchdog_counter <= 32'd0;
        watchdog_expired <= 1'b0; safety_ctrl <= 3'd0;
        ofi_threshold <= 64'sd0; quote_qty <= QUOTE_QTY_DEFAULT;
        max_order_qty <= MAX_ORDER_QTY_DEFAULT; max_order_notional <= MAX_ORDER_NOTIONAL_DEFAULT;
        max_position <= MAX_POSITION_DEFAULT; max_exposure <= MAX_EXPOSURE_DEFAULT;
        price_tick <= PRICE_TICK_DEFAULT; quantity_lot <= QUANTITY_LOT_DEFAULT;
        cycle_counter <= 64'd0;
        dma_src_reg <= 32'd0; dma_dst_reg <= 32'd0; dma_beats_reg <= 32'd0;
        fixed_mul_overflow_latched <= 1'b0; dma_overflow_latched <= 1'b0;
        last_microprice <= 64'd0; last_ofi <= 64'd0;
        last_reject_code <= 8'd0; last_reject_instrument <= 8'd0; last_reject_valid <= 1'b0;
      end else begin
        cycle_counter <= cycle_counter + 64'd1;

        // Watchdog.
        if (ctrl[6] && !watchdog_expired) begin
          if (ev_watchdog_expire) watchdog_expired <= 1'b1;
          else watchdog_counter <= watchdog_counter + 32'd1;
        end
        if (wr_commit && (wr_addr == REG_WATCHDOG_CTRL) && wr_strb[0]) begin
          ctrl[6] <= wr_data[1];
          if (wr_data[0]) watchdog_counter <= 32'd0;
        end
        if (emergency_clear_valid) begin
          watchdog_expired <= 1'b0;
          watchdog_counter <= 32'd0;
        end

        // IRQ and status events.
        irq_status <= irq_status_next;
        if (wr_commit && (wr_addr == REG_IRQ_MASK)) irq_mask <= (irq_mask & ~wmask) | (wr_data & wmask);
        if (ev_mul_overflow) fixed_mul_overflow_latched <= 1'b1;
        if (ev_fifo_overflow) dma_overflow_latched <= 1'b1;
        if (micro_out_valid) last_microprice <= micro_val;
        if (ofi_out_valid) last_ofi <= ofi_acc;
        if (risk_out_valid && !risk_accept_eff) begin
          last_reject_code <= risk_code_eff;
          last_reject_instrument <= mode_b_active ? ev_instrument : 8'd0;
          last_reject_valid <= 1'b1;
        end

        // Register writes.
        if (wr_commit) begin
          case (wr_addr)
            REG_CTRL: ctrl <= ((ctrl & ~wmask) | (wr_data & wmask)) & 32'h0000007F;
            REG_WATCHDOG_TIMEOUT: watchdog_timeout <= (watchdog_timeout & ~wmask) | (wr_data & wmask);
            REG_SAFETY_CTRL: begin
              if (wr_strb[0]) begin
                safety_ctrl[0] <= wr_data[0];
                safety_ctrl[1] <= wr_data[1];
                safety_ctrl[2] <= wr_data[2];
              end
            end
            REG_OFI_THRESHOLD_LO: if (wr_strb == 4'hF) ofi_threshold[31:0] <= wr_data;
            REG_OFI_THRESHOLD_HI: if (wr_strb == 4'hF) ofi_threshold[63:32] <= wr_data;
            REG_QUOTE_QTY_LO: if (wr_strb == 4'hF) quote_qty[31:0] <= wr_data;
            REG_QUOTE_QTY_HI: if (wr_strb == 4'hF) quote_qty[63:32] <= wr_data;
            REG_MAX_ORDER_QTY_LO: if (wr_strb == 4'hF) max_order_qty[31:0] <= wr_data;
            REG_MAX_ORDER_QTY_HI: if (wr_strb == 4'hF) max_order_qty[63:32] <= wr_data;
            REG_MAX_ORDER_NOTIONAL_LO: if (wr_strb == 4'hF) max_order_notional[31:0] <= wr_data;
            REG_MAX_ORDER_NOTIONAL_HI: if (wr_strb == 4'hF) max_order_notional[63:32] <= wr_data;
            REG_MAX_POSITION_LO: if (wr_strb == 4'hF) max_position[31:0] <= wr_data;
            REG_MAX_POSITION_HI: if (wr_strb == 4'hF) max_position[63:32] <= wr_data;
            REG_MAX_EXPOSURE_LO: if (wr_strb == 4'hF) max_exposure[31:0] <= wr_data;
            REG_MAX_EXPOSURE_HI: if (wr_strb == 4'hF) max_exposure[63:32] <= wr_data;
            REG_PRICE_TICK_LO: if (wr_strb == 4'hF) price_tick[31:0] <= wr_data;
            REG_PRICE_TICK_HI: if (wr_strb == 4'hF) price_tick[63:32] <= wr_data;
            REG_QUANTITY_LOT_LO: if (wr_strb == 4'hF) quantity_lot[31:0] <= wr_data;
            REG_QUANTITY_LOT_HI: if (wr_strb == 4'hF) quantity_lot[63:32] <= wr_data;
            REG_DMA_SRC: if (wr_strb == 4'hF) dma_src_reg <= wr_data;
            REG_DMA_DST: if (wr_strb == 4'hF) dma_dst_reg <= wr_data;
            REG_DMA_BEATS: if (wr_strb == 4'hF) dma_beats_reg <= wr_data;
            REG_DMA_CTRL: begin
              if (wr_strb[0]) begin
                if (wr_data[0]) dma_start_pulse <= 1'b1;
                if (wr_data[1]) dma_abort_pulse <= 1'b1;
                if (wr_data[2]) dma_clear_status_pulse <= 1'b1;
              end
            end
            default: ;
          endcase
        end
      end
    end
  end

  // ---------------- Counters ----------------
  wire ev_packet_fetched = (parser_state == P_FETCH) && dma_in_valid && dma_in_ready && (fetch_idx == 3'd7);
  reg [31:0] input_events_count, ofi_updates_count, microprice_done_count, fixed_mul_done_count;
  reg [31:0] risk_checks_count, orders_accepted_count, orders_rejected_count;
  reg [31:0] fifo_overflow_count, error_count, watchdog_resets_count, irq_count;
  reg [31:0] dma_words_emitted_count;
  reg [31:0] packets_submitted, packets_completed, packets_error, decisions_rejected;
  reg [31:0] stall_cycles;
  reg [31:0] eng0_completed, eng1_completed, eng2_completed, eng3_completed, eng4_completed;
  reg [31:0] dma_abort_count;

  wire stall_cond = dma_in_full || dma_out_full;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      input_events_count <= 32'd0; ofi_updates_count <= 32'd0; microprice_done_count <= 32'd0;
      fixed_mul_done_count <= 32'd0; risk_checks_count <= 32'd0;
      orders_accepted_count <= 32'd0; orders_rejected_count <= 32'd0;
      fifo_overflow_count <= 32'd0; error_count <= 32'd0; watchdog_resets_count <= 32'd0;
      irq_count <= 32'd0; dma_words_emitted_count <= 32'd0;
      packets_submitted <= 32'd0; packets_completed <= 32'd0; packets_error <= 32'd0;
      decisions_rejected <= 32'd0;
      stall_cycles <= 32'd0;
      eng0_completed <= 32'd0; eng1_completed <= 32'd0; eng2_completed <= 32'd0;
      eng3_completed <= 32'd0; eng4_completed <= 32'd0; dma_abort_count <= 32'd0;
    end else if (core_soft_reset_pulse) begin
      input_events_count <= 32'd0; ofi_updates_count <= 32'd0; microprice_done_count <= 32'd0;
      fixed_mul_done_count <= 32'd0; risk_checks_count <= 32'd0;
      orders_accepted_count <= 32'd0; orders_rejected_count <= 32'd0;
      fifo_overflow_count <= 32'd0; error_count <= 32'd0; watchdog_resets_count <= 32'd0;
      irq_count <= 32'd0; dma_words_emitted_count <= 32'd0;
      packets_submitted <= 32'd0; packets_completed <= 32'd0; packets_error <= 32'd0;
      decisions_rejected <= 32'd0;
      stall_cycles <= 32'd0;
      eng0_completed <= 32'd0; eng1_completed <= 32'd0; eng2_completed <= 32'd0;
      eng3_completed <= 32'd0; eng4_completed <= 32'd0; dma_abort_count <= 32'd0;
    end else begin
      if (ev_mode_b_start_pulse) input_events_count <= input_events_count + 32'd1;
      if (ofi_out_valid) ofi_updates_count <= ofi_updates_count + 32'd1;
      if (micro_out_valid) microprice_done_count <= microprice_done_count + 32'd1;
      if (fix_out_valid) fixed_mul_done_count <= fixed_mul_done_count + 32'd1;
      if (risk_out_valid) risk_checks_count <= risk_checks_count + 32'd1;
      if (ev_risk_accept) orders_accepted_count <= orders_accepted_count + 32'd1;
      if (ev_risk_reject) orders_rejected_count <= orders_rejected_count + 32'd1;
      if (ev_fifo_overflow) fifo_overflow_count <= fifo_overflow_count + 32'd1;
      if (ev_protocol_error || ev_dma_error_rise) error_count <= error_count + 32'd1;
      if (ev_watchdog_expire) watchdog_resets_count <= watchdog_resets_count + 32'd1;
      if (ev_any_irq) irq_count <= irq_count + 32'd1;
      if (dma_out_valid && dma_out_ready) dma_words_emitted_count <= dma_words_emitted_count + 32'd1;
      if (ev_packet_fetched) packets_submitted <= packets_submitted + 32'd1;
      if (out_pkt_last_fire) packets_completed <= packets_completed + 32'd1;
      if (ev_packet_error_pulse) packets_error <= packets_error + 32'd1;
      if (ev_mode_b_reject_pulse) decisions_rejected <= decisions_rejected + 32'd1;
      if (stall_cond) stall_cycles <= stall_cycles + 32'd1;
      if (ev_eng0_done) eng0_completed <= eng0_completed + 32'd1;
      if (ev_eng1_done) eng1_completed <= eng1_completed + 32'd1;
      if (ev_eng2_done) eng2_completed <= eng2_completed + 32'd1;
      if (ev_eng3_done) eng3_completed <= eng3_completed + 32'd1;
      if (ev_mode_b_done_pulse) eng4_completed <= eng4_completed + 32'd1;
      if (ev_dma_abort_rise) dma_abort_count <= dma_abort_count + 32'd1;
    end
  end
  // ---------------- Register read mux ----------------
  wire [31:0] dma_status_word = {10'd0, dma_aborted, dma_error, dma_done, dma_busy,
                                 dma_out_full, dma_in_full, 3'd0, dma_out_count, 3'd0, dma_in_count};
  wire [31:0] dma_job_status_word = {16'd0, dma_error_code, 4'd0, dma_aborted, dma_error, dma_done, dma_busy};
  wire [31:0] status_word = {15'd0, soft_reset_pending, dma_out_valid, dma_in_valid,
                             dma_aborted, dma_error, dma_done, dma_busy, feed_stale_level,
                             fixed_mul_overflow_latched, 1'b0,
                             (eng_busy[3] || (mode_b_active && (mode_b_state == B_RISK_ISSUE || mode_b_state == B_RISK_WAIT))),
                             (eng_busy[2] || (mode_b_active && (mode_b_state == B_ISSUE || mode_b_state == B_WAIT))),
                             dma_out_full, dma_in_full, emergency_stop, watchdog_expired, ptp_synced_level};
  wire [31:0] last_reject_word = {15'd0, last_reject_valid, last_reject_instrument, last_reject_code};
  wire [31:0] ptp_status_word = {30'd0, ptp_synced_level, 1'b0};

  always @* begin
    case (s_araddr)
      REG_ID: read_data_comb = TC11_ID;
      REG_VERSION: read_data_comb = TC11_VERSION;
      REG_BUILD_ID: read_data_comb = TC11_BUILD_ID;
      REG_CAPABILITIES: read_data_comb = TC11_CAPABILITIES;
      REG_CTRL: read_data_comb = ctrl;
      REG_STATUS: read_data_comb = status_word;
      REG_IRQ_STATUS: read_data_comb = irq_status;
      REG_IRQ_MASK: read_data_comb = irq_mask;
      REG_WATCHDOG_CTRL: read_data_comb = {30'd0, ctrl[6], 1'b0};
      REG_WATCHDOG_TIMEOUT: read_data_comb = watchdog_timeout;
      REG_EMERGENCY_STOP: read_data_comb = {31'd0, emergency_stop};
      REG_EMERGENCY_CLEAR: read_data_comb = 32'd0;
      REG_OFI_THRESHOLD_LO: read_data_comb = ofi_threshold[31:0];
      REG_OFI_THRESHOLD_HI: read_data_comb = ofi_threshold[63:32];
      REG_QUOTE_QTY_LO: read_data_comb = quote_qty[31:0];
      REG_QUOTE_QTY_HI: read_data_comb = quote_qty[63:32];
      REG_MAX_ORDER_QTY_LO: read_data_comb = max_order_qty[31:0];
      REG_MAX_ORDER_QTY_HI: read_data_comb = max_order_qty[63:32];
      REG_MAX_ORDER_NOTIONAL_LO: read_data_comb = max_order_notional[31:0];
      REG_MAX_ORDER_NOTIONAL_HI: read_data_comb = max_order_notional[63:32];
      REG_MAX_POSITION_LO: read_data_comb = max_position[31:0];
      REG_MAX_POSITION_HI: read_data_comb = max_position[63:32];
      REG_MAX_EXPOSURE_LO: read_data_comb = max_exposure[31:0];
      REG_MAX_EXPOSURE_HI: read_data_comb = max_exposure[63:32];
      REG_PRICE_TICK_LO: read_data_comb = price_tick[31:0];
      REG_PRICE_TICK_HI: read_data_comb = price_tick[63:32];
      REG_QUANTITY_LOT_LO: read_data_comb = quantity_lot[31:0];
      REG_QUANTITY_LOT_HI: read_data_comb = quantity_lot[63:32];
      REG_POSITION_LO: read_data_comb = position[31:0];
      REG_POSITION_HI: read_data_comb = position[63:32];
      REG_EXPOSURE_LO: read_data_comb = exposure[31:0];
      REG_EXPOSURE_HI: read_data_comb = exposure[63:32];
      REG_INPUT_EVENTS_COUNT: read_data_comb = input_events_count;
      REG_OFI_UPDATES_COUNT: read_data_comb = ofi_updates_count;
      REG_MICROPRICE_DONE_COUNT: read_data_comb = microprice_done_count;
      REG_FIXED_MUL_DONE_COUNT: read_data_comb = fixed_mul_done_count;
      REG_RISK_CHECKS_COUNT: read_data_comb = risk_checks_count;
      REG_ORDERS_ACCEPTED_COUNT: read_data_comb = orders_accepted_count;
      REG_ORDERS_REJECTED_COUNT: read_data_comb = orders_rejected_count;
      REG_FIFO_OVERFLOW_COUNT: read_data_comb = fifo_overflow_count;
      REG_ERROR_COUNT: read_data_comb = error_count;
      REG_WATCHDOG_RESETS_COUNT: read_data_comb = watchdog_resets_count;
      REG_IRQ_COUNT: read_data_comb = irq_count;
      REG_DMA_WORDS_EMITTED_COUNT: read_data_comb = dma_words_emitted_count;
      REG_DMA_STATUS: read_data_comb = dma_status_word;
      REG_LAST_MICROPRICE_LO: read_data_comb = last_microprice[31:0];
      REG_LAST_MICROPRICE_HI: read_data_comb = last_microprice[63:32];
      REG_LAST_OFI_LO: read_data_comb = last_ofi[31:0];
      REG_LAST_OFI_HI: read_data_comb = last_ofi[63:32];
      REG_LAST_REJECT: read_data_comb = last_reject_word;
      REG_TIMESTAMP_LO: read_data_comb = cycle_counter[31:0];
      REG_TIMESTAMP_HI: read_data_comb = cycle_counter[63:32];
      REG_PTP_PPS_COUNT: read_data_comb = 32'd0;
      REG_PTP_STATUS: read_data_comb = ptp_status_word;
      REG_WATCHDOG_COUNTER: read_data_comb = watchdog_counter;
      REG_DMA_SRC: read_data_comb = dma_src_reg;
      REG_DMA_DST: read_data_comb = dma_dst_reg;
      REG_DMA_BEATS: read_data_comb = dma_beats_reg;
      REG_DMA_CTRL: read_data_comb = 32'd0;
      REG_DMA_JOB_STATUS: read_data_comb = dma_job_status_word;
      REG_DMA_BEATS_READ: read_data_comb = dma_beats_read;
      REG_DMA_BEATS_WRITTEN: read_data_comb = dma_beats_written;
      REG_DMA_ERROR_COUNT: read_data_comb = dma_error_count;
      REG_DMA_JOB_SEQ: read_data_comb = dma_job_seq;
      REG_DMA_LAST_CYCLES: read_data_comb = dma_job_cycles;
      REG_DMA_TOTAL_CYCLES_LO: read_data_comb = dma_total_cycles[31:0];
      REG_DMA_TOTAL_CYCLES_HI: read_data_comb = dma_total_cycles[63:32];
      REG_PACKETS_SUBMITTED: read_data_comb = packets_submitted;
      REG_PACKETS_COMPLETED: read_data_comb = packets_completed;
      REG_PACKETS_ERROR: read_data_comb = packets_error;
      REG_DECISIONS_REJECTED: read_data_comb = decisions_rejected;
      REG_SEQ_MISMATCH_COUNT: read_data_comb = 32'd0;
      REG_STALL_CYCLES: read_data_comb = stall_cycles;
      REG_BACKPRESSURE_EVENTS: read_data_comb = 32'd0;
      REG_MAX_FIFO_IN: read_data_comb = 32'd0;
      REG_MAX_FIFO_OUT: read_data_comb = 32'd0;
      REG_ENG0_COMPLETED: read_data_comb = eng0_completed;
      REG_ENG1_COMPLETED: read_data_comb = eng1_completed;
      REG_ENG2_COMPLETED: read_data_comb = eng2_completed;
      REG_ENG3_COMPLETED: read_data_comb = eng3_completed;
      REG_ENG4_COMPLETED: read_data_comb = eng4_completed;
      REG_SAFETY_CTRL: read_data_comb = {29'd0, safety_ctrl};
      REG_PACKET_ERROR_LAST: read_data_comb = {24'd0, last_packet_error};
      REG_DMA_ABORT_COUNT: read_data_comb = dma_abort_count;
      REG_RESET_COUNT: read_data_comb = reset_count;
      default: read_data_comb = 32'hDEADBEEF;
    endcase
  end
  assign irq = |(irq_status & irq_mask);
`ifdef FORMAL
  assign dbg_emergency_stop = emergency_stop;
  assign dbg_watchdog_expired = watchdog_expired;
  assign dbg_safety_block = safety_block;
  assign dbg_risk_accept_eff = risk_accept_eff;
  assign dbg_risk_out_valid = risk_out_valid;
  assign dbg_risk_code_eff = risk_code_eff;
  assign dbg_soft_reset_pulse = core_soft_reset_pulse;
  assign dbg_emergency_clear_valid = emergency_clear_valid;
  assign dbg_emergency_write_req = emergency_write_req;
  assign dbg_emergency_set = ev_emergency_set;
  assign dbg_parser_state = parser_state;
  assign dbg_mode_b_state = mode_b_state;
  assign dbg_q_count = q_count;
  assign dbg_q_empty = q_empty;
  assign dbg_q_full = q_full;
  assign dbg_push_q = push_q;
  assign dbg_pop_q = pop_q;
  assign dbg_out_buf_valid = out_buf_valid;
  assign dbg_out_beat_idx = out_beat_idx;
  assign dbg_out_data = out_buf[out_beat_idx];
  assign dbg_out_expected_seq = out_expected_seq;
  assign dbg_dma_in_valid = dma_in_valid;
  assign dbg_dma_in_ready = dma_in_ready;
  assign dbg_dma_in_data = dma_in_data;
  assign dbg_dma_out_valid = dma_out_valid;
  assign dbg_dma_out_ready = dma_out_ready;
  assign dbg_dma_out_data = dma_out_data;
  assign dbg_dma_busy = dma_busy;
  assign dbg_dma_done = dma_done;
  assign dbg_dma_error = dma_error;
  assign dbg_dma_aborted = dma_aborted;
  assign dbg_dma_beats_read = dma_beats_read;
  assign dbg_dma_beats_written = dma_beats_written;
  assign dbg_dma_fifo_overflow = dma_fifo_overflow_pulse;
  assign dbg_packets_submitted = packets_submitted;
  assign dbg_packets_completed = packets_completed;
  assign dbg_packets_error = packets_error;
  assign dbg_fifo_overflow_count = fifo_overflow_count;
  assign dbg_irq_status = irq_status;
  assign dbg_irq_mask = irq_mask;
  assign dbg_irq = irq;
  assign dbg_ctrl = ctrl;
  assign dbg_pkt_valid = pkt_valid;
  assign dbg_dma_in_full = dma_in_full;
  assign dbg_dma_out_full = dma_out_full;
`endif
  wire _unused = &{dma_abort_pulse, exp_busy, m_axi_rid, m_axi_bid, 1'b0};
endmodule
