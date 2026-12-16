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
  def violations(esp32t, official: false)
    bad = []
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

  # SRAM の往復を見分けるため、写した木の version の minor を書き換える (公式より小さく)
  def set_minor!(esp32t, minor)
    path = File.join(esp32t, "src", "rtl", "BSP", "system_monitor.sv")
    sv = File.read(path)
    re = /(reg\s*\[13:0\]\s*version\s*=\s*\{.*?)6'd#{OFFICIAL_VERSION[1]}(\s*,\s*\/\/[^\n]*minor[^\n]*\n\s*6'd#{OFFICIAL_VERSION[0]})/m
    raise "no official version in #{path}" unless sv.match?(re)
    File.write(path, sv.sub(re) { "#{Regexp.last_match(1)}6'd#{minor}#{Regexp.last_match(2)}" })
  end
end
