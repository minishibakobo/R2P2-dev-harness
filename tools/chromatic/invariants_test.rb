require "minitest/autorun"
require "tmpdir"
require "fileutils"
require_relative "invariants"

class ChromaticInvariantsTest < Minitest::Test
  OFFICIAL = File.expand_path("../../vendor/chromatic_fpga/esp32t", __dir__)

  CONFIG = <<~JSON
    { "BACKGROUND_PROGRAMMING": "jtag_sspi_qsspi", "JTAG": false, "MSPI": true, "Multi_Boot": false, "SSPI": true }
  JSON
  TOP = <<~V
    assign CHG_EN_FPGA = 1'b1; // POWER_ON_FPGA
    always @(posedge c) begin ESP32_EN <= x; ESP32_IO0 <= y; end
    always @(posedge c) ESP32_EN_INT <= ~UART_RTS;
  V
  SM = <<~SV
    reg [13:0] version = {
        1'd0,  // 1 bit reserved
        1'd0,  // 1 bit debug,
        6'd14, // 6 bits minor version
        6'd18  // 6 bits major version
    };
  SV

  def tree(dir, config: CONFIG, top: TOP, sm: SM)
    FileUtils.mkdir_p File.join(dir, "impl")
    FileUtils.mkdir_p File.join(dir, "src", "rtl", "BSP")
    File.write(File.join(dir, "impl", "evt1_x2_process_config.json"), config)
    File.write(File.join(dir, "src", "top.v"), top)
    File.write(File.join(dir, "src", "rtl", "BSP", "system_monitor.sv"), sm)
    dir
  end

  def test_official_shape_passes
    Dir.mktmpdir { |d| assert_empty ChromaticInvariants.violations(tree(d), official: true) }
  end

  def test_jtag_as_gpio_is_refused
    Dir.mktmpdir do |d|
      bad = ChromaticInvariants.violations(tree(d, config: CONFIG.sub('"JTAG": false', '"JTAG": true')), official: true)
      assert(bad.any? { |b| b.include?("JTAG") })
    end
  end

  def test_lost_charger_or_esp32_enable_is_refused
    Dir.mktmpdir do |d|
      bad = ChromaticInvariants.violations(tree(d, top: "module top; endmodule\n"), official: true)
      assert(bad.any? { |b| b.include?("CHG_EN_FPGA") })
      assert(bad.any? { |b| b.include?("ESP32_EN") })
    end
  end

  def test_own_build_must_be_older_than_official
    Dir.mktmpdir do |d|
      tree(d)
      assert(ChromaticInvariants.violations(d).any? { |b| b.include?("version 18.14 must be <") })
      ChromaticInvariants.set_minor!(d, 13)
      assert_equal [18, 13], ChromaticInvariants.version(File.read(File.join(d, "src", "rtl", "BSP", "system_monitor.sv")))
      assert_empty ChromaticInvariants.violations(d)
    end
  end

  # vendor に公式の木があれば、それ自体が決まりを満たすこと (検査が実物に合っていること)
  def test_real_official_tree
    skip "vendor/chromatic_fpga is not there (rake chromatic:setup)" unless File.directory?(OFFICIAL)
    assert_empty ChromaticInvariants.violations(OFFICIAL, official: true)
    Dir.mktmpdir do |d|
      FileUtils.mkdir_p File.join(d, "src", "rtl", "BSP")
      FileUtils.cp File.join(OFFICIAL, "src", "rtl", "BSP", "system_monitor.sv"), File.join(d, "src", "rtl", "BSP")
      ChromaticInvariants.set_minor!(d, 13)
      assert_equal [18, 13], ChromaticInvariants.version(File.read(File.join(d, "src", "rtl", "BSP", "system_monitor.sv")))
    end
  end
end
