# 自作の top でも崩さない決まり (docs/superpowers/plans/2026-12-16-chromatic-rite.md の「不変条件」)。
# gw_sh を回す前の木 (build/chromatic/<name>/esp32t) を見て、破っていれば合成させない。
#   - 設定: JTAG を GPIO に転用しない ("JTAG": false)、SSPI / MSPI / BACKGROUND_PROGRAMMING / Multi_Boot が公式と同じ
#   - 電源: CHG_EN_FPGA と POWER_ON_FPGA の論理、充電の I2C (BSP) が top に残る
#   - ESP32: ESP32_EN / ESP32_IO0 の論理が top に残る (FPGA が握る。High にしないと ESP32 が起きない)
#   - 版: 公式でない build の system_monitor の version は公式より小さい (MR Updater が更新を勧めて戻せる)
module ChromaticInvariants
  CONFIG = { "JTAG" => false, "SSPI" => true, "MSPI" => true,
             "BACKGROUND_PROGRAMMING" => "jtag_sspi_qsspi", "Multi_Boot" => false }.freeze
  TOP_MUST = [/assign\s+CHG_EN_FPGA\s*=/, /POWER_ON_FPGA/, /ESP32_EN\s*<=/, /ESP32_IO0\s*<=/, /ESP32_EN_INT\s*<=\s*~UART_RTS/].freeze
  OFFICIAL_VERSION = [18, 14].freeze # [major, minor]
  OFFICIAL_TOP = File.expand_path("../../vendor/chromatic_fpga/esp32t/src/top.v", __dir__)
  RITE_MODULE = "chromatic_rite_emu".freeze
  RITE_TOP_MUST = [
    [/^\s*#{RITE_MODULE}\s+u_emu_system_top\(/, "instantiate #{RITE_MODULE} as u_emu_system_top"],
    [/\.rite_led\(rite_led\)/, "connect .rite_led(rite_led)"],
    [/\.POWER_GOOD\(cartridge_ready\)/, "connect .POWER_GOOD(cartridge_ready)"],
    [/\.cartridge_enable\(~POWER_ON_FPGA\)/, "connect .cartridge_enable(~POWER_ON_FPGA)"],
    [/if \(~lock_o\) begin\s+FPGA_LED_R <= 1'b1;\s+FPGA_LED_B <= 1'b1;\s+FPGA_LED_G <= 1'b1;/, "keep the ~lock_o all-off LED branch"],
    [/FPGA_LED_R <= rite_led\[2\];\s+FPGA_LED_G <= rite_led\[1\];\s+FPGA_LED_B <= rite_led\[0\];/, "drive FPGA_LED_R/G/B from rite_led"]
  ].freeze
  RITE_WRAPPER_MUST = [
    [/always_ff @\(posedge pclk\) power_good_q <= POWER_GOOD;/, "register POWER_GOOD in pclk before using it as a clear"],
    [/always_ff @\(posedge pclk or negedge power_good_q\)\s+if \(!power_good_q\) rst_sync <= 2'b00;/, "hold rite_core in reset while POWER_GOOD is low"],
    [/assign CART_RD\s+= 1'b1;/, "tie CART_RD inactive (1)"],
    [/assign CART_WR\s+= 1'b1;/, "tie CART_WR inactive (1)"],
    [/assign CART_CS\s+= 1'b1;/, "tie CART_CS inactive (1)"],
    [/assign CART_CLK\s+= 1'b0;/, "tie CART_CLK low"],
    [/assign CART_DATA_DIR_E\s+= 1'b1;/, "keep the cartridge data bus away from the FPGA (CART_DATA_DIR_E = 1)"],
    [/assign LINK_CLK\s+= 1'bz;/, "leave LINK_CLK undriven"],
    [/assign IR_LED\s+= 1'b0;/, "keep IR_LED off"],
    [/chromatic_rite_psg #\(\.CLK_HZ\(PCLK_HZ\)\) psg \(\s+\.clk\(pclk\), \.rst_n\(rst_sync\[1\]\),[^;]*\.left, \.right\s*\);/,
     "drive audio left / right only from chromatic_rite_psg, held in reset with rite_core"],
    [/assign o_emulator_reset\s+= ~rst_sync\[1\];/, "report the emulator as in reset only while rite_core is held in reset (appear_off)"],
    [/assign boot_rom_enabled\s+= 1'b0;/, "report the boot ROM as done (boot_rom_enabled = 1 keeps the backlight PWM at 0)"],
    [/\.clk\(pclk\), \.rst_n\(rst_sync\[1\]\)/, "run rite_core on pclk with the synchronized reset"],
    [/parameter int MS_CYCLES = 33_554\b/, "MS_CYCLES = 33_554"]
  ].freeze
  UNTOUCHED_TOP_LINE = /ESP32_EN|ESP32_IO0|ESP32_MCU_D4|CHG_EN_FPGA|FPGA_LED_EN|POWER_DOWN_IO|SDIO_LS/

  module_function

  def config_value(json, key)
    m = json.match(/"#{Regexp.escape(key)}"\s*:\s*("([^"]*)"|true|false|\d+)/) or return :missing
    v = m[1]
    v == "true" ? true : v == "false" ? false : (m[2] || v.to_i)
  end

  # system_monitor.sv の `reg [13:0] version = { ..., 6'd<minor>, 6'd<major> }` -> [major, minor]
  def version(sv)
    m = sv.match(/reg\s*\[13:0\]\s*version\s*=\s*\{(.*?)\};/m) or return nil
    nums = m[1].scan(/6'd(\d+)/).flatten.map(&:to_i)
    nums.size >= 2 ? [nums[-1], nums[-2]] : nil
  end

  # 破っている所の一覧 (空なら守っている)
  def violations(esp32t, official: false, rite: false)
    bad = []
    bad.concat(rite_violations(esp32t)) if rite
    cfg = File.read(File.join(esp32t, "impl", "evt1_x2_process_config.json"))
    CONFIG.each do |k, want|
      got = config_value(cfg, k)
      bad << "process_config #{k} is #{got.inspect}, must be #{want.inspect}" unless got == want
    end
    top = File.read(File.join(esp32t, "src", "top.v"))
    TOP_MUST.each { |re| bad << "top.v lost #{re.source}" unless top.match?(re) }
    ver = version(File.read(File.join(esp32t, "src", "rtl", "BSP", "system_monitor.sv")))
    if ver.nil?
      bad << "system_monitor.sv has no version"
    elsif official ? ver != OFFICIAL_VERSION : (ver <=> OFFICIAL_VERSION) >= 0
      bad << "version #{ver.join('.')} must be #{official ? '==' : '<'} #{OFFICIAL_VERSION.join('.')}"
    end
    bad
  end

  def untouched_top_lines(top) = top.lines.map(&:strip).grep(UNTOUCHED_TOP_LINE)

  def rite_violations(esp32t, official_top: OFFICIAL_TOP)
    bad = []
    top = File.read(File.join(esp32t, "src", "top.v"))
    RITE_TOP_MUST.each { |re, what| bad << "top.v must #{what}" unless top.match?(re) }
    bad << "top.v still instantiates emu_system_top" if top.match?(/\bemu_system_top\s+u_emu_system_top/)
    bad << "top.v lines on ESP32_EN / ESP32_IO0 / CHG_EN_FPGA / FPGA_LED_EN differ from the official" unless untouched_top_lines(top) == untouched_top_lines(File.read(official_top))
    sdc = File.read(File.join(esp32t, "src", "board", "evt1_x2", "evt1_x2.sdc"))
    bad << "evt1_x2.sdc still constrains cells inside u_emu_system_top" if sdc.match?(%r{^[^#\n]*u_emu_system_top/})
    wrapper = File.join(esp32t, "src", "rite", "#{RITE_MODULE}.sv")
    if File.file?(wrapper)
      sv = File.read(wrapper)
      RITE_WRAPPER_MUST.each { |re, what| bad << "#{RITE_MODULE}.sv must #{what}" unless sv.match?(re) }
    else
      bad << "#{wrapper} is not there"
    end
    bad
  end

  # SRAM の往復を見分けるため、写した木の version の minor を書き換える (公式より小さく)
  def set_minor!(esp32t, minor)
    path = File.join(esp32t, "src", "rtl", "BSP", "system_monitor.sv")
    sv = File.read(path)
    re = /(reg\s*\[13:0\]\s*version\s*=\s*\{.*?)6'd#{OFFICIAL_VERSION[1]}(\s*,\s*\/\/[^\n]*minor[^\n]*\n\s*6'd#{OFFICIAL_VERSION[0]})/m
    raise "no official version in #{path}" unless sv.match?(re)
    File.write(path, sv.sub(re) { "#{Regexp.last_match(1)}6'd#{minor}#{Regexp.last_match(2)}" })
  end
end
