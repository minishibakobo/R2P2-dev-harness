# openFPGALoader で Chromatic の GWU2X に触る argv と、その出力の読み取り。
# 書き込みは SRAM だけ。外部 flash (--write-flash / -f) の argv はここで作らず、作ろうとしたら落とす。
require_relative "pins"

module ChromaticLoader
  class Error < StandardError; end

  FLASH_FLAGS = %w[-f --write-flash --external-flash --dump-flash --erase --bulk-erase --unprotect-flash -o --offset
                   --flash-sector --spi --mcufw].freeze

  module_function

  def cable
    ENV["CHROMATIC_CABLE"] || ChromaticPins::CABLE
  end

  def loader
    ENV["OPENFPGALOADER"] || "openFPGALoader"
  end

  def list_cables_argv
    [loader, "--list-cables"]
  end

  def detect_argv
    [loader, "--cable", cable, "--detect"]
  end

  # SRAM へ書く (電源を切ると消える)。.fs は Gowin の bitstream
  def sram_argv(fs)
    raise Error, "#{fs} is not a .fs" unless fs.end_with?(".fs")
    safe!([loader, "--cable", cable, "--write-sram", fs])
  end

  # 外部 flash に触る flag が混ざった argv は作らない (人の承認を得て一度ずつ、手で打つ)
  def safe!(argv)
    bad = argv & FLASH_FLAGS
    raise Error, "refusing external flash flags #{bad.join(' ')} (SRAM only; ask a human first)" unless bad.empty?
    argv
  end

  # `openFPGALoader --list-cables` に gwu2x があるか
  def gwu2x?(list_output)
    list_output.each_line.any? { |l| l.strip.split(/\s+/).first == ChromaticPins::CABLE }
  end

  # `--detect` の出力の idcode を全部 (index の順)
  def idcodes(detect_output)
    detect_output.scan(/idcode\s+0x([0-9a-fA-F]+)/).flatten.map { |h| h.to_i(16) }
  end

  def detect_ok?(detect_output)
    idcodes(detect_output).include?(ChromaticPins::IDCODE)
  end
end
