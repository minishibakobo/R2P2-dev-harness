require "minitest/autorun"
require "tmpdir"
require_relative "rite_mem"

# cache と PSRAM の口。乱数の読み書きを影の記憶と比べ、最後に書き戻して PSRAM の中身も比べる (tb の中)
class FpgaRiteMemTest < Minitest::Test
  def setup
    skip "verilator が無い (rake fpga:setup)" unless system("which verilator > /dev/null 2>&1")
    FpgaRiteMem.sim_bin
  end

  def test_random_accesses_match_a_shadow_memory
    [[], ["+VIDEO=1"]].product([1, 2]).map { |video, seed| Thread.new { FpgaRiteMem.sim("+RANDOM=400000", "+SEED=#{seed}", *video) } }.map(&:value).each do |o, ok|
      assert ok, o
      assert_match(/ 0 bad$/, o)
    end
  end

  # 番地の列の数え: 命令 2 行、データは同じ組の 3 行 (2 way なので 1 つが追い出され、書いた行は書き戻す)
  def test_trace_counts_misses
    Dir.mktmpdir do |dir|
      f = File.join(dir, "t.txt")
      insn = [0x0, 0x8, 0x20].map { |a| 1 << 31 | a }
      data = [[0x100, 1], [0x108, 0], [0x1100, 0], [0x2100, 0], [0x100, 0]].map { |a, w| w << 30 | 3 << 28 | a }
      File.write(f, (insn + data).map { |w| format("%08x\n", w) }.join)
      w = FpgaRiteMem.trace(f)
      assert_equal [3, 5, 2, 4, 1], [w.insns, w.data, w.i_miss, w.d_miss, w.writebacks]
      assert_operator w.i_wait, :<, 2 * 30
      assert_operator w.d_wait, :<, 4 * 30
    end
  end
end
