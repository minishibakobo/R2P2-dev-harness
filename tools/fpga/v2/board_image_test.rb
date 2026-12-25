require "minitest/autorun"
require "tmpdir"
require_relative "../test_helper"
require_relative "board_image"

# 像の列 (board_image.rb) を積み込みの回路 (rite_v2_load.sv) に 1 bit ずつ送ると、記憶が元と同じになること
class FpgaV2BoardImageTest < Minitest::Test
  ROOT = FpgaV2::CoreSim::ROOT
  I = FpgaV2::BoardImage

  def load(words, *flags)
    skip "verilator が無い (rake fpga:setup)" unless system("which verilator > /dev/null 2>&1")
    Dir.mktmpdir do |dir|
      o, st = Open3.capture2e("verilator", "--binary", "--timing", "-O3", "-Wno-fatal", "--Mdir", dir, "--top-module", "rite_v2_load_tb", "-o", "tb",
                              "#{ROOT}/fpga/rtl/rite_v2_load.sv", "#{ROOT}/fpga/tb/rite_v2_load_tb.sv")
      assert st.success?, o
      File.binwrite("#{dir}/s", I.stream(words.pack("Q>*")))
      o, = Open3.capture2e("#{dir}/tb", "+STREAM=#{dir}/s", "+OUT=#{dir}/o", *flags)
      [o, File.readlines("#{dir}/o").grep_v(%r{\A[/@]}).flat_map { |l| l.split.map(&:hex) }]
    end
  end

  def words
    rng = Random.new(5)
    w = Array.new(4096, 0)
    [[0, 40], [60, 3], [70, 1], [2000, 700], [4090, 6]].each { |at, n| n.times { |i| w[at + i] = rng.rand(4) == 0 ? 0 : rng.rand(1 << 64) } }
    w
  end

  def test_the_circuit_writes_the_same_memory
    o, got = load(words)
    assert_match(/^ *DONE/, o)
    assert_equal words, got
  end

  def test_a_broken_bit_is_bad
    o, = load(words, "+BREAK=1")
    assert_match(/^ *BAD/, o)
  end

  def test_segments_join_over_short_gaps
    assert_equal [[1, 4], [20, 1]], I.segments([0, 5, 0, 0, 6] + [0] * 15 + [7, 0])
  end
end
