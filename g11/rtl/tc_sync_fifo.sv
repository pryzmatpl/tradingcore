// G6 synchronous FIFO with explicit backpressure + protocol overflow/underflow detection.
// No silent drop: write occurs only on wr_valid && wr_ready; rd_data is valid only when
// rd_valid && rd_ready. `overflow` pulses if a producer attempts a write while full.
`timescale 1ns/1ps
module tc_sync_fifo #(
  parameter integer WIDTH = 32,
  parameter integer DEPTH = 16,
  parameter integer ADDR_BITS = $clog2(DEPTH)
) (
  input  wire             clk,
  input  wire             rst_n,
  input  wire             wr_valid,
  output wire             wr_ready,
  input  wire [WIDTH-1:0] wr_data,
  output wire             rd_valid,
  input  wire             rd_ready,
  output wire [WIDTH-1:0] rd_data,
  output wire             full,
  output wire             empty,
  output wire [ADDR_BITS:0] count,
  output wire             overflow,
  output wire             underflow
);
  reg [WIDTH-1:0] mem [0:DEPTH-1];
  reg [ADDR_BITS-1:0] wr_ptr, rd_ptr;
  reg [ADDR_BITS:0] cnt;
  assign full = (cnt == DEPTH[ADDR_BITS:0]);
  assign empty = (cnt == 0);
  assign count = cnt;
  assign wr_ready = !full;
  assign rd_valid = !empty;
  assign rd_data = mem[rd_ptr];
  assign overflow = wr_valid && full;
  assign underflow = rd_ready && empty;
  wire do_write = wr_valid && wr_ready;
  wire do_read = rd_valid && rd_ready;
  always @(posedge clk) begin
    if (!rst_n) begin
      wr_ptr <= {ADDR_BITS{1'b0}};
      rd_ptr <= {ADDR_BITS{1'b0}};
      cnt <= {(ADDR_BITS+1){1'b0}};
    end else begin
      if (do_write) begin
        mem[wr_ptr] <= wr_data;
        wr_ptr <= wr_ptr + {{(ADDR_BITS-1){1'b0}}, 1'b1};
      end
      if (do_read) begin
        rd_ptr <= rd_ptr + {{(ADDR_BITS-1){1'b0}}, 1'b1};
      end
      case ({do_write, do_read})
        2'b10: cnt <= cnt + {{ADDR_BITS{1'b0}}, 1'b1};
        2'b01: cnt <= cnt - {{ADDR_BITS{1'b0}}, 1'b1};
        default: cnt <= cnt;
      endcase
    end
  end
endmodule
