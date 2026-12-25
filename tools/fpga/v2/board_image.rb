# 板へ運ぶ像: 起動を済ませた記憶に app を置いた物 (参照が作る)。PSRAM へ写せば、コアはそこから続きを走る (rake fpga:v2:image)。
# 形は fpga/rtl/rite_v2_load.sv が読む語の列 (64 bit、big endian)。0 だけの所は入れない (積み込みの始めに回路が 0 で埋める)
require_relative "core_sim"

module FpgaV2
  module BoardImage
    MAGIC = 0x5249_5445_5632_494D
    GAP = 8 # この数より短い 0 の並びは、区間を切らずに入れる

    module_function

    # 起動の直後の記憶 (7 MB) に app の .mrb を置いた物
    def memory(mrb) = Build.with_booted([mrb], max_steps: 0, heap_size: CoreSim::HEAP) { |r| CoreSim.board_memory(r) }

    # 記憶 → 語の列のバイト
    def stream(memory)
      words = memory.unpack("Q>*")
      sum = 0
      out = [MAGIC].pack("Q>")
      segments(words).each do |at, n|
        part = words[at, n]
        out << [at * 8, n].pack("N2") << part.pack("Q>*")
        part.each { |w| sum = (((sum << 1 | sum >> 31) & 0xFFFF_FFFF) + (w >> 32) + (w & 0xFFFF_FFFF)) & 0xFFFF_FFFF }
      end
      out << [sum, 0].pack("N2")
    end

    # 0 でない区間 [[語の番号, 数]]
    def segments(words)
      list = []
      words.each_with_index do |w, i|
        next if w.zero?
        if list.any? && i - list.last.sum <= GAP then list.last[1] = i - list.last[0] + 1
        else list << [i, 1]
        end
      end
      list
    end
  end
end
