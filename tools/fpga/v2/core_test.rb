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

  # 生成した手順 (ugen.rb) の参照の側が、今の firmware から作った物か
  def test_the_generated_reference_is_current
    assert_equal FpgaV2::Ugen.ref_source, File.read(File.expand_path("ref_gen.rb", __dir__), encoding: "UTF-8"), "rake fpga:v2:ugen"
  end

  # 引数を値と数の両方に使う、真偽と数を 1 つの変数に入れる、は断る。型の印と真偽の変数は、混ぜなければ使える
  def test_values_and_booleans_do_not_mix_with_numbers
    func = ->(params, body) { FpgaV2::Ugen::Func.new(name: "__fpga_try", node: Prism.parse("def __fpga_try(#{params})\n  #{body}\nend").value.statements.body[0]) }
    ok = func.("v, n", "hit = __fpga_tag(v) == 7 && n > 2\n  return __fpga_addr(v) if hit\n  0")
    ok.emit(FpgaV2::Ucode.new)
    assert ok.value?(:v)
    refute ok.value?(:n)
    assert_includes ok.ref_def, "def gen_try(v, v_tag, n)"
    assert_raises(FpgaV2::Ugen::Error) { func.("v", "__fpga_tag(v) == 7 ? v + 1 : 0") }
    assert_raises(FpgaV2::Ugen::Error) { func.("n", "f = n > 1\n  f = 3 if n > 5\n  f ? 1 : 0").emit(FpgaV2::Ucode.new) }
  end

  # 置き場の注釈の間違いを、黙って捨てない
  def test_a_wrong_annotation_stops
    good = "#: %a{place:microcode} (Integer a) -> Integer\n# C: src/x.c x\ndef __fpga_try(a) = a + 1\n"
    assert_equal ["Integer a", "Integer"], annotated(good).placed[:__fpga_try]
    { "misspelt place" => good.sub("microcode", "microcod"), "no def below" => good.sub("\n", "\n\n"), "no type" => good.sub(" (Integer a) -> Integer", "") }.each do |why, src|
      assert_raises(FpgaV2::Ugen::Error, why) { annotated(src) }
    end
    [good.sub("Integer a", "Integer b"), good.sub("-> Integer", "-> bool")].each do |src|
      u = annotated(src)
      f = FpgaV2::Ugen::Func.new(name: "__fpga_try", node: u.defs[:__fpga_try][0])
      assert_raises(FpgaV2::Ugen::Error, src) { u.check(f, "try.rb:2") }
    end
  end

  # 1 つの source だけを読んだ Ugen
  def annotated(src)
    u = FpgaV2::Ugen.dup
    u.instance_variable_set(:@defs, {})
    u.instance_variable_set(:@placed, {})
    u.scan_file("try.rb", Prism.parse(src))
    u
  end

  # 生成器は、同じ意味にできない物を黙って変えない
  def test_the_generator_refuses_what_it_cannot_say
    refuse = { "a, *b" => "a", "a" => "a / 3", "x" => "x * x", "y" => "[y]", "z" => "z == 1 ? nil.to_s : 2" }
    refuse.each do |params, body|
      node = Prism.parse("def __fpga_try(#{params})\n  #{body}\nend").value.statements.body[0]
      assert_raises(FpgaV2::Ugen::Error, body) { FpgaV2::Ugen::Func.new(name: "__fpga_try", node: node).emit(FpgaV2::Ucode.new) }
    end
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

  # GC の stress の間だけ通る道 (確保した所と返した所を決まったバイトで埋める)。stress の像では回路が確保を罠に回すので、命令ごとには比べられない。出力を比べる
  def test_gc_stress_keeps_live_objects
    src = "a = []\n12.times { |i| a << [i.to_s, { i => \"v\#{i}\" }] }\nputs a.size, a[-1].inspect, a[0].inspect\n"
    Dir.mktmpdir do |dir|
      r = FpgaV2::CoreSim.free_run([FpgaV2::Build.compile_source(src)], dir, max: 20_000_000, gc_stress: 16)
      assert_equal "12\n[\"11\", {11 => \"v11\"}]\n[\"0\", {0 => \"v0\"}]\n", r.console, r.how
      assert_match(/\Ahalted/, r.how)
    end
  end

  # 比べるプログラム (fpga/v2/programs) を起動の直後から。短い物は終わり (halt) まで
  def test_the_programs_run_like_the_reference
    FpgaV2::CoreSim.sim_bin
    FpgaV2::Build.booted(heap_size: FpgaV2::CoreSim::HEAP)
    files = Queue.new
    Dir[File.join(FpgaV2::CoreSim::ROOT, "fpga/v2/programs/*.rb")].sort.each { |f| files << f }
    files.close
    Dir.mktmpdir do |dir|
      Array.new(4) do
        Thread.new do
          out = []
          while (f = files.pop)
            name = File.basename(f, ".rb")
            out << [name, FpgaV2::CoreSim.check(File.read(f), File.join(dir, name), skip: 0, count: 100_000)]
          end
          out
        end
      end.flat_map(&:value).each { |name, r| assert r.ok, "#{name}: #{r.text}" }
    end
  end

  # 時刻の割り込み: Ruby の命令だけの loop が 1 tick (Board::INSNS_PER_TICK 命令) を越える。task が 2 つなら、そこで切り替わる
  def test_the_timer_interrupt_switches_tasks
    src = "t = [1, 2].map { |k| Task.new { i = 0; while i < 40_000; i += k; end; puts i } }\nt.each(&:join)\n"
    Dir.mktmpdir do |dir|
      r = FpgaV2::CoreSim.check(src, dir, skip: 0, count: 900_000)
      assert r.ok, r.text
      assert_operator r.irqs, :>=, 4
      assert_operator r.insns, :<, 900_000, "終わりまで走ること"
    end
  end

  # 部品: 乗除は Lean のテストベクトル、stack の窓は乱数の読み書き
  %w[rite_v2_int rite_v2_window].each do |name|
    define_method("test_#{name}") do
      Dir.mktmpdir do |dir|
        root = FpgaV2::CoreSim::ROOT
        o, st = Open3.capture2e("verilator", "--binary", "--timing", "-O3", "-Wno-fatal", "--Mdir", dir, "--top-module", "#{name}_tb", "-o", "tb", "#{root}/fpga/rtl/#{name}.sv", "#{root}/fpga/tb/#{name}_tb.sv")
        assert st.success?, o
        o, = Open3.capture2e("#{dir}/tb", "+VECTORS=#{root}/fpga/lean/vectors/int64.txt")
        assert_includes o, "PASS"
      end
    end
  end

  # 小さい番地への書きは、番地を 1 度だけ足すこと (a が z、imm が番地)
  def test_a_store_to_a_low_image_field_adds_the_address_once
    m = FpgaV2::Ucode.new
    m.instance_eval { u mem: :st32, **img_store(:gc_free_heaps, :t4) }
    f = m.code.last.fields
    assert_equal [0, FpgaV2::Layout::IMG.fetch(:gc_free_heaps) * FpgaV2::Layout::WORD], f.values_at(:a, :imm)
  end

  # 片付け (ushare.rb): 同じ終わりは 1 つに、来ない行は捨て、1 行でできる組は 1 行に。条件の飛びの隣と、後で読む値は残す
  def tidy(roots, &code)
    m = FpgaV2::Ucode.new
    m.instance_eval(&code)
    FpgaV2::Ushare.new(m).run(roots)
    m
  end

  def test_tidying_merges_equal_ends_and_drops_dead_rows
    m = tidy(%i[a b]) do
      label :a
      u dst: :w, a: :base
      u dst: :n, a: :opa
      u done: true
      label :b
      u dst: :w, a: :ci
      u dst: :n, a: :opa
      u done: true
      label :never
      u dst: :sym, a: :opa, done: true
    end
    assert_equal 4, m.code.size # a の 3 行と、b の 1 行目 (そこから飛ぶ)
    assert_equal m.labels[:a] + 1, m.code[m.labels[:b]].fields[:target]
    refute m.labels.key?(:never)
  end

  def test_tidying_keeps_the_row_after_a_condition
    m = tidy(%i[a b]) do
      label :a
      u a: :w, jmp: %i[nz b]
      u done: true
      label :b
      u a: :n, jmp: %i[nz a]
      u done: true
    end
    assert_equal 4, m.code.size # 落ちて来る先は隣に要るので、同じ done でも 2 つ
  end

  def test_tidying_folds_an_address_only_when_nobody_reads_it_later
    twice = ->(again) do
      tidy(%i[a]) do
        label :a
        u dst: :t0, a: :w, imm: 36
        u mem: :ld32, a: :t0, imm: 4
        u dst: :n, a: :mem
        u dst: :sym, a: again ? :t0 : :opa, done: true
      end
    end
    m = twice.(false)
    assert_equal [3, 40], [m.code.size, m.code[0].fields[:imm]]
    assert_equal 4, twice.(true).code.size
  end

  def test_tidying_folds_a_test_into_the_row_that_makes_the_value
    m = tidy(%i[a]) do
      label :a
      u dst: :t0, a: :mem
      u a: :t0, jmp: %i[z a]
      u dst: :n, a: :t0, done: true
    end
    assert_equal [2, FpgaV2::Ucode::CONDS.index(:z)], [m.code.size, m.code[0].fields[:cond]]
  end

  # マイクロ命令: 飛び先が全部あり、記憶に収まり、名前の無い命令は罠へ行く
  def test_microcode_assembles
    m = FpgaV2::CoreSim.ucode
    assert_operator m.words.size, :<=, FpgaV2::Ucode::DEPTH
    assert_equal FpgaV2::Ref::INLINE_DEFS, FpgaV2::Image::HW_SYMS.drop(FpgaV2::Image::HW_SYMS.index("method_missing") + 1)
    names = FpgaV2::Ops::NAMES
    assert_equal m.labels.fetch(:op_missing_restore), m.dispatch[names.index("STRING")]
    assert_equal m.labels.fetch(:op_missing), m.dispatch[names.index("GETGV")]
    assert_equal m.labels.fetch(:MOVE), m.dispatch[names.index("MOVE")]
  end
end
