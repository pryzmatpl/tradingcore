// TradingCore G11 Zynq-7000 top-level: PS7 hard block + TradingCore core.
//
// Board: ALINX AX7010 (xc7z010clg400-1), 50 MHz PL reference on U18.
// Clocking: the proven 50 MHz board reference clocks the PL core and both
// PS-PL AXI ports (MAXIGP0ACLK / SAXIHP0ACLK).  The PS side remains free to
// run Linux or bare-metal firmware; the PL design does not require FCLK0.
//
// PS control: MAXIGP0 (AXI3 32-bit) -> AXI4-Lite control/register slave.
// PS data:    SAXIHP0 (AXI3 64-bit)  <- PL DMA master (DDR streaming).
// PL->PS IRQ: IRQF2P[0].
//
// NOTE: physical bring-up of the PS7 wrapper is BLOCKED in the current
// campaign because a minimal PS7 probe bitstream caused the ARM DAP TAP to
// stop responding and the board requires a manual power cycle.  This top is
// synthesized/routed and simulation-verified only; see G11 evidence reports.
`timescale 1ns/1ps
module tc11_top (
  input  wire        clk,
  input  wire        rst_n,
  output wire [3:0]  led
);
  // ---------------- PS7 hard block ----------------
  wire [31:0] ps_awaddr, ps_araddr;
  wire [11:0] ps_awid, ps_arid;
  wire [1:0]  ps_bresp, ps_rresp;
  wire [31:0] ps_rdata;
  wire        ps_awvalid, ps_awready, ps_wvalid, ps_wready, ps_wlast;
  wire        ps_bvalid, ps_bready, ps_arvalid, ps_arready;
  wire        ps_rvalid, ps_rready, ps_rlast;
  wire [31:0] ps_wdata;
  wire [3:0]  ps_wstrb;
  reg  [11:0] gp0_bid_q, gp0_rid_q;

  wire [31:0] hp_araddr, hp_awaddr;
  wire [3:0]  hp_arlen, hp_awlen, hp_arcache, hp_awcache;
  wire [2:0]  hp_arprot, hp_awprot;
  wire [1:0]  hp_arburst, hp_awburst;
  wire [3:0]  hp_arqos, hp_awqos;
  wire [5:0]  hp_arid, hp_awid, hp_wid, hp_bid, hp_rid;
  wire [63:0] hp_rdata, hp_wdata;
  wire [7:0]  hp_wstrb;
  wire        hp_arvalid, hp_arready, hp_awvalid, hp_awready;
  wire        hp_wvalid, hp_wready, hp_wlast;
  wire        hp_bvalid, hp_bready, hp_rvalid, hp_rready, hp_rlast;
  wire [1:0]  hp_bresp, hp_rresp;
  wire [2:0]  core_arsize, core_awsize;

  wire irq;
  assign ps_rlast = ps_rvalid;

  PS7 u_ps7 (
    // GP0 master -> PL AXI4-Lite slave
    .MAXIGP0ACLK(clk),
    .MAXIGP0AWADDR(ps_awaddr),
    .MAXIGP0AWVALID(ps_awvalid),
    .MAXIGP0AWREADY(ps_awready),
    .MAXIGP0AWID(ps_awid),
    .MAXIGP0WDATA(ps_wdata),
    .MAXIGP0WSTRB(ps_wstrb),
    .MAXIGP0WVALID(ps_wvalid),
    .MAXIGP0WREADY(ps_wready),
    .MAXIGP0WLAST(ps_wlast),
    .MAXIGP0BID(gp0_bid_q),
    .MAXIGP0BRESP(ps_bresp),
    .MAXIGP0BVALID(ps_bvalid),
    .MAXIGP0BREADY(ps_bready),
    .MAXIGP0ARADDR(ps_araddr),
    .MAXIGP0ARVALID(ps_arvalid),
    .MAXIGP0ARREADY(ps_arready),
    .MAXIGP0ARID(ps_arid),
    .MAXIGP0RDATA(ps_rdata),
    .MAXIGP0RRESP(ps_rresp),
    .MAXIGP0RVALID(ps_rvalid),
    .MAXIGP0RREADY(ps_rready),
    .MAXIGP0RLAST(ps_rlast),
    .MAXIGP0RID(gp0_rid_q),
    // HP0 slave <- PL DMA master
    .SAXIHP0ACLK(clk),
    .SAXIHP0AWADDR(hp_awaddr),
    .SAXIHP0AWVALID(hp_awvalid),
    .SAXIHP0AWREADY(hp_awready),
    .SAXIHP0AWID(hp_awid),
    .SAXIHP0AWLEN(hp_awlen),
    .SAXIHP0AWSIZE(core_awsize[1:0]),
    .SAXIHP0AWBURST(hp_awburst),
    .SAXIHP0AWLOCK(2'b00),
    .SAXIHP0AWCACHE(hp_awcache),
    .SAXIHP0AWPROT(hp_awprot),
    .SAXIHP0AWQOS(hp_awqos),
    .SAXIHP0WDATA(hp_wdata),
    .SAXIHP0WSTRB(hp_wstrb),
    .SAXIHP0WLAST(hp_wlast),
    .SAXIHP0WID(hp_wid),
    .SAXIHP0WVALID(hp_wvalid),
    .SAXIHP0WREADY(hp_wready),
    .SAXIHP0BID(hp_bid),
    .SAXIHP0BRESP(hp_bresp),
    .SAXIHP0BVALID(hp_bvalid),
    .SAXIHP0BREADY(hp_bready),
    .SAXIHP0ARADDR(hp_araddr),
    .SAXIHP0ARVALID(hp_arvalid),
    .SAXIHP0ARREADY(hp_arready),
    .SAXIHP0ARID(hp_arid),
    .SAXIHP0ARLEN(hp_arlen),
    .SAXIHP0ARSIZE(core_arsize[1:0]),
    .SAXIHP0ARBURST(hp_arburst),
    .SAXIHP0ARLOCK(2'b00),
    .SAXIHP0ARCACHE(hp_arcache),
    .SAXIHP0ARPROT(hp_arprot),
    .SAXIHP0ARQOS(hp_arqos),
    .SAXIHP0RDATA(hp_rdata),
    .SAXIHP0RRESP(hp_rresp),
    .SAXIHP0RLAST(hp_rlast),
    .SAXIHP0RID(hp_rid),
    .SAXIHP0RVALID(hp_rvalid),
    .SAXIHP0RREADY(hp_rready),
    .SAXIHP0RDISSUECAP1EN(1'b0),
    .SAXIHP0WRISSUECAP1EN(1'b0),
    // PL -> PS interrupt
    .IRQF2P({19'd0, irq})
  );

  // GP0 AXI3 IDs are echoed back on B/R so the PS interconnect can match
  // responses.  The AXI-Lite slave accepts one transaction at a time.
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      gp0_bid_q <= 12'd0;
      gp0_rid_q <= 12'd0;
    end else begin
      if (ps_awvalid && ps_awready) gp0_bid_q <= ps_awid;
      if (ps_arvalid && ps_arready) gp0_rid_q <= ps_arid;
    end
  end

  // ---------------- TradingCore G11 core ----------------
  tc11_core u_core (
    .clk(clk), .rst_n(rst_n),
    .s_awaddr(ps_awaddr[11:0]),
    .s_awprot(3'b000),
    .s_awvalid(ps_awvalid),
    .s_awready(ps_awready),
    .s_wdata(ps_wdata),
    .s_wstrb(ps_wstrb),
    .s_wvalid(ps_wvalid),
    .s_wready(ps_wready),
    .s_bresp(ps_bresp),
    .s_bvalid(ps_bvalid),
    .s_bready(ps_bready),
    .s_araddr(ps_araddr[11:0]),
    .s_arprot(3'b000),
    .s_arvalid(ps_arvalid),
    .s_arready(ps_arready),
    .s_rdata(ps_rdata),
    .s_rresp(ps_rresp),
    .s_rvalid(ps_rvalid),
    .s_rready(ps_rready),
    .irq(irq),
    .m_axi_araddr(hp_araddr),
    .m_axi_arlen(hp_arlen),
    .m_axi_arsize(core_arsize),
    .m_axi_arburst(hp_arburst),
    .m_axi_arid(hp_arid),
    .m_axi_arcache(hp_arcache),
    .m_axi_arprot(hp_arprot),
    .m_axi_arqos(hp_arqos),
    .m_axi_arvalid(hp_arvalid),
    .m_axi_arready(hp_arready),
    .m_axi_rdata(hp_rdata),
    .m_axi_rresp(hp_rresp),
    .m_axi_rlast(hp_rlast),
    .m_axi_rvalid(hp_rvalid),
    .m_axi_rready(hp_rready),
    .m_axi_rid(hp_rid),
    .m_axi_awaddr(hp_awaddr),
    .m_axi_awlen(hp_awlen),
    .m_axi_awsize(core_awsize),
    .m_axi_awburst(hp_awburst),
    .m_axi_awid(hp_awid),
    .m_axi_awcache(hp_awcache),
    .m_axi_awprot(hp_awprot),
    .m_axi_awqos(hp_awqos),
    .m_axi_awvalid(hp_awvalid),
    .m_axi_awready(hp_awready),
    .m_axi_wdata(hp_wdata),
    .m_axi_wstrb(hp_wstrb),
    .m_axi_wlast(hp_wlast),
    .m_axi_wid(hp_wid),
    .m_axi_wvalid(hp_wvalid),
    .m_axi_wready(hp_wready),
    .m_axi_bid(hp_bid),
    .m_axi_bresp(hp_bresp),
    .m_axi_bvalid(hp_bvalid),
    .m_axi_bready(hp_bready)
  );

  // ---------------- status LEDs ----------------
  reg [24:0] heartbeat;
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) heartbeat <= 25'd0;
    else heartbeat <= heartbeat + 25'd1;
  end
  assign led = {irq, heartbeat[24], heartbeat[23], heartbeat[22]};

  wire _unused = &{ps_awaddr[31:12], ps_araddr[31:12], 1'b0};
endmodule
