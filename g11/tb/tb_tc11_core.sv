// G11 core simulation testbench: AXI-Lite master + AXI3 HP0 DDR model.
// File-driven streaming scenario plus built-in fault/safety checks.
`timescale 1ns/1ps
module tb_tc11_core;
  localparam integer MEM_WORDS = 131072;
  localparam integer IN_BASE_WORD = 512;     // 0x00001000 >> 3
  localparam integer OUT_BASE_WORD = 65536;  // 0x00080000 >> 3

  reg clk = 1'b0;
  always #10 clk = ~clk;
  reg rst_n = 1'b0;

  // AXI-Lite
  reg [11:0] s_awaddr = 0;
  reg [2:0]  s_awprot = 0;
  reg        s_awvalid = 0;
  wire       s_awready;
  reg [31:0] s_wdata = 0;
  reg [3:0]  s_wstrb = 0;
  reg        s_wvalid = 0;
  wire       s_wready;
  wire [1:0] s_bresp;
  wire       s_bvalid;
  reg        s_bready = 0;
  reg [11:0] s_araddr = 0;
  reg [2:0]  s_arprot = 0;
  reg        s_arvalid = 0;
  wire       s_arready;
  wire [31:0] s_rdata;
  wire [1:0] s_rresp;
  wire       s_rvalid;
  reg        s_rready = 0;
  wire       irq;

  // AXI3 HP0 master from core
  wire [31:0] m_araddr, m_awaddr;
  wire [3:0]  m_arlen, m_awlen, m_arcache, m_awcache;
  wire [2:0]  m_arsize, m_awsize, m_arprot, m_awprot;
  wire [1:0]  m_arburst, m_awburst;
  wire [3:0]  m_arqos, m_awqos;
  wire [5:0]  m_arid, m_awid, m_wid;
  wire        m_arvalid, m_arready, m_awvalid, m_awready;
  wire [63:0] m_wdata;
  wire [7:0]  m_wstrb;
  wire        m_wlast, m_wvalid, m_wready;
  wire [5:0]  m_bid;
  wire [1:0]  m_bresp;
  wire        m_bvalid, m_bready;
  wire [5:0]  m_rid;
  wire [63:0] m_rdata;
  wire [1:0]  m_rresp;
  wire        m_rlast, m_rvalid, m_rready;

  tc11_core dut (
    .clk(clk), .rst_n(rst_n),
    .s_awaddr(s_awaddr), .s_awprot(s_awprot), .s_awvalid(s_awvalid), .s_awready(s_awready),
    .s_wdata(s_wdata), .s_wstrb(s_wstrb), .s_wvalid(s_wvalid), .s_wready(s_wready),
    .s_bresp(s_bresp), .s_bvalid(s_bvalid), .s_bready(s_bready),
    .s_araddr(s_araddr), .s_arprot(s_arprot), .s_arvalid(s_arvalid), .s_arready(s_arready),
    .s_rdata(s_rdata), .s_rresp(s_rresp), .s_rvalid(s_rvalid), .s_rready(s_rready),
    .irq(irq),
    .m_axi_araddr(m_araddr), .m_axi_arlen(m_arlen), .m_axi_arsize(m_arsize),
    .m_axi_arburst(m_arburst), .m_axi_arid(m_arid), .m_axi_arcache(m_arcache),
    .m_axi_arprot(m_arprot), .m_axi_arqos(m_arqos), .m_axi_arvalid(m_arvalid),
    .m_axi_arready(m_arready),
    .m_axi_rdata(m_rdata), .m_axi_rresp(m_rresp), .m_axi_rlast(m_rlast),
    .m_axi_rvalid(m_rvalid), .m_axi_rready(m_rready), .m_axi_rid(m_rid),
    .m_axi_awaddr(m_awaddr), .m_axi_awlen(m_awlen), .m_axi_awsize(m_awsize),
    .m_axi_awburst(m_awburst), .m_axi_awid(m_awid), .m_axi_awcache(m_awcache),
    .m_axi_awprot(m_awprot), .m_axi_awqos(m_awqos), .m_axi_awvalid(m_awvalid),
    .m_axi_awready(m_awready),
    .m_axi_wdata(m_wdata), .m_axi_wstrb(m_wstrb), .m_axi_wlast(m_wlast),
    .m_axi_wid(m_wid), .m_axi_wvalid(m_wvalid), .m_axi_wready(m_wready),
    .m_axi_bid(m_bid), .m_axi_bresp(m_bresp), .m_axi_bvalid(m_bvalid),
    .m_axi_bready(m_bready)
  );

  // ---------------- AXI3 memory slave ----------------
  reg [63:0] mem [0:MEM_WORDS-1];
  integer read_gap = 0;
  integer write_gap = 0;
  integer addr_gap = 0;
  integer i;

  reg r_active = 0;
  reg [16:0] r_base = 0;
  reg [3:0] r_len = 0;
  reg [3:0] r_count = 0;
  reg [5:0] r_id = 0;
  integer r_wait = 0;

  reg w_active = 0;
  reg [16:0] w_base = 0;
  reg [3:0] w_len = 0;
  reg [3:0] w_count = 0;
  reg [5:0] w_id = 0;
  integer w_wait = 0;
  reg b_pending = 0;
  integer b_wait = 0;
  reg [5:0] b_id = 0;
  reg b_valid = 0;
  integer addr_wait_r = 0, addr_wait_w = 0;

  assign m_arready = !r_active && !m_rvalid && (addr_wait_r == 0);
  assign m_awready = !w_active && !b_valid && !b_pending && (addr_wait_w == 0);
  assign m_wready  = w_active && (w_wait == 0);
  assign m_rvalid  = r_active && (r_wait == 0);
  assign m_rdata   = mem[r_base + r_count];
  assign m_rresp   = 2'b00;
  assign m_rid     = r_id;
  assign m_rlast   = m_rvalid && (r_count == r_len);
  assign m_bvalid  = b_valid;
  assign m_bresp   = 2'b00;
  assign m_bid     = b_id;

  always @(posedge clk) begin
    if (!rst_n) begin
      r_active <= 0; w_active <= 0; b_pending <= 0; b_valid <= 0;
      r_wait <= 0; w_wait <= 0; b_wait <= 0;
      r_count <= 0; w_count <= 0;
      addr_wait_r <= 0; addr_wait_w <= 0;
    end else begin
      if (addr_wait_r > 0) addr_wait_r <= addr_wait_r - 1;
      if (addr_wait_w > 0) addr_wait_w <= addr_wait_w - 1;
      if (r_active && r_wait > 0) r_wait <= r_wait - 1;
      if (w_active && w_wait > 0) w_wait <= w_wait - 1;
      if (b_pending && b_wait > 0) b_wait <= b_wait - 1;

      // Read address.
      if (m_arvalid && m_arready) begin
        r_active <= 1;
        r_base <= m_araddr[19:3];
        r_len <= m_arlen;
        r_count <= 0;
        r_id <= m_arid;
        r_wait <= read_gap;
        if (addr_gap > 0) addr_wait_r <= addr_gap;
      end
      // Read data.
      if (m_rvalid && m_rready) begin
        if (r_count == r_len) begin
          r_active <= 0;
          r_count <= 0;
        end else begin
          r_count <= r_count + 1;
          r_wait <= read_gap;
        end
      end
      // Write address.
      if (m_awvalid && m_awready) begin
        w_active <= 1;
        w_base <= m_awaddr[19:3];
        w_len <= m_awlen;
        w_count <= 0;
        w_id <= m_awid;
        w_wait <= write_gap;
        if (addr_gap > 0) addr_wait_w <= addr_gap;
      end
      // Write data.
      if (m_wvalid && m_wready) begin
        mem[w_base + w_count] <= m_wdata;
        if (w_count == w_len) begin
          w_active <= 0;
          w_count <= 0;
          b_pending <= 1;
          b_id <= w_id;
          b_wait <= write_gap;
        end else begin
          w_count <= w_count + 1;
          w_wait <= write_gap;
        end
      end
      // Write response.
      if (b_pending && b_wait == 0 && !b_valid) begin
        b_valid <= 1;
        b_pending <= 0;
      end
      if (b_valid && m_bready) b_valid <= 0;
    end
  end

  // ---------------- AXI-Lite tasks ----------------
  task axi_write(input [11:0] addr, input [31:0] data, input [3:0] strb);
    integer aw_done, w_done;
    begin
      @(negedge clk);
      s_awaddr = addr; s_awvalid = 1'b1;
      s_wdata = data; s_wstrb = strb; s_wvalid = 1'b1;
      s_bready = 1'b0;
      aw_done = 0; w_done = 0;
      while (!(aw_done && w_done)) begin
        @(posedge clk);
        if (s_awvalid && s_awready) aw_done = 1;
        if (s_wvalid && s_wready) w_done = 1;
        @(negedge clk);
        if (aw_done) s_awvalid = 1'b0;
        if (w_done) s_wvalid = 1'b0;
      end
      s_bready = 1'b1;
      @(posedge clk);
      while (!s_bvalid) @(posedge clk);
      @(negedge clk);
      s_bready = 1'b0;
    end
  endtask

  task axi_read(input [11:0] addr, output [31:0] data);
    begin
      @(negedge clk);
      s_araddr = addr; s_arvalid = 1'b1; s_rready = 1'b0;
      @(posedge clk);
      while (!(s_arvalid && s_arready)) @(posedge clk);
      @(negedge clk);
      s_arvalid = 1'b0; s_rready = 1'b1;
      @(posedge clk);
      while (!s_rvalid) @(posedge clk);
      data = s_rdata;
      @(negedge clk);
      s_rready = 1'b0;
    end
  endtask

  task start_job(input [31:0] src, input [31:0] dst, input [31:0] beats);
    begin
      axi_write(12'h100, src, 4'hF);
      axi_write(12'h104, dst, 4'hF);
      axi_write(12'h108, beats, 4'hF);
      axi_write(12'h10C, 32'h00000001, 4'hF);
    end
  endtask

  task wait_job(output [31:0] status, input integer max_cycles);
    integer n;
    begin
      status = 0;
      n = 0;
      while (n < max_cycles) begin
        axi_read(12'h110, status);
        if (status[1] || status[2] || status[3]) begin
          n = max_cycles;
        end else begin
          n = n + 1;
        end
      end
    end
  endtask

  task read_reg(input [11:0] addr, input [8*40-1:0] name);
    reg [31:0] v;
    begin
      axi_read(addr, v);
      $display("REG %0s %08x", name, v);
    end
  endtask

  // ---------------- Scenario ----------------
  reg [1023:0] in_file, out_file, out_file2, out_file3, out_file4;
  reg [31:0] beats, status, v, src_addr, dst_addr;
  integer in_words, out_words, fd, k;
  integer scenario;
  reg [31:0] rdata32;

  task dump_out(input [1023:0] fname);
    integer j, f;
    begin
      f = $fopen(fname, "w");
      for (j = 0; j < out_words; j = j + 1)
        $fdisplay(f, "%016x", mem[OUT_BASE_WORD + j]);
      $fclose(f);
    end
  endtask

  task run_job_dump(input [31:0] src, input [31:0] dst, input [31:0] bts, input [1023:0] fname);
    reg [31:0] st;
    begin
      start_job(src, dst, bts);
      wait_job(st, 2000000);
      $display("JOB_STATUS %08x", st);
      dump_out(fname);
    end
  endtask

  initial begin
    $display("TB_START");
    if (!$value$plusargs("IN_FILE=%s", in_file)) in_file = "/tmp/g11/in.hex";
    if (!$value$plusargs("OUT_FILE=%s", out_file)) out_file = "/tmp/g11/out.hex";
    if (!$value$plusargs("OUT_FILE2=%s", out_file2)) out_file2 = "/tmp/g11/out2.hex";
    if (!$value$plusargs("OUT_FILE3=%s", out_file3)) out_file3 = "/tmp/g11/out3.hex";
    if (!$value$plusargs("OUT_FILE4=%s", out_file4)) out_file4 = "/tmp/g11/out4.hex";
    if (!$value$plusargs("BEATS=%d", beats)) beats = 32'd8;
    if (!$value$plusargs("IN_WORDS=%d", in_words)) in_words = beats;
    if (!$value$plusargs("OUT_WORDS=%d", out_words)) out_words = beats;
    if (!$value$plusargs("READ_GAP=%d", read_gap)) read_gap = 0;
    if (!$value$plusargs("WRITE_GAP=%d", write_gap)) write_gap = 0;
    if (!$value$plusargs("ADDR_GAP=%d", addr_gap)) addr_gap = 0;
    if (!$value$plusargs("SCENARIO=%d", scenario)) scenario = 0;
    if (!$value$plusargs("SRC=%h", src_addr)) src_addr = 32'h00001000;
    if (!$value$plusargs("DST=%h", dst_addr)) dst_addr = 32'h00080000;

    // Load input memory.
    for (k = 0; k < MEM_WORDS; k = k + 1) mem[k] = 64'd0;
    if (in_words > 0) $readmemh(in_file, mem, IN_BASE_WORD, IN_BASE_WORD + in_words - 1);

    repeat (5) @(posedge clk);
    rst_n = 1'b1;
    repeat (10) @(posedge clk);

    read_reg(12'h000, "ID");
    read_reg(12'h004, "VERSION");
    read_reg(12'h00C, "CAPABILITIES");

    if (scenario == 0) begin
      // Normal streaming scenario: enable core/engines/exec.
      axi_write(12'h010, 32'h0000003F, 4'hF);
      start_job(src_addr, dst_addr, beats);
      wait_job(status, 2000000);
      $display("JOB_STATUS %08x", status);
      if (!status[1]) begin
        $display("JOB_FAIL status=%08x", status);
      end
    end else if (scenario == 1) begin
      // Safety/fault scenario.
      axi_write(12'h010, 32'h0000003F, 4'hF);
      // e-stop set -> sticky through soft reset -> invalid clear ignored -> magic clears.
      axi_write(12'h028, 32'h00000001, 4'h1);
      read_reg(12'h028, "ESTOP_SET");
      axi_write(12'h010, 32'h000000BF, 4'h1); // soft reset bit7 + enables
      repeat (20) @(posedge clk);
      read_reg(12'h028, "ESTOP_AFTER_SOFT_RESET");
      axi_write(12'h02C, 32'hDEADBEEF, 4'hF);
      read_reg(12'h028, "ESTOP_AFTER_BAD_KEY");
      axi_write(12'h02C, 32'hA5A50001, 4'hF);
      read_reg(12'h028, "ESTOP_AFTER_GOOD_KEY");
      // Watchdog expiry.
      axi_write(12'h010, 32'h0000007F, 4'hF); // enable wd
      axi_write(12'h024, 32'h00000020, 4'hF);
      repeat (80) @(posedge clk);
      read_reg(12'h014, "STATUS_WD");
      read_reg(12'h028, "ESTOP_WD");
      // Valid recovery clears watchdog expiry.
      axi_write(12'h02C, 32'hA5A50001, 4'hF);
      read_reg(12'h028, "ESTOP_CLEAR2");
      // Invalid descriptor (length not multiple of 8).
      axi_write(12'h010, 32'h0000003F, 4'hF);
      start_job(32'h00001000, 32'h00020000, 32'd7);
      repeat (10) @(posedge clk);
      read_reg(12'h110, "DMA_BAD_DESC_STATUS");
      // Invalid descriptor alignment (64-byte alignment required).
      start_job(32'h00001001, dst_addr, 32'd8);
      repeat (10) @(posedge clk);
      read_reg(12'h110, "DMA_BAD_ALIGN_STATUS");
      // Clear status and run a valid job.
      axi_write(12'h10C, 32'h00000004, 4'hF);
      start_job(src_addr, dst_addr, beats);
      wait_job(status, 2000000);
      $display("JOB_STATUS %08x", status);
      // Manual DMA abort while a long job is active.
      axi_write(12'h10C, 32'h00000004, 4'hF);
      start_job(src_addr, dst_addr, 32'd64);
      repeat (20) @(posedge clk);
      axi_write(12'h10C, 32'h00000002, 4'hF); // ABORT
      repeat (200) @(posedge clk);
      read_reg(12'h110, "DMA_MANUAL_ABORT_STATUS");
      read_reg(12'h170, "DMA_ABORT_COUNT1");
      axi_write(12'h10C, 32'h00000004, 4'hF);
      // Soft reset during an active long job (start, then immediately reset).
      start_job(src_addr, dst_addr, 32'd64);
      repeat (5) @(posedge clk);
      axi_write(12'h010, 32'h000000BF, 4'hF);
      repeat (400) @(posedge clk);
      read_reg(12'h110, "DMA_ABORT_STATUS");
      read_reg(12'h174, "RESET_COUNT");
      // Run a normal job after reset.
      axi_write(12'h010, 32'h0000003F, 4'hF);
      start_job(src_addr, dst_addr, beats);
      wait_job(status, 2000000);
      $display("JOB_STATUS2 %08x", status);
    end

    if (scenario == 2) begin
      // Mode A risk e-stop gating: normal accept -> e-stop reject -> sticky
      // through soft reset -> valid magic clears -> accept again.
      axi_write(12'h010, 32'h0000003F, 4'hF);
      run_job_dump(src_addr, dst_addr, beats, out_file);
      axi_write(12'h028, 32'h00000001, 4'h1);
      read_reg(12'h028, "ESTOP_SET2");
      run_job_dump(src_addr, dst_addr, beats, out_file2);
      axi_write(12'h010, 32'h000000BF, 4'h1); // soft reset + enables
      repeat (20) @(posedge clk);
      read_reg(12'h028, "ESTOP_AFTER_SR2");
      axi_write(12'h010, 32'h0000003F, 4'hF);
      run_job_dump(src_addr, dst_addr, beats, out_file3);
      axi_write(12'h02C, 32'hDEADBEEF, 4'hF);
      read_reg(12'h028, "ESTOP_BAD_KEY2");
      axi_write(12'h02C, 32'hA5A50001, 4'hF);
      read_reg(12'h028, "ESTOP_CLEARED2");
      run_job_dump(src_addr, dst_addr, beats, out_file4);
    end else if (scenario == 3) begin
      // Mode B integrated flow with e-stop and stale-feed gating.
      axi_write(12'h010, 32'h0000003F, 4'hF);
      run_job_dump(src_addr, dst_addr, beats, out_file);
      axi_write(12'h028, 32'h00000001, 4'h1);
      axi_write(12'h010, 32'h000000BF, 4'h1); // soft reset clears OFI/book state, e-stop stays
      repeat (20) @(posedge clk);
      axi_write(12'h010, 32'h0000003F, 4'hF);
      read_reg(12'h028, "ESTOP_SET3");
      run_job_dump(src_addr, dst_addr, beats, out_file2);
      axi_write(12'h02C, 32'hA5A50001, 4'hF);
      axi_write(12'h010, 32'h000000BF, 4'h1);
      repeat (20) @(posedge clk);
      axi_write(12'h010, 32'h0000003F, 4'hF);
      run_job_dump(src_addr, dst_addr, beats, out_file4);
    end else if (scenario == 5) begin
      // Disabled engine (OFI disabled, core/other engines enabled).
      axi_write(12'h010, 32'h0000003D, 4'hF);
      run_job_dump(src_addr, dst_addr, beats, out_file);
    end else if (scenario == 4) begin
      // Stale-feed and watchdog gating for Mode A risk.
      axi_write(12'h010, 32'h0000003F, 4'hF);
      run_job_dump(src_addr, dst_addr, beats, out_file);
      axi_write(12'h168, 32'h00000002, 4'h1); // FEED_STALE
      run_job_dump(src_addr, dst_addr, beats, out_file2);
      axi_write(12'h168, 32'h00000000, 4'h1);
      axi_write(12'h010, 32'h0000007F, 4'hF); // watchdog enable
      axi_write(12'h024, 32'h00000020, 4'hF);
      repeat (80) @(posedge clk);
      read_reg(12'h014, "STATUS_WD4");
      read_reg(12'h0A4, "WD_RESETS4");
      run_job_dump(src_addr, dst_addr, beats, out_file3);
      axi_write(12'h02C, 32'hA5A50001, 4'hF);
      read_reg(12'h028, "ESTOP_CLEAR4");
      axi_write(12'h010, 32'h0000003F, 4'hF);
      run_job_dump(src_addr, dst_addr, beats, out_file4);
    end

    read_reg(12'h080, "INPUT_EVENTS");
    read_reg(12'h084, "OFI_UPDATES");
    read_reg(12'h088, "MICRO_DONE");
    read_reg(12'h08C, "FIXED_DONE");
    read_reg(12'h090, "RISK_CHECKS");
    read_reg(12'h094, "ACCEPTED");
    read_reg(12'h098, "REJECTED");
    read_reg(12'h09C, "FIFO_OVF");
    read_reg(12'h0A0, "ERROR_COUNT");
    read_reg(12'h0A4, "WD_RESETS");
    read_reg(12'h0A8, "IRQ_COUNT");
    read_reg(12'h0AC, "OUT_BEATS");
    read_reg(12'h0B0, "DMA_STATUS");
    read_reg(12'h114, "BEATS_READ");
    read_reg(12'h118, "BEATS_WRITTEN");
    read_reg(12'h11C, "DMA_ERR_COUNT");
    read_reg(12'h120, "JOB_SEQ");
    read_reg(12'h124, "LAST_CYCLES");
    read_reg(12'h130, "PKTS_SUBMITTED");
    read_reg(12'h134, "PKTS_COMPLETED");
    read_reg(12'h138, "PKTS_ERROR");
    read_reg(12'h13C, "DECISIONS_REJECTED");
    read_reg(12'h140, "SEQ_MISMATCH");
    read_reg(12'h144, "STALL_CYCLES");
    read_reg(12'h148, "BACKPRESSURE_EVENTS");
    read_reg(12'h14C, "MAX_FIFO_IN");
    read_reg(12'h150, "MAX_FIFO_OUT");
    read_reg(12'h154, "ENG0_COMPLETED");
    read_reg(12'h158, "ENG1_COMPLETED");
    read_reg(12'h15C, "ENG2_COMPLETED");
    read_reg(12'h160, "ENG3_COMPLETED");
    read_reg(12'h164, "ENG4_COMPLETED");

    // Dump output memory region for scenarios 0/1.
    if (scenario == 0 || scenario == 1) begin
      dump_out(out_file);
    end
    $display("TB_DONE");
    $finish;
  end
endmodule
