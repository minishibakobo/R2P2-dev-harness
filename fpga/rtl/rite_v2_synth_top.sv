`timescale 1ns / 1ps
// Gowin で大きさと時間 (Fmax) だけを測るための top。rite_v2_sys の口はピンより多いので、入力は 1 本のピンから shift register で入れ、
// 出力は register で受けて 1 本に畳む。口の先の道が測りに入らないよう、どちらも FF で切る。板では使わない
module rite_v2_synth_top (
  input  logic clk,     // 33.554432 MHz
  input  logic xclk,    // その 2 倍 (同じ PLL)
  input  logic rst_n,
  input  logic si,
  output logic so
);
  typedef struct packed {
    logic load_we; logic [19:0] load_addr; logic [63:0] load_data; logic load_done; logic [31:0] io_rdata;
  } in_t;
  typedef struct packed {
    logic load_ready; logic [31:0] io_addr; logic [31:0] io_wdata; logic io_we; logic [31:0] ticks; logic con_valid; logic [7:0] con_data;
    logic halted; logic error; logic [11:0] err_code;
  } out_t;
  typedef struct packed {logic wnext; logic done; logic dvalid; logic [15:0] dout;} xin_t;
  typedef struct packed {logic request; logic rnw; logic [22:0] addr; logic [10:0] burst; logic [15:0] din;} xout_t;
  in_t   i;
  out_t  o, oq;
  xin_t  xi;
  xout_t xo, xoq;
  logic  xso, folded;
  always_ff @(posedge clk) begin
    i      <= {i[$bits(in_t)-2:0], si};
    oq     <= o;
    folded <= ^oq;
    so     <= folded ^ xso;
  end
  always_ff @(posedge xclk) begin
    xi  <= {xi[$bits(xin_t)-2:0], si};
    xoq <= xo;
    xso <= ^xoq;
  end
  rite_v2_sys sys (
    .clk, .rst_n, .load_we(i.load_we), .load_addr(i.load_addr), .load_data(i.load_data), .load_ready(o.load_ready), .load_done(i.load_done),
    .io_addr(o.io_addr), .io_wdata(o.io_wdata), .io_we(o.io_we), .io_rdata(i.io_rdata), .ticks(o.ticks), .con_valid(o.con_valid), .con_data(o.con_data),
    .halted(o.halted), .error(o.error), .err_code(o.err_code),
    .xclk, .ram_request(xo.request), .ram_rnw(xo.rnw), .ram_addr(xo.addr), .ram_burst(xo.burst), .ram_din(xo.din),
    .ram_write_next(xi.wnext), .ram_done(xi.done), .ram_dout_valid(xi.dvalid), .ram_dout(xi.dout));
endmodule
