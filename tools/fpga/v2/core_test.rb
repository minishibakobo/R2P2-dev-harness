require "minitest/autorun"
require "tmpdir"
require_relative "../test_helper"
require_relative "core_sim"
require_relative "cost"

# v2 のコアの回路が、参照と 1 命令ずつ同じに走ること。{pc, ci} の列と、終わりの記憶の全部を比べる
class FpgaV2CoreTest < Minitest::Test
  COUNT = 40_000

  def setup
    skip "verilator が無い (rake fpga:setup)" unless system("which verilator > /dev/null 2>&1")
    skip_without_mrbc!
  end

  def test_the_loads_run_like_the_reference
    FpgaV2::CoreSim.sim_bin
    FpgaV2::Build.booted(heap_size: FpgaV2::CoreSim::HEAP)
    Dir.mktmpdir do |dir|
      FpgaV2::Cost.loads.product([false, true]).map do |load, stall| # stall: 記憶が時々待たせる
        Thread.new do
          [load, stall, FpgaV2::CoreSim.check(FpgaV2::Cost.load_source(load, 100_000), File.join(dir, "#{load}#{stall}"), skip: 1_500_000, count: COUNT, stall: stall)]
        end
      end.map(&:value).each do |load, stall, r|
        assert r.ok, "#{load} (stall #{stall}): #{r.text}"
        assert_equal COUNT, r.insns
      end
    end
  end

  # マイクロ命令: 飛び先が全部あり、記憶に収まり、名前の無い命令は罠へ行く
  def test_microcode_assembles
    m = FpgaV2::CoreSim.ucode
    assert_operator m.words.size, :<=, FpgaV2::Ucode::DEPTH
    names = FpgaV2::Ops::NAMES
    assert_equal m.labels.fetch(:op_missing_restore), m.dispatch[names.index("STRING")]
    assert_equal m.labels.fetch(:op_missing), m.dispatch[names.index("GETGV")]
    assert_equal m.labels.fetch(:MOVE), m.dispatch[names.index("MOVE")]
  end
end
