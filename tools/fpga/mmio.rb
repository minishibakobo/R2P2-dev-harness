# Chromatic の装置の番地 (docs/spec.md §10「Chromatic の装置の番地」) の code の正本 (Ruby コード)。
# rite_core と v2 が同じ番地で装置を触るための約束で、ここから次を取る:
# - rite_core の SV の package (fpga/rtl/rite_mmio_pkg.sv、rake fpga:rite:hex が pkg で書き、mmio_test が古くないか見る)
# - v2 の tools/fpga/v2/layout.rb の MMIO_*
# 番地は空いた所に足し、在る番地の意味は変えない (変えるのはそれだけの PR、CLAUDE.md の「並行開発」)
module FpgaMmio
  ROOT = File.expand_path("../..", __dir__)
  PKG = File.join(ROOT, "fpga", "rtl", "rite_mmio_pkg.sv")

  BASE = 0x0400_0000
  # 名前 => 番地 (読む / 書くの意味は docs/spec.md の表)
  TABLE = {
    "GPIO_OUT" => 0x0400_0000,
    "GPIO_DIR" => 0x0400_0004,
    "GPIO_IN" => 0x0400_0008,
    "GPIO_PULL_UP" => 0x0400_000C,
    "GPIO_PULL_DOWN" => 0x0400_0010,
    "TIMER_TICKS" => 0x0400_0020,
    "WFI" => 0x0400_0024,
    "IRQ" => 0x0400_0028,
    "RNG" => 0x0400_002C,
    "LCD_PUT" => 0x0400_0100,
    "PSG_SELECT" => 0x0400_0200,
    "PSG_REG" => 0x0400_0204,
    "PSG_MUTE" => 0x0400_0208
  }.freeze
  TABLE.each { |name, addr| const_set(name, addr) }
  # MMIO_IRQ の bit
  IRQ_TICK = 1

  module_function

  def hex(addr) = format("32'h%04X_%04X", addr >> 16, addr & 0xFFFF)

  # rite_core と wrapper が import する SV の package
  def pkg
    lines = ["// tools/fpga/mmio.rb が書く (rake fpga:rite:hex)。手で直さない。番地の意味は docs/spec.md §10「Chromatic の装置の番地」",
             "/* verilator lint_off UNUSEDPARAM */",
             "package rite_mmio_pkg;"]
    lines << "  localparam logic [31:0] MMIO_BASE = #{hex(BASE)};"
    TABLE.each { |name, addr| lines << "  localparam logic [31:0] MMIO_#{name} = #{hex(addr)};" }
    lines << "  localparam logic [31:0] MMIO_IRQ_TICK = 32'd#{IRQ_TICK};"
    lines << "endpackage"
    lines << "/* verilator lint_on UNUSEDPARAM */"
    lines.join("\n") + "\n"
  end
end
