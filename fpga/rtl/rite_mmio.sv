// rite_core の装置の bus (番地、書く値、書く、読む値) を、番地の表 (docs/spec.md §10「Chromatic の装置の番地」、
// 正本は tools/fpga/mmio.rb) で GPIO・文字の表・音源に振る。Chromatic の wrapper、PERIDOT-Air の top、rite_core_tb が同じ物を置く。
//
// - GPIO: latch (OUT、DIR、PULL_UP、PULL_DOWN) をここに持つ。ピンの水準は host の板のモデル
//   (firmware-patches/posix-board-gpio.patch) と同じ式で、pull up / pull down は水準に効かない (読み書きできる latch だけ):
//   (dir & out) | (~dir & ((ext_drive & ext_level) | ~ext_drive))
// - 読む値: 番地を置いた次の cycle に揃う (rite_ram と同じ同期読み)。読んで変わる番地 (RNG) は持たない。表に無い番地は 0
// - LCD_PUT: x (bit 0〜7) が 0〜19、y (bit 8〜15) が 0〜8 の時だけ lcd_we の 1 cycle の pulse を出す
// - PSG_*: psg_we の 1 cycle の pulse が psg_op (0 select_pwm、1 send_reg、2 mute)、psg_a (bit 0〜7)、psg_v (bit 8〜15) を運ぶ
// - 時計 (TIMER_TICKS、WFI、IRQ) は rite_core の中にあり (sleep_ms)、ここでは持たない
`timescale 1ns / 1ps
module rite_mmio
  import rite_mmio_pkg::*;
(
  input  logic        clk,
  input  logic        rst_n,
  input  logic [31:0] io_addr,
  input  logic [31:0] io_wdata,
  input  logic        io_we,
  output logic [31:0] io_rdata,
  input  logic [31:0] ext_drive,
  input  logic [31:0] ext_level,
  output logic [31:0] pins,       // ピンの水準 (bit n = pin n)
  output logic        lcd_we,
  output logic [4:0]  lcd_x,
  output logic [3:0]  lcd_y,
  output logic [7:0]  lcd_c,
  output logic        psg_we,
  output logic [1:0]  psg_op,
  output logic [7:0]  psg_a,
  output logic [7:0]  psg_v
);
  logic [31:0] out, dir, pull_up, pull_down;
  assign pins = (dir & out) | (~dir & ((ext_drive & ext_level) | ~ext_drive));

  always_ff @(posedge clk or negedge rst_n)
    if (!rst_n) begin
      out <= '0; dir <= '0; pull_up <= '0; pull_down <= '0; io_rdata <= '0;
    end else begin
      if (io_we)
        case (io_addr)
          MMIO_GPIO_OUT:       out <= io_wdata;
          MMIO_GPIO_DIR:       dir <= io_wdata;
          MMIO_GPIO_PULL_UP:   pull_up <= io_wdata;
          MMIO_GPIO_PULL_DOWN: pull_down <= io_wdata;
          default: ;
        endcase
      case (io_addr)
        MMIO_GPIO_OUT:       io_rdata <= out;
        MMIO_GPIO_DIR:       io_rdata <= dir;
        MMIO_GPIO_IN:        io_rdata <= pins;
        MMIO_GPIO_PULL_UP:   io_rdata <= pull_up;
        MMIO_GPIO_PULL_DOWN: io_rdata <= pull_down;
        default:             io_rdata <= '0;
      endcase
    end

  assign lcd_x  = io_wdata[4:0];
  assign lcd_y  = io_wdata[11:8];
  assign lcd_c  = io_wdata[23:16];
  assign lcd_we = io_we && io_addr == MMIO_LCD_PUT && io_wdata[7:0] < 8'd20 && io_wdata[15:8] < 8'd9;

  assign psg_a  = io_wdata[7:0];
  assign psg_v  = io_wdata[15:8];
  assign psg_we = io_we && (io_addr == MMIO_PSG_SELECT || io_addr == MMIO_PSG_REG || io_addr == MMIO_PSG_MUTE);
  assign psg_op = (io_addr == MMIO_PSG_SELECT) ? 2'd0 : (io_addr == MMIO_PSG_REG) ? 2'd1 : 2'd2;

  /* verilator lint_off UNUSEDSIGNAL */
  wire unused = &{1'b0, io_wdata[31:24]};
  /* verilator lint_on UNUSEDSIGNAL */
endmodule
