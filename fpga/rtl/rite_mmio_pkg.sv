// tools/fpga/mmio.rb が書く (rake fpga:rite:hex)。手で直さない。番地の意味は docs/spec.md §10「Chromatic の装置の番地」
/* verilator lint_off UNUSEDPARAM */
package rite_mmio_pkg;
  localparam logic [31:0] MMIO_BASE = 32'h0400_0000;
  localparam logic [31:0] MMIO_GPIO_OUT = 32'h0400_0000;
  localparam logic [31:0] MMIO_GPIO_DIR = 32'h0400_0004;
  localparam logic [31:0] MMIO_GPIO_IN = 32'h0400_0008;
  localparam logic [31:0] MMIO_GPIO_PULL_UP = 32'h0400_000C;
  localparam logic [31:0] MMIO_GPIO_PULL_DOWN = 32'h0400_0010;
  localparam logic [31:0] MMIO_TIMER_TICKS = 32'h0400_0020;
  localparam logic [31:0] MMIO_WFI = 32'h0400_0024;
  localparam logic [31:0] MMIO_IRQ = 32'h0400_0028;
  localparam logic [31:0] MMIO_RNG = 32'h0400_002C;
  localparam logic [31:0] MMIO_LCD_PUT = 32'h0400_0100;
  localparam logic [31:0] MMIO_PSG_SELECT = 32'h0400_0200;
  localparam logic [31:0] MMIO_PSG_REG = 32'h0400_0204;
  localparam logic [31:0] MMIO_PSG_MUTE = 32'h0400_0208;
  localparam logic [31:0] MMIO_IRQ_TICK = 32'd1;
endpackage
/* verilator lint_on UNUSEDPARAM */
