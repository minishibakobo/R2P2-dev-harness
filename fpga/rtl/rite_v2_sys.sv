`timescale 1ns / 1ps
// v2 のコアと、cache と PSRAM の口 (rite_mem)、時計の装置を束ねる。外の装置 (GPIO、画面、音源) へは rite_core と同じ io の bus で出す
//
// - 番地の bit 26 が立てば装置 (rite_mmio_pkg の MMIO_BASE から)。ほかは記憶 (23 bit、PSRAM の BASE から)
// - 装置は 1 度に 1 つ。受けた次の cycle に io_addr / io_wdata / io_we を出し (番地の加算器から rite_mmio まで伸ばさない)、読みは io_rdata が揃う
//   もう 1 つ後の cycle に答える
// - 時計: TICK_CYCLES (4 ms) ごとに TIMER_TICKS を 1 進め、IRQ の bit 0 を立てる。立っている間、コアは Ruby の命令の切れ目で割り込みを受ける。
//   WFI の書きは、IRQ が立つまで終わらない (コアは次の読み書きで止まって待つ)。受けるかどうかは番地に依らせない (番地の加算器の後に道を伸ばさない)
// - 像の積み込み: load_done の前は、load_* で 64 bit ずつ記憶に書ける。load_done の後に、データの cache を PSRAM へ書き戻してからコアを始める
//   (命令の cache は PSRAM から読むため)。像を運ぶ道 (JTAG、flash ほか) は板の側に置く
module rite_v2_sys
  import rite_mmio_pkg::*;
#(
  parameter                    UCODE       = "build/fpga/v2core/ucode.hex",
  parameter logic [31:0]       BOP_ADDR    = 32'd0,
  parameter logic [22:0]       BASE        = 23'h100000,
  parameter int                TICK_CYCLES = 134_218     // 33.554432 MHz で 4 ms
) (
  input  logic        clk,
  input  logic        rst_n,
  // 像の積み込み
  input  logic        load_we,
  input  logic [22:3] load_addr,
  input  logic [63:0] load_data,
  output logic        load_ready,
  input  logic        load_done,   // 立ったまま
  // 装置
  output logic [31:0] io_addr,
  output logic [31:0] io_wdata,
  output logic        io_we,       // 1 cycle の pulse
  input  logic [31:0] io_rdata,    // io_addr を置いた次の cycle に揃う
  output logic [31:0] ticks,       // 始めてからの tick (4 ms)
  output logic        con_valid,   // 文字の出力
  output logic [7:0]  con_data,
  output logic        halted,
  output logic        error,
  output logic [11:0] err_code,
  // PSRAM (上流の MultiPortRamCtrl の口 1 本)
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
  // --- 始まり: 積み込み → cache の書き戻し → コア
  typedef enum logic [1:0] {B_LOAD, B_FLUSH, B_WAIT, B_RUN} boot_t;
  boot_t       boot;
  logic        core_rst_n, flush, flushing;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) boot <= B_LOAD;
    else
      unique case (boot)
        B_LOAD:  if (load_done && load_ready) boot <= B_FLUSH;
        B_FLUSH: boot <= B_WAIT;
        B_WAIT:  if (!flushing) boot <= B_RUN;
        default: ;
      endcase
  assign flush = boot == B_FLUSH;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) core_rst_n <= 1'b0;
    else        core_rst_n <= boot == B_RUN;

  // --- コア
  logic        i_req, i_ready, i_valid, d_req, d_we, d_ready, d_valid, irq, irq_ack;
  logic [31:3] i_addr;
  logic [31:0] d_addr;
  logic [63:0] i_data, d_wdata, d_rdata;
  logic [1:0]  d_size;
  logic        trace_valid;
  logic [31:0] trace_pc, trace_ci;
  rite_v2_core #(.UCODE(UCODE), .BOP_ADDR(BOP_ADDR)) core (
    .clk, .rst_n(core_rst_n), .i_req, .i_addr, .i_ready, .i_valid, .i_data, .d_req, .d_we, .d_size, .d_addr, .d_wdata, .d_ready, .d_valid, .d_rdata,
    .irq, .irq_ack, .con_valid, .con_data, .halted, .error, .err_code, .trace_valid, .trace_pc, .trace_ci);

  // --- 装置か記憶か
  logic        dev, dev_go, dev_q, dev_end, dev_we, dev_done, mem_ready, mem_valid, loading;
  logic [63:0] mem_rdata;
  logic [31:0] dev_rdata;
  assign loading = boot == B_LOAD;
  assign dev     = d_addr[26];
  assign d_ready = mem_ready && !loading && !dev_q;
  assign dev_go  = d_req && d_ready && dev;
  assign d_valid = mem_valid || dev_done;
  assign d_rdata = dev_done ? {32'd0, dev_rdata} : mem_rdata;
  assign load_ready = loading && mem_ready;

  rite_mem #(.BASE(BASE)) mem (
    .clk, .rst_n, .i_req, .i_addr(i_addr[22:3]), .i_ready, .i_valid, .i_data, .i_inval(1'b0),
    .d_req(loading ? load_we : d_req && !dev && !dev_q), .d_we(loading || d_we), .d_size(loading ? 2'd3 : d_size),
    .d_addr(loading ? {load_addr, 3'd0} : d_addr[22:0]), .d_wdata(loading ? load_data : d_wdata),
    .d_ready(mem_ready), .d_valid(mem_valid), .d_rdata(mem_rdata), .d_flush(flush), .d_flushing(flushing),
    .xclk, .ram_request, .ram_rnw, .ram_addr, .ram_burst, .ram_din, .ram_write_next, .ram_done, .ram_dout_valid, .ram_dout);

  // --- 装置: dev_q の間は番地が出ていて、その次 (dev_done) に答える
  logic        tick, irq_set;
  logic [$clog2(TICK_CYCLES)-1:0] count;
  logic [31:0] rng, rng1, rng2, clock_rdata;
  logic        own;                // この中の装置 (時計と乱数)
  assign dev_end = dev_q && (!dev_we || io_addr != MMIO_WFI || irq_set);
  assign io_we  = dev_end && dev_we;
  assign tick   = count == $clog2(TICK_CYCLES)'(TICK_CYCLES - 1);
  assign irq    = irq_set;
  assign rng1   = rng ^ (rng << 13);
  assign rng2   = rng1 ^ (rng1 >> 17);
  assign dev_rdata = own ? clock_rdata : io_rdata;
  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      dev_q <= 1'b0; dev_we <= 1'b0; dev_done <= 1'b0; io_addr <= '0; io_wdata <= '0; own <= 1'b0; clock_rdata <= '0;
      count <= '0; ticks <= '0; irq_set <= 1'b0; rng <= 32'd2_463_534_242;
    end else begin
      dev_q    <= dev_go || (dev_q && !dev_end);
      dev_done <= dev_q && !dev_we;
      if (dev_go) begin io_addr <= d_addr; io_wdata <= d_wdata[31:0]; dev_we <= d_we; end
      own <= 1'b1;
      unique case (io_addr)
        MMIO_TIMER_TICKS: clock_rdata <= ticks;
        MMIO_IRQ:         clock_rdata <= {31'd0, irq_set};
        MMIO_RNG:         clock_rdata <= rng2 ^ (rng2 << 5);
        default:          own <= 1'b0;
      endcase
      if (dev_q && !dev_we && io_addr == MMIO_RNG) rng <= rng2 ^ (rng2 << 5);
      if (io_we && io_addr == MMIO_IRQ && io_wdata[0]) irq_set <= 1'b0;
      if (core_rst_n) begin
        count <= tick ? '0 : count + 1'b1;
        if (tick) begin ticks <= ticks + 32'd1; irq_set <= 1'b1; end
      end
    end

  /* verilator lint_off UNUSEDSIGNAL */
  wire unused = &{1'b0, i_addr[31:23], d_addr[31:27], d_addr[25:23], irq_ack, trace_valid, trace_pc, trace_ci};
  /* verilator lint_on UNUSEDSIGNAL */
endmodule
