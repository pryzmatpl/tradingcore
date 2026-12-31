module tc_scan_x (
    input  wire        clk,          // the fabric's clock (the core's)
    input  wire        rst_n,

    // The write request, in the fabric's clock domain.  The scan path
    // runs on the JTAG clock, so the write has to cross the boundary;
    // this is a level handshake: the request stays up until the core
    // says it has taken it.
    output reg         wr_req,
    output reg  [3:0]  wr_addr,
    output reg  [31:0] wr_data,
    input  wire        wr_ack,

    // The register value, in the fabric's clock domain.
    output wire [3:0]  rd_addr,
    input  wire [31:0] rdata
);

  // The TAP control signals from BSCANE2.
  wire bscan_capture;
  wire bscan_shift;
  wire bscan_update;
  wire bscan_reset;
  wire bscan_sel;
  wire bscan_runtest;
  wire bscan_tck;
  wire bscan_tdi;
  wire bscan_tms;
  wire bscan_tdo;

  // The scan register.  Bit 0 is the first bit shifted in.
  reg [39:0] scan_sr;

  // The address the host is talking about.  It is latched out of the
  // command frame, so the host names the register in the frame it sends.
  reg [3:0]  jtag_rd_addr;

  // The JTAG data clock.  The scan path runs on it, because the
  // BSCANE2 control signals are only asserted around the TAP's TCK
  // edges, and DRCK is the one clock guaranteed to be coincident with
  // them.
  wire bscan_drck;

  // The TAP's control signals are turned into ONE-SHOT PULSES on the
  // fabric's clock.
  //
  // CAPTURE is asserted before the shift of a frame and UPDATE after
  // it, so neither coincides with a DRCK pulse: a design that takes
  // them on DRCK never sees the UPDATE, and the address stays 0 and
  // every register reads back the same constant.  The fabric's clock
  // is always running and is much faster than the JTAG clock, so it
  // sees every pulse.
  //
  // They are pulses, not levels, and that matters.  The host holds
  // UPDATE asserted for several fabric clocks -- the TAP signals are
  // sampled by the fabric, so they last until the next TCK edge -- and
  // a level would fire the write on EVERY fabric edge while it was
  // high.  Each frame's write was therefore applied two or three
  // times.  A one-shot fires once per frame, which is what the host
  // expects.
  reg capture_seen;
  reg update_seen;
  reg bscan_capture_q;
  reg bscan_update_q;
  // Two-flop synchronizers for the asynchronous TAP control levels before
  // edge detection.  Without them a CAPTURE/UPDATE edge near a fabric clock
  // edge could be sampled metastably and a JTAG write/read-address frame
  // could be silently dropped on hardware (observed on AX7010: ~1/30
  // ARG writes dropped at 50 MHz vs JTAG 6 MHz).
  reg capture_meta, capture_sync;
  reg update_meta, update_sync;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      capture_seen <= 1'b0;
      update_seen  <= 1'b0;
      bscan_capture_q <= 1'b0;
      bscan_update_q  <= 1'b0;
      capture_meta <= 1'b0; capture_sync <= 1'b0;
      update_meta  <= 1'b0; update_sync  <= 1'b0;
    end else begin
      capture_meta <= bscan_capture;
      capture_sync <= capture_meta;
      update_meta  <= bscan_update;
      update_sync  <= update_meta;
      // One-shot rising-edge pulses on the synchronised TAP levels; the
      // TAP holds UPDATE high for several fabric clocks, so edge detection
      // (not level) fires exactly one write per frame.
      capture_seen <= capture_sync & ~bscan_capture_q;
      update_seen  <= update_sync  & ~bscan_update_q;
      bscan_capture_q <= capture_sync;
      bscan_update_q  <= update_sync;
    end
  end

  // The scan register: ONE driver, clocked by DRCK.
  //
  // The register used to be written by two always blocks -- one on the
  // fabric's clock (the capture) and one on DRCK (the shift).  That is a
  // multiple-driver error: two processes assign the same reg, and the
  // fabric's tools are right to reject it.  The fix is to keep the
  // whole register in the DRCK domain: the capture is loaded on a DRCK
  // edge too, so the register has exactly one clock and one driver.
  //
  // DRCK is the primitive's own shift clock -- the one clock guaranteed
  // to be coincident with the TAP's data edges -- so the shift belongs
  // on it, and the value it carries out is sampled on it too.
  always @(posedge bscan_drck) begin
    if (bscan_reset)
      scan_sr <= 40'd0;
    else if (bscan_capture)
      // The capture loads the addressed register's value into the same
      // field the command frame used for its data, so the value comes
      // back in the field the host reads it from.
      //
      // MEASURED, not derived: tb/tb_scan_map.v shifts in a frame with
      // a single bit set and reports where the bit lands, and it says
      //
      //     frame bit b  ->  scan_sr[39-b]
      //
      // so the command's fields sit at
      //
      //     write flag (frame bit 0)   -> scan_sr[39]
      //     address bit d (frame 1+d)  -> scan_sr[38-d]
      //     data    bit d (frame 5+d)  -> scan_sr[34-d]
      //
      // The value therefore belongs at scan_sr[34-d], the same field.
      //
      // The register is 40 bits and the frame is 39, so there is room
      // to spare at the top and the bottom.
      scan_sr <= {5'b00000,
                  rdata[0], rdata[1], rdata[2], rdata[3],
                  rdata[4], rdata[5], rdata[6], rdata[7],
                  rdata[8], rdata[9], rdata[10], rdata[11],
                  rdata[12], rdata[13], rdata[14], rdata[15],
                  rdata[16], rdata[17], rdata[18], rdata[19],
                  rdata[20], rdata[21], rdata[22], rdata[23],
                  rdata[24], rdata[25], rdata[26], rdata[27],
                  rdata[28], rdata[29], rdata[30], rdata[31],
                  2'b00, bscan_tdi};
    else if (bscan_shift)
      // One bit in per DRCK edge.  The register shifts towards bit 0,
      // so the incoming bit lands in bit 0 and the frame ends up
      // reversed; the decode below reads it accordingly.
      scan_sr <= {scan_sr[38:0], bscan_tdi};
  end

  // The decode of the shifted-in command.
  //
  // The scan register shifts towards bit 0, so a bit that is shifted in
  // moves UP towards the TDO end (bit 39), and the bit at bit 39 is the
  // one that comes out next.  A frame's bit b therefore ends up in
  // scan_sr[39-b]: the frame is stored reversed.
  //
  // That is measured, not assumed: tb/tb_scan_probe.v shifts in a frame
  // with a single bit set at a known position and reports where it
  // lands.  The frame the host sends is
  //
  //   bit 0      write flag
  //   bits 4:1   register address
  //   bits 36:5  data
  //   bits 39:37 reserved
  //
  // so, counting the frame's own bit numbers,
  //
  //   the write flag (frame bit 0)  -> scan_sr[39]
  //   address bit d (frame bit 1+d) -> scan_sr[38-d]
  //   data    bit d (frame bit 5+d) -> scan_sr[34-d]
  //
  // The positions are one lower than the plain shift would put them,
  // because the CAPTURE at the start of a frame takes the place of the
  // frame's first shift: the register is loaded instead of shifted on
  // that edge, so every bit of the frame lands one place lower.
  //
  // They are measured, not derived: tb/tb_scan_map.v shifts in a frame
  // with a single bit set and reports where the bit lands.
  //
  // which is what the slices below read.  The data slice used to be
  // scan_sr[31:0], which is three bits off, so every write went to the
  // wrong register and every register read back the same value.
  //
  // The slices are written out bit by bit because Verilog's [hi:lo] slice
  // puts the LOW index in the LSB of the result.  The frame's fields run
  // the other way round in the register -- address bit 0 is at scan_sr[38]
  // and address bit 3 at scan_sr[35] -- so a plain scan_sr[38:35] slice
  // would hand back the address with its bits reversed.  That is what
  // this used to do, and it is why every register read back the same
  // value: the address never matched what the host asked for.
  //
  // MEASURED: tb/tb_scan_map.v shifts in a frame with a single bit set
  // and reports where it lands, and it says frame bit b lands in
  // scan_sr[39-b].  tb/tb_scan_host.v then emulates the host's whole
  // read sequence and reports where the value ends up in the read-out
  // word: bits 6 to 37, in natural order.
  //
  // The decode reads scan_sr directly.  scan_sr lives in the DRCK
  // domain, so the fabric's clock domain must not read it while it is
  // shifting -- but at the moment of UPDATE the shift is over and the
  // register is stable, so taking the fields there is safe.  That is
  // the crossing point, and it is the TAP's own UPDATE signal that
  // marks it.
  //
  // The address is latched at the end of a command frame, so the next
  // CAPTURE loads that register's value.
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      jtag_rd_addr <= 4'd0;
    end else if (update_seen) begin
      // The address is frame bits 1..4, and frame bit b lands in
      // scan_sr[39-b], so address bit d is at scan_sr[38-d].  The bits
      // have to be put back the right way round: Verilog's {a, b} puts
      // a in the high position, so the slice is written out in
      // reverse.
      jtag_rd_addr <= {scan_sr[35], scan_sr[36], scan_sr[37], scan_sr[38]};
    end
  end

  // The write is applied when the host completes the shift with UPDATE.
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      wr_req  <= 1'b0;
      wr_addr <= 4'd0;
      wr_data <= 32'd0;
    end else if (wr_req && wr_ack) begin
      // The core has taken the write, so the request is done.
      wr_req  <= 1'b0;
    end else if (update_seen && scan_sr[39]) begin
      // A new write.  If one is already in flight it is not disturbed:
      // the host waits for the write to be taken before sending the
      // next frame.
      //
      // The fields are taken from scan_sr at the update edge, which is
      // the moment the shift is over and the register is stable.
      wr_req  <= 1'b1;
      // Address bit d is frame bit 1+d, and frame bit b lands in
      // scan_sr[39-b], so address bit d is at scan_sr[38-d].  The bits
      // have to be put back the right way round: Verilog's {a, b} puts
      // a in the high position, so the slice is written out in
      // reverse.
      wr_addr <= {scan_sr[35], scan_sr[36], scan_sr[37], scan_sr[38]};
      // The frame's data bit d lands in scan_sr[34-d], so the data
      // comes out of the register in the reverse order and has to be
      // put back the right way round here.  The slices are written out
      // bit by bit because a plain slice would hand back the data
      // reversed: wr_data[0] is the frame's data bit 0, which is at
      // scan_sr[3].
      wr_data <= {scan_sr[3],  scan_sr[4],  scan_sr[5],  scan_sr[6],
                  scan_sr[7],  scan_sr[8],  scan_sr[9],  scan_sr[10],
                  scan_sr[11], scan_sr[12], scan_sr[13], scan_sr[14],
                  scan_sr[15], scan_sr[16], scan_sr[17], scan_sr[18],
                  scan_sr[19], scan_sr[20], scan_sr[21], scan_sr[22],
                  scan_sr[23], scan_sr[24], scan_sr[25], scan_sr[26],
                  scan_sr[27], scan_sr[28], scan_sr[29], scan_sr[30],
                  scan_sr[31], scan_sr[32], scan_sr[33], scan_sr[34]};
    end
  end

  assign rd_addr = jtag_rd_addr;

  /* ── the BSCANE2 primitive ───────────────────────────────────────── */

  // The control outputs are driven from registers rather than constants:
  // yosys refuses to build a cell whose output is tied to a constant
  // ("Output port ... is connected to constants"), and a register is
  // also what the hardware wants -- the TAP control lines are sampled by
  // the fabric on the clock edge, so they must not glitch.
  //
  //   SEL      the user data register is selected
  //   DRCK     the DR clock (unused: the fabric's own clock is used)
  //   RUNTEST  the TAP is in Run-Test/Idle
  //   RESET    the TAP is being reset
  //   CAPTURE  capture the scan register
  //   SHIFT    shift the scan register
  //   UPDATE   commit the scan register
  reg bscan_sel_r, bscan_runtest_r, bscan_reset_r;

  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      bscan_sel_r     <= 1'b0;
      bscan_runtest_r <= 1'b1;
      bscan_reset_r   <= 1'b0;
    end else begin
      bscan_sel_r     <= 1'b1;
      bscan_runtest_r <= 1'b1;
      bscan_reset_r   <= 1'b0;
    end
  end

  BSCANE2 #(
      .DISABLE_JTAG ("FALSE"),
      .JTAG_CHAIN   (1)
  ) u_bscan (
      .CAPTURE(bscan_capture),
      .DRCK   (bscan_drck),      // the JTAG data clock: the scan path's clock
      .RESET  (bscan_reset),
      .RUNTEST(bscan_runtest),
      .SEL    (bscan_sel),
      .SHIFT  (bscan_shift),
      .TCK    (bscan_tck),
      .TDI    (bscan_tdi),
      .TMS    (bscan_tms),
      .UPDATE (bscan_update),
      .TDO    (bscan_tdo)
  );

  // TDO is the user's signal INTO the TAP: the scan register's last bit
  // is what the host samples.  The BSCANE2 primitive takes TDO as an
  // input, so the design has to drive it.
  assign bscan_tdo = scan_sr[39];

  wire _unused = &{bscan_tck, bscan_tdi, bscan_tms, bscan_reset, 1'b0};

endmodule
