`timescale 1ns / 1ps
// 記憶: 命令の cache とデータの cache と PSRAM の口を束ねる。読みの要求は 1 本ずつで、両方が外れたらデータを先にする
module rite_mem #(
  parameter logic [22:0] BASE = 23'h100000
) (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        i_req,
  input  logic [22:3] i_addr,
  output logic        i_ready,
  output logic        i_valid,
  output logic [63:0] i_data,
  input  logic        i_inval,
  input  logic        d_req,
  input  logic        d_we,
  input  logic [1:0]  d_size,
  input  logic [22:0] d_addr,
  input  logic [63:0] d_wdata,
  output logic        d_ready,
  output logic        d_valid,
  output logic [63:0] d_rdata,
  input  logic        d_flush,
  output logic        d_flushing,
  input  logic        xclk,
  output logic        ram_request,
  output logic        ram_rnw,
  output logic [22:0] ram_addr,
  output logic [10:0] ram_burst,
  output logic [15:0] ram_din,
  input  logic        ram_write_next,
  input  logic        ram_done,
  input  logic        ram_dout_valid,
  input  logic [15:0] ram_dout
);
  logic        i_rd, d_rd, i_gnt, d_gnt, busy, owner_d;
  logic [17:0] i_line;
  logic [22:4] d_line, wb_line;
  logic        rd_valid, rd_done, wb_we, wb_go, wb_busy;
  logic [2:0]  rd_idx;
  logic [31:0] rd_data;
  logic        wb_idx;
  logic [63:0] wb_data;

  assign d_gnt = d_rd && !busy;
  assign i_gnt = i_rd && !busy && !d_rd;

  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin busy <= 1'b0; owner_d <= 1'b0; end
    else if (d_gnt || i_gnt) begin busy <= 1'b1; owner_d <= d_gnt; end
    else if (rd_done) busy <= 1'b0;

  rite_icache icache (
    .clk, .rst_n, .req(i_req), .addr(i_addr), .ready(i_ready), .resp_valid(i_valid), .rdata(i_data), .inval(i_inval),
    .rd_req(i_rd), .rd_gnt(i_gnt), .rd_line(i_line), .rd_valid(rd_valid && !owner_d), .rd_idx, .rd_data, .rd_done(rd_done && !owner_d));

  rite_dcache dcache (
    .clk, .rst_n, .req(d_req), .we(d_we), .size(d_size), .addr(d_addr), .wdata(d_wdata), .ready(d_ready), .resp_valid(d_valid),
    .rdata(d_rdata), .flush(d_flush), .flushing(d_flushing),
    .rd_req(d_rd), .rd_gnt(d_gnt), .rd_line(d_line), .rd_valid(rd_valid && owner_d), .rd_idx(rd_idx[1:0]), .rd_data, .rd_done(rd_done && owner_d),
    .wb_we, .wb_idx, .wb_data, .wb_go, .wb_line, .wb_busy);

  rite_mem_port #(.BASE(BASE)) mem_port (
    .clk, .rst_n, .rd_go(d_gnt || i_gnt), .rd_line(d_gnt ? d_line : {i_line, 1'b0}), .rd_short(d_gnt), .rd_valid, .rd_idx, .rd_data, .rd_done,
    .wb_we, .wb_idx, .wb_data, .wb_go, .wb_line, .wb_busy,
    .xclk, .ram_request, .ram_rnw, .ram_addr, .ram_burst, .ram_din, .ram_write_next, .ram_done, .ram_dout_valid, .ram_dout);
endmodule
