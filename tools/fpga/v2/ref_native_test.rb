require "minitest/autorun"
require_relative "build"

# ref.rb を Spinel で native にした物 (ref_native.rb) が、CRuby で走らせた物と、記憶の中身まで同じに終わるか
class FpgaV2RefNativeTest < Minitest::Test
  parallelize_me! # 計算は Build.with_booted が fork した子の中

  L = FpgaV2::Layout
  B = FpgaV2::Build

  # 足すと native で走らなくなる、空の module (ref_native.rb の VARIANTS に無い)
  module OnCRuby; end

  def setup
    skip "mrbc が無い (rake fpga:picoruby)" unless File.executable?(B.mrbc)
  end

  def skip_without_spinel!
    skip "Spinel が無い (tools/fpga/v2/setup_spinel.sh)" unless FpgaV2::Ref::Native.spinel?
  end

  # 走り終えた (止まった) 参照の全部: 出力、止まった理由、命令の数、数えた物、ヒープ、板、cache、記憶
  STATE = lambda do |r|
    err = begin
      r.run
      nil
    rescue StandardError => e
      "#{e.class}: #{e.message}"
    end
    ivars = %i[@ctx @stbase @stend @ciend @ai @pc_next @run_insns @jumped @cache].to_h { |v| [v, r.instance_variable_get(v)] }
    [r.console.b, err, r.steps, r.stats, r.heap_used, r.board.events, r.board.ticks, ivars, Digest::SHA256.hexdigest(r.bytes_at(0, FpgaV2::Image::MEM_SIZE))]
  end

  def both(src, max_steps: 100_000_000, **opts)
    prog = B.compile_source(src)
    native = B.with_booted([prog], max_steps: max_steps, **opts) do |r|
      FpgaV2::Ref::Native.program(r) or raise "not native"
      STATE.(r)
    end
    cruby = B.with_booted([prog], max_steps: max_steps, **opts) do |r|
      r.extend(OnCRuby)
      raise "native" if FpgaV2::Ref::Native.program(r)

      STATE.(r)
    end
    assert_equal cruby, native
    native
  end

  # 起動の後を比べる program: 例外と巻き戻し、task の時刻と切り替え、集合の演算、整数の端
  %w[exceptions task_slice array_set integers args].each do |name|
    define_method("test_#{name}_ends_in_the_same_state") do
      skip_without_spinel!
      out, err, = both(File.read(File.join(B::ROOT, "fpga/v2/programs/#{name}.rb")))
      assert_nil err
      refute_empty out
    end
  end

  # 64bit の端の足し算、引き算、掛け算、割り算、シフト (ref.rb は桁あふれを計算の前に調べる)
  def test_integer_edges
    skip_without_spinel!
    src = <<~RUBY
      m = 0x7fffffffffffffff
      n = -m - 1
      v = [0, 1, -1, 3, -3, 3037000499, 3037000500, -3037000500, m / 2 + 1, n / 2 - 1, m, n, n + 1]
      out = []
      v.each do |x|
        v.each do |y|
          out << (x + y rescue "+") << (x - y rescue "-") << (x * y rescue "*") << (x / y rescue "/") << (x % y rescue "%") << (x < y) << (x == y)
        end
        [-64, -63, -1, 0, 1, 31, 62, 63, 64].each { |k| out << (x << k rescue "<<") << (x >> k rescue ">>") }
      end
      puts out
    RUBY
    out, err, = both(src)
    assert_nil err
    assert_equal 13 * (13 * 7 + 9 * 2), out.lines.size
  end

  def test_step_limit_stops_at_the_same_state
    skip_without_spinel!
    _, err, = both("i = 0\ni += 1 while true\n", max_steps: 21_000_000)
    assert_equal "FpgaV2::Ref::Error: step limit 21000000", err
  end

  # GC の検査つき (小さいヒープと、確保ごとの一歩)
  def test_gc_checks_end_in_the_same_state
    skip_without_spinel!
    src = "a = (1..20).map { |i| [i, \"s\#{i}\"] }\nh = a.to_h\nputs h.inspect, a.sort_by { |x| -x[0] }.first.inspect\nraise \"end\"\n"
    [{ heap_size: FpgaV2::Image::SMALL_HEAP }, { gc_stress: 64 }].each do |opts|
      _, err, _, stats = both(src, **opts)
      assert_nil err
      assert_operator stats[:gc], :>, 0
    end
  end

  # Ref の前に置く module が覆うのは run と boot だけ (道具の method が Ref の同じ名前の method を覆うと、CRuby の道だけが壊れる)
  def test_only_run_and_boot_are_wrapped
    front = FpgaV2::Ref.ancestors.take_while { |m| m != FpgaV2::Ref }
    assert_equal %i[boot run], front.flat_map { |m| m.instance_methods(false) + m.private_instance_methods(false) }.sort
  end

  # ref.rb が literal で書く値は layout.rb の値と同じ
  def test_literals_match_the_layout
    eq = 4 # mruby.h の MRB_BOP_EQ
    assert_equal (1 << eq) | (1 << (L::BOP_COUNT + eq)) | (1 << L::BOP_SYMBOL_EQ_SLOT) | L::BOP_NIL_TRUE_FALSE_EQ, FpgaV2::Ref::EQ_MASK
    assert_equal FpgaV2::At::GC_DEBT + L::WORD, FpgaV2::At::GC_DEBT_LO # gc_debt は 2 語を 1 回で読む
    assert_equal L::TT.values.max + 1, FpgaV2::Ref::GcCheck::TT_MAXDEFINE
    assert_equal FpgaV2::At::GC_GRAY_STACK + L::MRB_GRAY_STACK_SIZE * L::WORD, FpgaV2::Ref::GcCheck::GRAY_STACK_END
    conts = L.constants.grep(/\ACONT_/).select { |c| FpgaV2::Ref.allocate.trap_cont?(L.const_get(c)) }
    assert_equal %i[CONT_ADVANCE CONT_BLKSEND CONT_ENTER CONT_KWSEND CONT_SEND CONT_VALUE], conts.sort
  end
end
