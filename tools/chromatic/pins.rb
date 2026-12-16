# ModRetro Chromatic (Codex Edition) の版の固定と、板の定数。
# 上流は GPL-3.0 (chromatic_fpga / chromatic_mcu) と MIT (mruby-porting-kit)。harness には写さず、
# rake chromatic:setup が vendor/ へこの版で取る (docs/superpowers/plans/2026-12-16-chromatic-rite.md)。
module ChromaticPins
  Repo = Struct.new(:name, :url, :tag, :sha, :submodules, keyword_init: true)

  FPGA = Repo.new(
    name: "chromatic_fpga",
    url: "https://github.com/ModRetro/chromatic_fpga.git",
    tag: "v18.14",
    sha: "a01aa375147943cbcd4a41f41585220d55e0c28a",
    submodules: { "esp32t/src/Gameboy_MiSTer" => "44f43d5797cf6e67480c156b47974d6f1ca9ce4a" }
  )

  # tag v4.6 の app の版 (sdkconfig.defaults の CONFIG_APP_PROJECT_VER) が 0.13.8
  MCU = Repo.new(
    name: "chromatic_mcu",
    url: "https://github.com/ModRetro/chromatic_mcu.git",
    tag: "v4.6",
    sha: "63ed3b62b16768ad2415c9e3b865b438ca40fcc6",
    submodules: {}
  )
  MCU_APP_VERSION = "0.13.8".freeze

  # tag が無いので commit で固定する。基準は mruby 4.1.0-rc2
  PORTING_KIT = Repo.new(
    name: "mruby-porting-kit",
    url: "https://github.com/kishima/mruby-porting-kit.git",
    tag: nil,
    sha: "eb313343c060ffc961c84d4d5ee0be1034c96c33",
    submodules: {}
  )

  REPOS = [FPGA, MCU, PORTING_KIT].freeze

  # 板
  IDCODE = 0x1281b # GW5A-25 (openFPGALoader --detect)
  CABLE = "gwu2x"  # 本体の USB ハブの下の JTAG ブリッジ (FPGA の回路とは別のチップ)
  GOWIN_VERSION = "1.9.12.03" # 公式の合成が通った版。正は Linux x86_64 版 (Mac は container か QEMU)
  # v1.2.0 は既定 (ENABLE_CABLE_ALL) で gwu2x を持ち、--list-fpga に 0x0001281b GW5A-25 がある (Linux で build して確かめた)
  # Ubuntu 24.04 の apt の 0.12.0 は gwu2x を持たない
  OPENFPGALOADER_VERSION = "v1.2.0".freeze
  DEVICE = "GW5A-EV25UG256CC1/I0".freeze
  CLK_FPGA_HZ = 33_554_320 # CLK_FPGA = 33.55432 MHz
  ESP32_FLASH_SIZE = 4 * 1024 * 1024
  # FPGA のソフト USB の CDC (usbuvcuart_top.v の usb_desc: VENDORID 16'h374E、PRODUCTSTR "Chromatic - Player XX")
  USB_VENDOR_ID = 0x374e
  USB_PRODUCT_PREFIX = "Chromatic".freeze
  # 公式の top の build (esp32t/build.tcl の OUTPUT_BASE_NAME)
  OUTPUT_BASE = "evt1_x2".freeze
end
