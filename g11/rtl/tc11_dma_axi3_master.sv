// TradingCore G11 PS/PL DMA master for the Zynq-7000 SAXIHP0 port.
//
// AXI3 master (64-bit data, 32-bit address, 6-bit ID) that streams fixed
// 8-beat (64-byte) packets between PS DDR and the TradingCore packet engine:
//
//   DDR -> AXI3 read burst (8 x 64-bit) -> input FIFO -> packet engine
//   packet engine -> output FIFO -> AXI3 write burst (8 x 64-bit) -> DDR
//
// One read burst and one write burst may be outstanding at a time.  No data
// is silently dropped: read bursts are issued only when the input FIFO has
// reserved room for all 8 beats, and write bursts are issued only when the
// output FIFO holds a complete 8-beat packet.
//
// Descriptor format is intentionally simple (single job, no scatter-gather):
//   src_addr, dst_addr, total_beats (must be a multiple of 8; buffers 64-byte
//   aligned).  Scatter-gather is left to software batching.
//
// Reset / abort: a user abort (soft reset) or AXI error stops new bursts and
// drains any already-accepted read/write burst to completion (AXI VALID may
// not be withdrawn), then clears busy and flushes the FIFOs.  This avoids
// leaving the PS HP port mid-transaction.
`timescale 1ns/1ps
module tc11_dma_axi3_master (
  input  wire        clk,
  input  wire        rst_n,

  // Job control (core register file)
  input  wire        start,
  input  wire        abort_req,
  input  wire        clear_status,
  input  wire        soft_reset,
  input  wire [31:0] src_addr,
  input  wire [31:0] dst_addr,
  input  wire [31:0] total_beats,
  output reg         busy,
  output reg         done,
  output reg         error,
  output reg         aborted,
  output reg  [7:0]  error_code,
  output reg  [31:0] beats_read,
  output reg  [31:0] beats_written,
  output reg  [31:0] job_cycles,
  output reg  [63:0] total_cycles,
  output reg  [31:0] job_seq,
  output reg  [31:0] error_count,

  // Stream interface to/from packet engine
  output wire        in_valid,
  input  wire        in_ready,
  output wire [63:0] in_data,
  input  wire        out_valid,
  output wire        out_ready,
  input  wire [63:0] out_data,

  // FIFO status for AXI-Lite status registers
  output wire [4:0]  in_count,
  output wire [4:0]  out_count,
  output wire        in_full,
  output wire        out_full,
  output wire        fifo_overflow_pulse,

  // AXI3 master: read address
  output reg  [31:0] m_axi_araddr,
  output reg  [3:0]  m_axi_arlen,
  output reg  [2:0]  m_axi_arsize,
  output reg  [1:0]  m_axi_arburst,
  output reg  [5:0]  m_axi_arid,
  output reg  [3:0]  m_axi_arcache,
  output reg  [2:0]  m_axi_arprot,
  output reg  [3:0]  m_axi_arqos,
  output reg         m_axi_arvalid,
  input  wire        m_axi_arready,
  // read data
  input  wire [63:0] m_axi_rdata,
  input  wire [1:0]  m_axi_rresp,
  input  wire        m_axi_rlast,
  input  wire        m_axi_rvalid,
  output wire        m_axi_rready,
  input  wire [5:0]  m_axi_rid,
  // write address
  output reg  [31:0] m_axi_awaddr,
  output reg  [3:0]  m_axi_awlen,
  output reg  [2:0]  m_axi_awsize,
  output reg  [1:0]  m_axi_awburst,
  output reg  [5:0]  m_axi_awid,
  output reg  [3:0]  m_axi_awcache,
  output reg  [2:0]  m_axi_awprot,
  output reg  [3:0]  m_axi_awqos,
  output reg         m_axi_awvalid,
  input  wire        m_axi_awready,
  // write data
  output wire [63:0] m_axi_wdata,
  output wire [7:0]  m_axi_wstrb,
  output wire        m_axi_wlast,
  output wire [5:0]  m_axi_wid,
  output wire        m_axi_wvalid,
  input  wire        m_axi_wready,
  // write response
  input  wire [5:0]  m_axi_bid,
  input  wire [1:0]  m_axi_bresp,
  input  wire        m_axi_bvalid,
  output wire        m_axi_bready
`ifdef FORMAL
  , output wire [2:0] dbg_r_state
  , output wire [2:0] dbg_w_state
  , output wire [31:0] dbg_read_remaining
  , output wire [31:0] dbg_write_remaining
  , output wire dbg_halt_issue
  , output wire dbg_abort_user
  , output wire [31:0] dbg_total_beats_latched
  , output wire [31:0] dbg_src_ptr
  , output wire [31:0] dbg_dst_ptr
  , output wire dbg_fifo_flush
  , output wire [3:0] dbg_r_beat_count
  , output wire [3:0] dbg_w_beat_count
`endif
);
  localparam integer FIFO_DEPTH = 16;
  localparam [4:0] FIFO_DEPTH5 = 5'd16;
  localparam integer BURST_BEATS = 8;
  localparam [3:0] BURST_LEN = 4'd7;

  localparam [2:0] R_IDLE = 3'd0, R_AR = 3'd1, R_DATA = 3'd2;
  localparam [2:0] W_IDLE = 3'd0, W_AW = 3'd1, W_DATA = 3'd2, W_RESP = 3'd3;

  reg [2:0] r_state, w_state;
  reg [31:0] src_ptr, dst_ptr, total_beats_latched;
  reg [31:0] read_remaining_beats, write_remaining_beats;
  reg [3:0] r_beat_count, w_beat_count;
  reg       w_valid_r;
  reg [63:0] w_data_r;
  reg       halt_issue;
  reg       abort_user_latched;
  reg       fifo_flush;

  // FIFO reset is synchronous and only asserted when both AXI sides are idle.
  wire fifo_rst_n = rst_n && !fifo_flush;
  wire in_fifo_wr_valid;
  wire in_fifo_wr_ready;
  wire out_fifo_rd_ready;
  wire out_fifo_rd_valid;
  wire [63:0] out_fifo_rd_data;
  wire in_fifo_overflow, in_fifo_underflow, out_fifo_overflow, out_fifo_underflow;
  assign fifo_overflow_pulse = in_fifo_overflow || out_fifo_overflow;

  tc_sync_fifo #(.WIDTH(64), .DEPTH(FIFO_DEPTH)) u_in_fifo (
    .clk(clk), .rst_n(fifo_rst_n),
    .wr_valid(in_fifo_wr_valid && in_fifo_wr_ready), .wr_ready(in_fifo_wr_ready), .wr_data(m_axi_rdata),
    .rd_valid(in_valid), .rd_ready(in_ready), .rd_data(in_data),
    .full(in_full), .empty(), .count(in_count),
    .overflow(in_fifo_overflow), .underflow(in_fifo_underflow)
  );

  tc_sync_fifo #(.WIDTH(64), .DEPTH(FIFO_DEPTH)) u_out_fifo (
    .clk(clk), .rst_n(fifo_rst_n),
    .wr_valid(out_valid && out_ready), .wr_ready(out_ready), .wr_data(out_data),
    .rd_valid(out_fifo_rd_valid), .rd_ready(out_fifo_rd_ready), .rd_data(out_fifo_rd_data),
    .full(out_full), .empty(), .count(out_count),
    .overflow(out_fifo_overflow), .underflow(out_fifo_underflow)
  );

  // Reserve room for a full 8-beat burst before issuing AR.
  wire in_space_for_burst = (in_count <= (FIFO_DEPTH5 - 5'd8));
  wire out_has_burst = (out_count >= 5'd8);

  wire read_idle = (r_state == R_IDLE);
  wire write_idle = (w_state == W_IDLE);

  // Read data channel: accept only while draining an accepted read burst.
  wire r_accept = (r_state == R_DATA) && m_axi_rvalid && in_fifo_wr_ready;
  assign m_axi_rready = (r_state == R_DATA) && in_fifo_wr_ready;
  // Discard read data after halt_issue was raised (abort/error drain).
  wire discard_read = halt_issue || abort_user_latched || error;
  assign in_fifo_wr_valid = (r_state == R_DATA) && m_axi_rvalid && !discard_read;

  // Write data channel: elastic 1-deep output register with fall-through so a
  // ready slave receives one W beat per cycle, while a stalled beat keeps
  // WDATA/WLAST stable (AXI VALID/payload stability) even if abort/error
  // arrives mid-stall.  Normal mode loads from the output FIFO; abort/error
  // drain sends zero beats (WSTRB all ones) to complete the accepted burst.
  wire w_send_zero = halt_issue || abort_user_latched || error;
  wire w_can_load = !w_valid_r || m_axi_wready;
  assign m_axi_wvalid = (w_state == W_DATA) && w_valid_r;
  assign m_axi_wdata  = w_data_r;
  assign m_axi_wstrb  = 8'hFF;
  assign m_axi_wlast  = (w_state == W_DATA) && w_valid_r && (w_beat_count == 4'd7);
  assign m_axi_wid    = 6'd0;
  wire w_fire = m_axi_wvalid && m_axi_wready;
  wire w_last_fire = w_fire && (w_beat_count == 4'd7);
  wire w_load_en = w_can_load && !w_last_fire;
  assign out_fifo_rd_ready = (w_state == W_DATA) && !w_send_zero && w_load_en && out_fifo_rd_valid;
  assign m_axi_bready = (w_state == W_RESP);

  // AXI read response check.  HP0 uses OKAY/EXOKAY; treat non-OKAY as error.
  wire r_resp_bad = (m_axi_rresp != 2'b00) && (m_axi_rresp != 2'b01);

  // Job completion is detected when both AXI sides are idle, all bursts have
  // been issued/answered, and both FIFOs are empty.
  wire job_complete = busy && !halt_issue && !error && !aborted &&
                      (read_remaining_beats == 32'd0) && (write_remaining_beats == 32'd0) &&
                      read_idle && write_idle && (in_count == 5'd0) && (out_count == 5'd0);

  wire both_axi_idle = read_idle && write_idle && !m_axi_arvalid && !m_axi_awvalid;
  wire halt_finish = busy && halt_issue && both_axi_idle && (r_state == R_IDLE) && (w_state == W_IDLE) &&
                     !m_axi_rready && !m_axi_wvalid && !m_axi_bready;

  // Valid job start checks.
  wire start_valid = start && !busy && !abort_req && !halt_issue;
  wire start_align_ok = (src_addr[5:0] == 6'd0) && (dst_addr[5:0] == 6'd0);
  wire start_len_ok = (total_beats != 32'd0) && (total_beats[2:0] == 3'd0);
  wire start_ok = start_valid && start_align_ok && start_len_ok;

  integer i;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      r_state <= R_IDLE; w_state <= W_IDLE;
      src_ptr <= 32'd0; dst_ptr <= 32'd0; total_beats_latched <= 32'd0;
      read_remaining_beats <= 32'd0; write_remaining_beats <= 32'd0;
      r_beat_count <= 4'd0; w_beat_count <= 4'd0;
      w_valid_r <= 1'b0; w_data_r <= 64'd0;
      halt_issue <= 1'b0; abort_user_latched <= 1'b0;
      fifo_flush <= 1'b0;
      busy <= 1'b0; done <= 1'b0; error <= 1'b0; aborted <= 1'b0;
      error_code <= 8'd0;
      beats_read <= 32'd0; beats_written <= 32'd0;
      job_cycles <= 32'd0; total_cycles <= 64'd0;
      job_seq <= 32'd0; error_count <= 32'd0;
      m_axi_araddr <= 32'd0; m_axi_arlen <= BURST_LEN; m_axi_arsize <= 3'd3;
      m_axi_arburst <= 2'b01; m_axi_arid <= 6'd0; m_axi_arcache <= 4'b0010;
      m_axi_arprot <= 3'd0; m_axi_arqos <= 4'd0; m_axi_arvalid <= 1'b0;
      m_axi_awaddr <= 32'd0; m_axi_awlen <= BURST_LEN; m_axi_awsize <= 3'd3;
      m_axi_awburst <= 2'b01; m_axi_awid <= 6'd0; m_axi_awcache <= 4'b0010;
      m_axi_awprot <= 3'd0; m_axi_awqos <= 4'd0; m_axi_awvalid <= 1'b0;
    end else begin
      fifo_flush <= 1'b0;

      if (soft_reset && !busy) begin
        // Core soft reset (only asserted after DMA is idle/aborted): clear all
        // job state and counters and flush the FIFOs.
        r_state <= R_IDLE; w_state <= W_IDLE;
        src_ptr <= 32'd0; dst_ptr <= 32'd0; total_beats_latched <= 32'd0;
        read_remaining_beats <= 32'd0; write_remaining_beats <= 32'd0;
        r_beat_count <= 4'd0; w_beat_count <= 4'd0;
        w_valid_r <= 1'b0; w_data_r <= 64'd0;
        halt_issue <= 1'b0; abort_user_latched <= 1'b0;
        busy <= 1'b0; done <= 1'b0; error <= 1'b0; aborted <= 1'b0;
        error_code <= 8'd0;
        beats_read <= 32'd0; beats_written <= 32'd0;
        job_cycles <= 32'd0; total_cycles <= 64'd0;
        job_seq <= 32'd0; error_count <= 32'd0;
        m_axi_arvalid <= 1'b0; m_axi_awvalid <= 1'b0;
        fifo_flush <= 1'b1;
      end else begin
      // Status clear (never clears busy).
      if (clear_status && !busy) begin
        done <= 1'b0; error <= 1'b0; aborted <= 1'b0; error_code <= 8'd0;
        fifo_flush <= 1'b1;
      end

      // Cycle accounting.
      if (busy) begin
        job_cycles <= job_cycles + 32'd1;
        total_cycles <= total_cycles + 64'd1;
      end

      // Job start.
      if (start) begin
        if (start_valid && !start_ok) begin
          error <= 1'b1;
          error_code <= start_len_ok ? 8'd5 : 8'd4; // 4 bad length, 5 bad alignment
          error_count <= error_count + 32'd1;
          done <= 1'b0; aborted <= 1'b0;
        end else if (start_ok) begin
          busy <= 1'b1; done <= 1'b0; error <= 1'b0; aborted <= 1'b0;
          error_code <= 8'd0;
          src_ptr <= src_addr; dst_ptr <= dst_addr; total_beats_latched <= total_beats;
          read_remaining_beats <= total_beats; write_remaining_beats <= total_beats;
          beats_read <= 32'd0; beats_written <= 32'd0;
          job_cycles <= 32'd0;
          r_state <= R_IDLE; w_state <= W_IDLE;
          r_beat_count <= 4'd0; w_beat_count <= 4'd0; w_valid_r <= 1'b0;
          halt_issue <= 1'b0; abort_user_latched <= 1'b0;
          m_axi_arvalid <= 1'b0; m_axi_awvalid <= 1'b0;
          fifo_flush <= 1'b1;
        end
      end

      // User abort request (soft reset while DMA active).
      if (abort_req && busy && !error && !halt_issue) begin
        halt_issue <= 1'b1;
        abort_user_latched <= 1'b1;
      end

      // ---------------- Read channel FSM ----------------
      case (r_state)
        R_IDLE: begin
          if (busy && !halt_issue && !error && !aborted &&
              (read_remaining_beats >= 32'd8) && in_space_for_burst && !m_axi_arvalid) begin
            m_axi_araddr <= src_ptr;
            m_axi_arlen <= BURST_LEN;
            m_axi_arsize <= 3'd3;
            m_axi_arburst <= 2'b01;
            m_axi_arid <= 6'd0;
            m_axi_arcache <= 4'b0010;
            m_axi_arprot <= 3'd0;
            m_axi_arqos <= 4'd0;
            m_axi_arvalid <= 1'b1;
            r_state <= R_AR;
          end
        end
        R_AR: begin
          if (m_axi_arvalid && m_axi_arready) begin
            m_axi_arvalid <= 1'b0;
            src_ptr <= src_ptr + 32'd64;
            read_remaining_beats <= read_remaining_beats - 32'd8;
            r_beat_count <= 4'd0;
            r_state <= R_DATA;
          end
        end
        R_DATA: begin
          if (m_axi_rvalid && m_axi_rready) begin
            if (!discard_read) beats_read <= beats_read + 32'd1;
            if (r_resp_bad) begin
              error <= 1'b1; error_code <= 8'd1; error_count <= error_count + 32'd1;
              halt_issue <= 1'b1;
            end
            r_beat_count <= r_beat_count + 4'd1;
            if (m_axi_rlast) begin
              if (r_beat_count != 4'd7 && !halt_issue && !error) begin
                error <= 1'b1; error_code <= 8'd1; error_count <= error_count + 32'd1;
                halt_issue <= 1'b1;
              end
              r_state <= R_IDLE;
              r_beat_count <= 4'd0;
            end
          end
        end
        default: r_state <= R_IDLE;
      endcase

      // ---------------- Write channel FSM ----------------
      case (w_state)
        W_IDLE: begin
          if (busy && !halt_issue && !error && !aborted &&
              (write_remaining_beats >= 32'd8) && out_has_burst && !m_axi_awvalid) begin
            m_axi_awaddr <= dst_ptr;
            m_axi_awlen <= BURST_LEN;
            m_axi_awsize <= 3'd3;
            m_axi_awburst <= 2'b01;
            m_axi_awid <= 6'd0;
            m_axi_awcache <= 4'b0010;
            m_axi_awprot <= 3'd0;
            m_axi_awqos <= 4'd0;
            m_axi_awvalid <= 1'b1;
            w_state <= W_AW;
          end
        end
        W_AW: begin
          if (m_axi_awvalid && m_axi_awready) begin
            m_axi_awvalid <= 1'b0;
            dst_ptr <= dst_ptr + 32'd64;
            write_remaining_beats <= write_remaining_beats - 32'd8;
            w_beat_count <= 4'd0;
            w_valid_r <= 1'b0;
            w_state <= W_DATA;
          end
        end
        W_DATA: begin
          if (w_load_en) begin
            if (w_send_zero) begin
              w_data_r  <= 64'd0;
              w_valid_r <= 1'b1;
            end else if (out_fifo_rd_valid) begin
              w_data_r  <= out_fifo_rd_data;
              w_valid_r <= 1'b1;
            end else begin
              w_valid_r <= 1'b0;
            end
          end
          if (w_fire) begin
            beats_written <= beats_written + 32'd1;
            if (w_beat_count == 4'd7) begin
              w_beat_count <= 4'd0;
              w_state <= W_RESP;
              w_valid_r <= 1'b0;
            end else begin
              w_beat_count <= w_beat_count + 4'd1;
            end
          end
        end
        W_RESP: begin
          if (m_axi_bvalid && m_axi_bready) begin
            if (m_axi_bresp != 2'b00 && m_axi_bresp != 2'b01) begin
              error <= 1'b1; error_code <= 8'd2; error_count <= error_count + 32'd1;
              halt_issue <= 1'b1;
            end
            w_state <= W_IDLE;
          end
        end
        default: w_state <= W_IDLE;
      endcase

      // Job completion (normal).
      if (job_complete) begin
        busy <= 1'b0;
        done <= 1'b1;
        job_seq <= job_seq + 32'd1;
        fifo_flush <= 1'b1;
      end

      // Abort / error drain completion.
      if (halt_finish) begin
        busy <= 1'b0;
        done <= 1'b0;
        halt_issue <= 1'b0;
        if (error) begin
          aborted <= 1'b0;
        end else if (abort_user_latched) begin
          aborted <= 1'b1;
        end
        abort_user_latched <= 1'b0;
        fifo_flush <= 1'b1;
      end

      // Error set while idle (e.g. invalid descriptor) should not be cleared
      // by the drain completion unless a valid job starts.
      if (error && !busy && !start) begin
        // keep error sticky until clear_status or next start
      end
      end
    end
  end

`ifdef FORMAL
  assign dbg_r_state = r_state;
  assign dbg_w_state = w_state;
  assign dbg_read_remaining = read_remaining_beats;
  assign dbg_write_remaining = write_remaining_beats;
  assign dbg_halt_issue = halt_issue;
  assign dbg_abort_user = abort_user_latched;
  assign dbg_total_beats_latched = total_beats_latched;
  assign dbg_src_ptr = src_ptr;
  assign dbg_dst_ptr = dst_ptr;
  assign dbg_fifo_flush = fifo_flush;
  assign dbg_r_beat_count = r_beat_count;
  assign dbg_w_beat_count = w_beat_count;
`endif
  wire _unused = &{m_axi_rid, m_axi_bid, 1'b0};
endmodule
