require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "open3"
require_relative "verilator"

class ChromaticPsgTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  RTL = File.join(ROOT, "fpga", "boards", "chromatic", "chromatic_rite_psg.sv")
  TB = RTL.sub(/\.sv\z/, "_tb.sv")
  PSG_DIR = File.join(ROOT, "vendor", "picoruby", "mrbgems", "picoruby-psg")
  REF_SRC = File.join(ROOT, "tools", "chromatic", "psg_ref.c")
  REF_BIN = File.join(ROOT, "build", "chromatic", "psg_ref")
  CLK_HZ = 33_554_432
  SAMPLE_HZ = 22_050

  class Script
    attr_reader :lines, :t

    def initialize
      @lines = []
      @t = 0
    end

    def run(n) = (@t += n; self)
    def add(op, a, v) = (@lines << [@t, op, a, v]; self)
    def reset = add(0, 0, 0)
    def reg(a, v) = add(1, a, v)
    def mute(tr, v) = add(2, tr, v)
    def tone(tr, period) = reg(tr * 2, period & 0xff).reg(tr * 2 + 1, period >> 8)
    def volume(tr, v) = reg(8 + tr, v)
    def unmute_all = (3.times { |tr| mute(tr, 0) }; self)
    def text = @lines.map { |l| l.join(" ") }.join("\n") + "\n"
  end

  class << self
    def mutex = (@mutex ||= Mutex.new)

    def ref
      mutex.synchronize do
        return @ref if @ref
        FileUtils.mkdir_p File.dirname(REF_BIN)
        out, st = Open3.capture2e("cc", "-O1", "-I", File.join(PSG_DIR, "include"), "-o", REF_BIN, REF_SRC,
                                  File.join(PSG_DIR, "ports", "common", "psg.c"))
        raise "cc could not build psg_ref:\n#{out}" unless st.success?
        @ref = REF_BIN
      end
    end

    def dut(cyc, frac)
      mutex.synchronize do
        @duts ||= {}
        @duts[[cyc, frac]] ||= begin
          dir = Dir.mktmpdir("psg_tb")
          (@dirs ||= []) << dir
          out, st = Open3.capture2e("verilator", "--binary", "--timing", "-Wall", "-Wno-lint", *ChromaticVerilator.flags, "-j", "0", "--Mdir", dir,
                                    "--top-module", "chromatic_rite_psg_tb", "-GCYC=#{cyc}", "-GFRAC=#{frac}", "-o", "tb", RTL, TB)
          raise "verilator could not build chromatic_rite_psg_tb:\n#{out}" unless st.success?
          File.join(dir, "tb")
        end
      end
    end

    def cleanup = (@dirs || []).each { |d| FileUtils.rm_rf(d) }
  end
  Minitest.after_run { cleanup }

  def need_tools
    skip "verilator is not installed" unless system("which verilator > /dev/null 2>&1")
    skip "cc is not installed" unless system("which cc > /dev/null 2>&1")
    skip "vendor/picoruby is not there (rake picoruby setup)" unless File.file?(File.join(PSG_DIR, "ports", "common", "psg.c"))
  end

  def compare(name, script, cyc: 500, frac: 11_025)
    need_tools
    n = script.t
    Dir.mktmpdir("psg_run") do |d|
      path = File.join(d, "#{name}.txt")
      File.write(path, script.text)
      ref_out, st = Open3.capture2e(self.class.ref, path, n.to_s)
      raise "psg_ref failed:\n#{ref_out}" unless st.success?
      t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      tb_out, st = Open3.capture2e(self.class.dut(cyc, frac), "+script=#{path}", "+out=#{File.join(d, 'out.txt')}", "+n=#{n}", chdir: ROOT)
      wall = Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0
      assert st.success? && tb_out.include?("PASS chromatic_rite_psg_tb"), "#{name}:\n#{tb_out.lines.first(10).join}"
      want = ref_out.lines.map { |l| l.split.map(&:to_i) }
      got = File.readlines(File.join(d, "out.txt")).map { |l| l.split.map(&:to_i) }
      assert_equal n, got.size, "#{name}: sample count"
      bad = want.each_index.find { |i| want[i] != got[i] }
      assert_nil bad, "#{name}: sample #{bad} is #{got[bad].inspect} from the circuit, #{want[bad].inspect} from psg.c" if bad
      assert(want.all? { |l, r| l == r }, "#{name}: pan 8 gives l == r")
      puts format("psg %-12s %6d samples match (%.1f s, %s)", name, n, wall, tb_out[/max_latency=\d+/])
      [want, tb_out]
    end
  end

  def distinct(want) = want.map(&:first).uniq.size

  def test_tones_at_many_periods_on_each_track
    s = Script.new.reset.unmute_all
    3.times { |tr| s.volume(tr, [15, 11, 6][tr]) }
    s.run(3)
    periods = [1, 2, 3, 5, 7, 16, 100, 0xff, 0x100, 0x101, 0x1ff, 0x2a5, 0x7ff, 0xabc, 0xfff, 0, 0x800, 0x0f0]
    3.times do |tr|
      periods.each { |p| s.tone(tr, p).run(50) }
      s.tone(tr, 0).run(20)
    end
    periods.each_with_index { |p, i| s.tone(0, p).tone(1, periods[(i + 5) % 18]).tone(2, periods[(i + 11) % 18]).run(40) }
    s.reg(0, 0x34).run(30)
    s.reg(1, 0x03).run(30)
    s.reg(1, 0xf3).run(30)
    s.reg(2, 0x10).reg(4, 0x20).run(30)
    s.reg(3, 0).reg(5, 0).run(30)
    want, = compare("tones", s)
    assert_operator distinct(want), :>, 5
  end

  def test_noise_periods_and_mixer_combinations
    s = Script.new.reset.unmute_all
    s.tone(0, 40).tone(1, 77).tone(2, 150)
    s.volume(0, 15).volume(1, 12).volume(2, 9).run(2)
    mixers = [0x07, 0x00, 0x38, 0x3f, 0x06, 0x05, 0x03, 0x31, 0x2a, 0x15, 0xff, 0xc7]
    mixers.each do |m|
      s.reg(7, m)
      [0, 1, 3, 31].each { |np| s.reg(6, np).run(70) }
    end
    s.reg(7, 0x07)
    (0..31).step(3) { |np| s.reg(6, np).run(150) }
    s.reg(6, 0xff).run(150)
    s.reg(6, 0x20).run(60)
    want, = compare("noise", s)
    assert_operator distinct(want), :>, 5
  end

  def test_all_envelope_shapes_with_short_and_long_periods
    s = Script.new.reset.unmute_all
    s.tone(0, 9).tone(1, 21).tone(2, 55).reg(7, 0x00).reg(6, 3)
    s.volume(0, 0x10).volume(1, 0x1f).volume(2, 0x18)
    s.reg(11, 2).reg(12, 0)
    16.times do |shape|
      [[2, 100], [1, 70], [23, 450]].each do |per, len|
        s.reg(11, per).reg(13, shape).run(len)
      end
    end
    s.volume(0, 0x05).reg(11, 3).reg(13, 0x0e).run(120)
    s.tone(1, 33).run(40)
    s.tone(2, 34).run(40)
    s.tone(0, 35).run(40)
    s.volume(0, 0x1c).reg(13, 0x0a).run(100)
    s.reg(11, 0).reg(12, 1).reg(13, 0x0c).run(700)
    s.reg(11, 0x40).reg(12, 0).run(200)
    s.reg(11, 0).reg(12, 0).run(60)
    s.reg(11, 5).run(200)
    want, = compare("envelope", s)
    assert_operator distinct(want), :>, 8
  end

  def test_volume_steps
    s = Script.new.reset.unmute_all
    s.tone(0, 3).tone(1, 4).tone(2, 5).reg(6, 2).reg(7, 0x00).reg(11, 4).reg(13, 0x0e).run(2)
    3.times do |tr|
      (0..31).to_a.push(0xff, 0xe0, 0x2f).each { |vol| s.volume(tr, vol).run(12) }
      s.volume(tr, 8)
    end
    s.volume(0, 15).volume(1, 15).volume(2, 15).run(60)
    want, = compare("volume", s)
    assert_operator distinct(want), :>, 10
  end

  def test_mute_on_and_off
    s = Script.new.reset.unmute_all
    s.tone(0, 2).tone(1, 3).tone(2, 5).run(40)
    [1, 0, 0x80, 0, 0xff, 0].each_with_index do |flag, i|
      8.times { |tr| s.mute(tr, flag).run(16) }
      s.mute(i % 3, 1).mute((i + 1) % 3, 1).run(20)
      s.mute(i % 3, 0).mute((i + 1) % 3, 0).run(10)
    end
    3.times { |tr| s.mute(tr, 1) }
    s.run(30)
    s.mute(1, 0).run(30)
    want, = compare("mute", s)
    assert_operator distinct(want), :>, 3
  end

  def test_three_loud_tracks_engage_soft_clip
    rng = Random.new(7)
    s = Script.new.reset.unmute_all
    s.tone(0, 1).tone(1, 2).tone(2, 3).reg(7, 0x00).reg(6, 0)
    s.volume(0, 15).volume(1, 15).volume(2, 15).run(80)
    s.reg(7, 0x07).run(80)
    s.reg(7, 0x00)
    300.times do
      3.times { |tr| s.volume(tr, rng.rand(16)) }
      s.run(6)
    end
    16.times { |a| 16.times { |b| s.volume(0, 15).volume(1, a).volume(2, b).run(4) } }
    want, = compare("softclip", s)
    assert_operator want.map(&:first).max, :>, 3600
  end

  def test_register_values_above_the_masks_and_registers_14_to_255
    rng = Random.new(11)
    s = Script.new.reset.unmute_all
    s.tone(0, 0x123).tone(1, 0x234).tone(2, 0x045).volume(0, 0x1f).volume(1, 9).volume(2, 12).reg(11, 3).reg(13, 0x0e).run(50)
    s.reg(1, 0xf7).reg(3, 0xe5).reg(5, 0xd2).run(50)
    s.reg(6, 0xe5).run(40)
    s.reg(7, 0xc0).run(40)
    s.reg(7, 0xff).run(20)
    s.reg(7, 0x38).run(20)
    s.reg(8, 0xe1).reg(9, 0xf2).reg(10, 0xe3).run(40)
    s.reg(12, 0).reg(13, 0xf5).run(60)
    s.reg(13, 0xfa).run(60)
    s.reg(8, 0x1f)
    s.reg(9, 0x1f)
    s.reg(10, 0x1f)
    (14..255).each_slice(8) do |chunk|
      chunk.each { |a| s.reg(a, rng.rand(256)) }
      s.run(2)
    end
    s.run(80)
    (14..255).each { |a| s.reg(a, 0xff).run(1) if a % 20 == 0 }
    s.run(60)
    want, = compare("masks", s)
    assert_operator distinct(want), :>, 3
  end

  def test_second_reset_mid_stream
    s = Script.new.reset.unmute_all
    s.tone(0, 20).tone(1, 33).tone(2, 70).volume(0, 0x10).volume(1, 14).volume(2, 0x1a).reg(7, 0x00).reg(6, 4).reg(11, 5).reg(13, 0x0a).run(300)
    s.reset.run(40)
    s.mute(1, 0).tone(1, 90).run(80)
    s.reset.mute(0, 0).tone(0, 12).volume(0, 0x1f).reg(11, 2).reg(13, 0x08).run(120)
    s.reset.reg(13, 0x0d).run(60)
    s.mute(2, 0).tone(2, 5).run(80)
    want, = compare("reset", s)
    assert_operator distinct(want), :>, 3
    assert_equal [0, 0], want[300]
  end

  def test_writes_on_consecutive_clock_cycles
    rng = Random.new(5)
    s = Script.new.reset.unmute_all
    s.reg(7, 0x00).reg(6, 2).volume(0, 12).volume(1, 0x1a).volume(2, 13).run(5)
    60.times do
      burst = []
      burst << [:tone, 0, rng.rand(0x400)] << [:tone, 1, rng.rand(0x400)] if rng.rand(2).zero?
      burst << [:tone, 2, rng.rand(1..0xfff)]
      burst << [:reg, 13, rng.rand(16)] if rng.rand(3).zero?
      burst << [:reg, 3, rng.rand(256)] << [:reg, 3, rng.rand(256)]
      burst << [:mute, rng.rand(3), rng.rand(2)] if rng.rand(3).zero?
      burst << [:reg, 11, rng.rand(1..9)]
      burst << [:reg, rng.rand(14), rng.rand(256)]
      burst << [:reg, 5, rng.rand(256)] << [:reg, 4, rng.rand(256)] << [:reg, 5, rng.rand(256)]
      burst << [:reg, 7, rng.rand(64)]
      burst.shuffle!(random: rng)
      burst.first(12).each do |kind, x, y|
        case kind
        when :tone then s.tone(x, y)
        when :reg then s.reg(x, y)
        else s.mute(x, y)
        end
      end
      s.run(rng.rand(1..30))
    end
    s.run(40)
    want, = compare("burst", s)
    assert_operator distinct(want), :>, 3
  end

  def fuzz(seed, n)
    rng = Random.new(seed)
    s = Script.new.reset.unmute_all
    s.run(1)
    while s.t < n
      rng.rand(1..6).times do
        case rng.rand(100)
        when 0..59 then s.reg(rng.rand(14), rng.rand(3).zero? ? rng.rand(256) : rng.rand(24))
        when 60..64 then s.reg(rng.rand(14..255), rng.rand(256))
        when 65..84 then s.mute(rng.rand(8), rng.rand(3).zero? ? rng.rand(256) : 0)
        when 85..87 then s.reset
        else s.tone(rng.rand(3), rng.rand(1..300))
        end
      end
      s.run(rng.rand(1..60))
    end
    s
  end

  def test_random_scripts
    [[1, 4000], [2, 4000], [3, 4000]].each do |seed, n|
      want, = compare("fuzz#{seed}", fuzz(seed, n))
      assert_operator distinct(want), :>, 3
    end
  end

  def test_the_board_clock_gives_22050_samples_a_second_with_every_op_in_time
    s = Script.new.reset.unmute_all
    s.tone(0, 100).tone(1, 150).tone(2, 200).volume(0, 0x1f).reg(11, 3).reg(13, 0x0e).reg(7, 0x00).reg(6, 1).run(200)
    s.tone(0, 0x21f).tone(1, 0x31).tone(2, 0x7e).run(100)
    s.reg(13, 0x0a).tone(0, 0x40).tone(1, 0x41).tone(2, 0x42).run(100)
    want, tb_out = compare("board", s, cyc: CLK_HZ / SAMPLE_HZ, frac: CLK_HZ % SAMPLE_HZ)
    assert_operator distinct(want), :>, 3
    first, last, hz = tb_out.match(/first_go=(\d+) last_go=(\d+).*clk_hz=(\d+)/).captures.map(&:to_i)
    assert_equal CLK_HZ, hz
    assert_in_delta (last - first).to_f / (s.t - 1), CLK_HZ.to_f / SAMPLE_HZ, 0.1
  end
end
