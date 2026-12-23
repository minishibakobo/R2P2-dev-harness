require "minitest/autorun"
require "open3"
require_relative "build"
require_relative "stack_move"

# task と fiber の context の stack と ci を伸ばす所 (D140)
class FpgaV2StackTest < Minitest::Test
  parallelize_me!

  include FpgaV2::Layout

  PROGRAMS = Dir[File.join(FpgaV2::Build::ROOT, "fpga/v2/programs/*.rb")].sort

  def setup
    skip "host の picoruby が無い (rake fpga:picoruby)" unless File.executable?(FpgaConverter.default_picoruby)
  end

  # 積むたびに移しても、出力は host と同じ (番地を持ち越す firmware が無い)
  PROGRAMS.each do |path|
    name = File.basename(path, ".rb")
    define_method("test_#{name}_with_the_stack_moved_at_every_frame") do
      host, = Open3.capture2(FpgaConverter.default_picoruby, path)
      out, moves = FpgaV2::Build.with_booted([FpgaV2::Build.compile_source(File.read(path))], max_steps: 200_000_000) do |r|
        r.extend(FpgaV2::StackMove)
        [r.run, r.moves]
      end
      assert_equal host.b, out
      assert_operator moves, :>, 0
    end
  end

  # task の context の stack (値の数) と ci (数) の、走っている間の最大。止まった task は余りを返すので、終わった後の像では測れない
  module PeakSize
    include FpgaV2::Layout
    def peak = @peak ||= [0, 0]

    def extend_ctx(...)
      if @ctx != r32(FpgaV2::Ref::ROOT_C_AT)
        now = [(@stend - @stbase) / VALUE, (@ciend - r32(@ctx + CTX_CIBASE)) / CI_SIZE]
        @peak = peak.zip(now).map(&:max)
      end
      super
    end
  end

  # task は小さく始まり、深い呼び出しの分だけ伸びる
  def test_the_stack_of_a_task_grows_only_as_deep_as_the_calls
    size = lambda do |src|
      FpgaV2::Build.with_booted([FpgaV2::Build.compile_source(src)], max_steps: 100_000_000) do |r|
        r.extend(PeakSize)
        r.run
        [*r.peak, r.stats[:stack_extend]]
      end
    end
    values, frames, = size.("puts 1\n")
    assert_operator values, :>=, TASK_STACK_INIT_SIZE + STACK_RESERVE
    assert_operator values, :<=, (TASK_STACK_INIT_SIZE + STACK_RESERVE) * 3 / 2
    assert_operator frames, :>=, TASK_CI_INIT_SIZE + CI_RESERVE
    assert_operator frames, :<=, (TASK_CI_INIT_SIZE + CI_RESERVE) * 2
    deep_values, deep_frames, extended = size.("def f(n) = n == 0 ? 0 : 1 + f(n - 1)\nputs f(300)\n")
    assert_operator deep_values, :>, 300 + STACK_RESERVE
    assert_operator deep_frames, :>, 300 + CI_RESERVE
    assert_operator extended, :>, 0
  end
end
