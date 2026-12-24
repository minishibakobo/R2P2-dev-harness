require "fileutils"
require "open3"
require "tmpdir"
require_relative "invariants"
require_relative "font"
require_relative "verilator"

module ChromaticRite
  ROOT = File.expand_path("../..", __dir__)
  WRAPPER = File.join(ROOT, "fpga", "boards", "chromatic", "chromatic_rite_emu.sv")
  VIDEO = File.join(ROOT, "fpga", "boards", "chromatic", "chromatic_rite_video.sv")
  PSG = File.join(ROOT, "fpga", "boards", "chromatic", "chromatic_rite_psg.sv")
  RTL = %w[rite_image_pkg rite_mmio_pkg rite_int_pkg rite_ram rite_rom rite_int rite_core rite_mmio].map { |n| File.join(ROOT, "fpga", "rtl", "#{n}.sv") }.freeze
  SOURCES = (RTL + [VIDEO, PSG, WRAPPER]).freeze
  MODULE = "chromatic_rite_emu".freeze
  MINOR = 12
  DIR = "src/rite".freeze
  ROM = "#{DIR}/rom.hex".freeze
  FONT = "#{DIR}/#{File.basename(ChromaticFont::HEX)}".freeze

  LED_BLOCK = /(                \/\/ normal operations - switch on and\/or not connected over USB\n).*?(\n        end\n    end\n\n    wire \[15:0\]       hWrBurstQ;)/m
  LED_ASSIGNS = "                FPGA_LED_R <= rite_led[2];\n                FPGA_LED_G <= rite_led[1];\n                FPGA_LED_B <= rite_led[0];\n".freeze
  PORT_TAIL = /(\.latched_cart_rst_n \(latched_cart_rst_n\))[ \t]*\n(\s*)\);/
  CART_PATH = %w[setup hold].map { |k| %r{^set_multicycle_path -#{k} -start -from \[get_regs \{u_emu_system_top/u_cart/CART_DIN_r1_\*\}\][^\n]*\n} }.freeze
  TOP_ENTRY =%(        <File path="src/top.v" type="file.verilog" enable="1"/>\n).freeze

  module_function

  def replace_once!(path, pattern)
    text = File.read(path)
    n = text.scan(pattern).size
    raise "#{path}: #{pattern.inspect} matches #{n} times, expected exactly once" unless n == 1
    File.write(path, text.sub(pattern) { yield(Regexp.last_match) })
  end

  def edit_top!(esp32t)
    top = File.join(esp32t, "src", "top.v")
    replace_once!(top, "emu_system_top u_emu_system_top(") { "#{MODULE} u_emu_system_top(" }
    replace_once!(top, PORT_TAIL) { |m| "#{m[1]},\n        .rite_led(rite_led)\n#{m[2]});" }
    replace_once!(top, "    wire [7:0]  pmic_sys_status;\n") { |m| "#{m[0]}    wire [2:0]  rite_led;\n" }
    replace_once!(top, LED_BLOCK) { |m| "#{m[1]}#{LED_ASSIGNS}#{m[2]}" }
  end

  def edit_project!(esp32t)
    files = SOURCES.map { |f| %(        <File path="#{DIR}/#{File.basename(f)}" type="file.verilog" enable="1"/>\n) }
    files << %(        <File path="#{ROM}" type="file.other" enable="1"/>\n)
    files << %(        <File path="#{FONT}" type="file.other" enable="1"/>\n)
    replace_once!(File.join(esp32t, "evt1_x2.gprj"), TOP_ENTRY) { |m| files.join + m[0] }
  end

  def edit_sdc!(esp32t)
    sdc = File.join(esp32t, "src", "board", "evt1_x2", "evt1_x2.sdc")
    CART_PATH.each { |re| replace_once!(sdc, re) { "" } }
  end

  def copy_sources!(esp32t, rom_hex)
    dir = File.join(esp32t, DIR)
    FileUtils.mkdir_p dir
    FileUtils.cp SOURCES, dir
    FileUtils.cp ChromaticFont::HEX, File.join(esp32t, FONT)
    File.write(File.join(esp32t, ROM), rom_hex)
  end

  def testbench
    Dir.mktmpdir do |d|
      srcs = SOURCES + [WRAPPER.sub(/\.sv\z/, "_tb.sv")]
      out, st = Open3.capture2e("verilator", "--binary", "--timing", "-Wall", *ChromaticVerilator.flags, "-j", "0", "--Mdir", d,
                                "--top-module", "#{MODULE}_tb", "-o", "tb", *srcs)
      raise "verilator could not build #{MODULE}_tb:\n#{out}" unless st.success?
      out, st = Open3.capture2e(File.join(d, "tb"), chdir: ROOT)
      raise "#{MODULE}_tb failed:\n#{out}" unless st.success? && out.include?("PASS #{MODULE}_tb")
      out
    end
  end

  def apply!(esp32t, rom_hex:)
    edit_top!(esp32t)
    edit_project!(esp32t)
    edit_sdc!(esp32t)
    copy_sources!(esp32t, rom_hex)
    ChromaticInvariants.set_minor!(esp32t, MINOR)
  end
end
