require "minitest/autorun"
require "open3"
require_relative "build"

# v2 の参照 + firmware で fpga/v2/programs/*.rb を走らせ、host の PicoRuby と出力が同じかを見る (正しさの関所、計画 V2)
class FpgaV2RefTest < Minitest::Test
  parallelize_me! # Build.with_booted が fork した子の計算は thread で並ぶ

  PROGRAMS = Dir[File.join(FpgaV2::Build::ROOT, "fpga/v2/programs/*.rb")].sort

  def setup
    skip "host の picoruby が無い (rake fpga:picoruby)" unless File.executable?(FpgaConverter.default_picoruby)
  end

  PROGRAMS.each do |path|
    name = File.basename(path, ".rb")
    define_method("test_#{name}_matches_host") do
      host, st = Open3.capture2(FpgaConverter.default_picoruby, path)
      assert st.success?, "host failed on #{name}"
      out, stats = output_and_stats(File.read(path))
      assert_equal host.b, out, "#{name}: v2 reference output differs from host PicoRuby"
      assert_operator stats[:trap], :>, 0 # 探索の外れは firmware の罠で解く
      assert_operator stats[:mcache_hit], :>, 0
    end
  end

  def output_and_stats(src, max_steps: 100_000_000) = FpgaV2::Build.with_booted([FpgaV2::Build.compile_source(src)], max_steps: max_steps) { |r| [r.run, r.stats] }

  # 起動を 1 回で済ませる道 (Build.with_booted) は、起動から通して走らせたのと、出力・命令・罠・ヒープ・記憶の中身まで同じ
  def test_booted_run_is_the_same_as_a_run_from_the_boot
    progs = ["$x = [1, \"two\"]\n", "class A\n  def f = $x.map { |x| x.to_s * 2 }\nend\nputs A.new.f.inspect\nraise \"end\"\n"]
              .map { |src| FpgaV2::Build.compile_source(src) }
    state = lambda do |r|
      out = r.run
      [out, r.steps, r.stats.to_a.sort, r.heap_used, r.bytes_at(0, FpgaV2::Image::MEM_SIZE).hash]
    end
    whole = state.(FpgaV2::Ref.new(FpgaV2::Build.image(progs)))
    2.times { assert_equal whole, FpgaV2::Build.with_booted(progs, max_steps: 100_000_000, &state) } # 親の参照は起動の直後のまま
    assert_includes whole[0], "[\"11\", \"twotwo\"]"
  end

  # 機械の状態は記憶の中 (計画 S2b): ref の CRuby 側の変数は、回路のレジスタ・cache・定数の番地の一覧 (Ref::CRUBY_STATE) だけ。
  # フレームは記憶の mrb_callinfo で、Ci は番地と、フレームの間変わらない欄の cache だけを持つ
  def test_machine_state_lives_in_memory
    out, ref = FpgaV2::Build.run_source("class A\n  def f(x)\n    x + 1\n  end\nend\nputs A.new.f(1)\n")
    assert_equal "2\n", out
    assert_equal [], ref.instance_variables - FpgaV2::Ref::CRUBY_STATE
    ci = ref.instance_variable_get(:@f)
    assert_equal [], ci.instance_variables - %i[@r @addr @proc @irep @base @iseq @ilen @fw] # @iseq、@ilen、@fw (像の中か) は irep から決まる
    # ctx->ci は今のフレームの番地
    ctx = ref.r32(FpgaV2::Layout::IMG[:c] * 4)
    assert_equal ci.addr, ref.r32(ctx + FpgaV2::Layout::CTX_CI)
  end

  # 計画 S6-2: 空の配列は中身の番地 0、容量 0 (ary_new_capa(0) は malloc しない)。そこから伸ばす (ary_expand_capa の realloc(0, ..))、
  # 長さ 0 の写し (__fpga_copy の番地 0)、空同士の足し算と concat と splat が壊れない
  def test_empty_arrays_have_no_buffer
    src = "a = []\nb = [] + []\nc = []\nc.concat([])\nd = [*[]]\ne = []\ne << 1\ne.push(2, 3)\nf = [].dup\n" \
          "g = []\ng.unshift(4)\nputs a.size, b.size, c.size, d.size, e.inspect, f.size, g.inspect\n"
    out, stats = output_and_stats(src)
    assert_equal "0\n0\n0\n0\n[1, 2, 3]\n0\n[4]\n", out
    assert_operator stats[:array_alloc] + stats[:op_ARRAY], :>, 0 # 空の配列は回路 (速い道) か firmware の ary_new_capa(0) が作る
  end

  def test_bigint_literal_loads_and_raises_on_use
    src = "p 1\nbegin\n  x = 4722366482869645213696\nrescue RangeError => e\n  p e.message\nend\n"
    out = FpgaV2::Build.output(src)
    assert_equal "1\n\"integer overflow\"\n", out
  end

  def test_splat_passes_more_than_255_arguments
    src = "def f(*a, **k)\n  [a.size, k.size]\nend\nx = []\ni = 0\nwhile i < 300\n  x << i\n  i += 1\nend\n" \
          "puts f(*x).inspect, f(*x, z: 1).inspect, [].push(*x).size, x.values_at(*x).last\n"
    out = FpgaV2::Build.output(src, max_steps: 50_000_000)
    assert_equal "[300, 0]\n[300, 1]\n300\n299\n", out
  end

  # 計画 S6-3 の R2: 命令の restore は ops.tsv の「restore の時点」の case の列から (手で表を書かない)
  def test_restore_ops_come_from_the_case_column
    r = FpgaV2::Ref::RESTORE_OPS
    %w[ARRAY ARRAY2 ARYCAT STRING HASH LAMBDA BLOCK METHOD CLASS DEF ARGARY].each { |op| assert r[op], op }
    %w[SEND SSEND ADD RETURN BREAK CALL RAISEIF GETIDX ADDILV MOVE].each { |op| refute r[op], op }
  end

  # 計画 S6-3: firmware (C の関数) から Ruby を呼んで作った物が戻っても、像の外の命令の切れ目で arena_idx >= ai (ref が毎回確かめる)。
  # 活性化 (CINFO_SKIP) を 1 つ以上通り、arena は戻る (上限が伸び続けない)
  def test_arena_is_restored_around_activations
    src = "a = [3, 1, 2]\n40.times { a = a.sort { |x, y| y <=> x }.map { |x| x.to_s }.map { |x| x.to_i } }\n" \
          "puts a.inspect, [[1, :a], [2, :b]].assoc(2).inspect, \"a b\".split.inspect\n"
    out, stats = output_and_stats(src, max_steps: 50_000_000) # 30.59M 命令 (2026-12-21、boot の 16.62M を含む)
    assert_equal "[3, 2, 1]\n[2, :b]\n[\"a\", \"b\"]\n", out
    assert_operator stats[:arena_max], :<, 100 # 40 回の繰り返しで伸びない (1 回ごとに 3 つ以上の物を作る)
  end

  # 実行時の定義: 後の def は、実行した時から効く (v1 は後の def が最初から勝っていた)
  def test_redefinition_takes_effect_when_executed
    out = FpgaV2::Build.output("def f\n  1\nend\nputs f\ndef f\n  2\nend\nputs f\n")
    assert_equal "1\n2\n", out
  end
  # 計画 S7-6a: プログラムは main の task の context で走る (picoruby-bin-picoruby の mrc_create_task と mrb_task_run)。sleep は task を
  # WAITING にし、C の関数の戻りで回路が __fpga_vm_exec を呼んだ scheduler の firmware のフレーム (root の context) へ戻る。起きたら
  # scheduler がまた __fpga_vm_exec で task の ci から続ける (2 つの context の往復)。終わった task は dormant で、context は STOPPED
  def test_program_runs_as_a_task_and_round_trips_through_the_scheduler
    l = FpgaV2::Layout
    src = "a = [1, \"two\"]\nputs a.inspect\nsleep_ms 8\nputs a.size\nsleep_ms 4\nputs :done\n"
    host, = Open3.capture2(FpgaConverter.default_picoruby, "-e", src)
    out, ref = FpgaV2::Build.run_source(src)
    assert_equal host.b, out
    assert_equal 3, ref.stats[:vm_exec] # 最初と、2 回の sleep の後
    assert_equal 2, ref.stats[:task_switch]
    img = ->(k) { ref.r32(l::IMG.fetch(k) * 4) }
    assert_equal img.(:root_c), img.(:c) # execute_task が mrb->c を戻した
    t = img.(:task_q_dormant)
    refute_equal 0, t
    assert_equal l::TASK_STATUS_DORMANT, ref.r8(t + l::TK_STATUS)
    assert_equal l::TASK_STOPPED, ref.r32(t + l::TK_C + l::CTX_STATUS)
    assert_equal 0, img.(:task_q_ready) + img.(:task_q_waiting)
    stbase = ref.r32(t + l::TK_C + l::CTX_STBASE)
    # 止まった task は STACK_RESERVE と CI_RESERVE を返し、C と同じ大きさに戻る (D140)
    assert_equal l::TASK_STACK_INIT_SIZE * l::VALUE, ref.r32(t + l::TK_C + l::CTX_STEND) - stbase
    assert_equal l::TASK_CI_INIT_SIZE * l::CI_SIZE, ref.r32(t + l::TK_C + l::CTX_CIEND) - ref.r32(t + l::TK_C + l::CTX_CIBASE)
    assert_operator stbase, :>=, img.(:heap_start) # task の stack はヒープ (root の stack は像の固定の領域)
  end

  # まだ走る task (ここでは suspend した task) の context は、割り込みの余り STACK_RESERVE と CI_RESERVE を持つ (D140)
  def test_suspended_task_keeps_the_stack_reserve
    l = FpgaV2::Layout
    src = "t = Task.new { sleep_ms 4; puts :never }\nsleep_ms 1\nt.suspend\nputs :done\n"
    # suspend した task が残ると scheduler は待ち続けるので、puts の後の所で命令数を区切って止め、その時の像を見る
    out, t, stack, ci = FpgaV2::Build.with_booted([FpgaV2::Build.compile_source(src)], max_steps: 25_000_000) do |ref|
      assert_raises(FpgaV2::Ref::Error) { ref.run }
      t = ref.r32(l::IMG.fetch(:task_q_suspended) * 4)
      c = t + l::TK_C
      [ref.console, t, ref.r32(c + l::CTX_STEND) - ref.r32(c + l::CTX_STBASE), ref.r32(c + l::CTX_CIEND) - ref.r32(c + l::CTX_CIBASE)]
    end
    assert_equal "done\n", out
    refute_equal 0, t
    assert_operator stack, :>=, (l::TASK_STACK_INIT_SIZE + l::STACK_RESERVE) * l::VALUE
    assert_operator ci, :>=, (l::TASK_CI_INIT_SIZE + l::CI_RESERVE) * l::CI_SIZE
  end

  # 捕まらない例外は task の結果になり (vm.c の L_RAISE の cibase、exception_as_result)、scheduler の後に main が出す (picoruby.c の
  # mrb_task_value)。backtrace は task の context のフレームだけ (host と同じ)
  def test_uncaught_exception_becomes_the_task_result
    src = "def f(x)\n  raise ArgumentError, \"bad\" if x == 0\n  f(x - 1)\nend\nputs 1\nsleep_ms 4\nf(2)\nputs 2\n"
    Dir.mktmpdir do |dir|
      rb = File.join(dir, "prog.rb")
      File.write(rb, src)
      host, = Open3.capture2e(FpgaConverter.default_picoruby, rb)
      ref = FpgaV2::Ref.new(FpgaV2::Build.image([FpgaV2::Build.compile([rb])]))
      assert_equal host.b, ref.run
    end
  end

  # 切り替えの所 (vm.c の RETURN_IF_TASK_STOPPED): 飛ぶ jump、method の入口、block の入口 (OP_CALL)、C の関数の戻り。
  # 各所で 1 回ずつ switching を立てると、task は scheduler へ戻り、次の slice で同じ所から続く (出力は変わらない)。
  # C の関数 (firmware の Array#each) から呼んだ block の中は C の関数の中なので切り替えない (mrb_task_across_c_boundary)
  def test_switch_points
    src = "def m(x) = x + 1\ni = 0\ni = m(i) while i < 3\npr = Proc.new { |v| v * 2 }\nputs pr.call(i)\nputs \"abc\".length\n" \
          "[5].each { |v| puts v }\nputs :end\n"
    host, = Open3.capture2(FpgaConverter.default_picoruby, "-e", src)
    hook = Module.new do
      attr_reader :forced
      def task_check
        site = caller_locations(1, 1)[0].label.sub(/\A.*[#.]/, "")
        @forced ||= {}
        unless @forced.key?(site) || @ctx == r32(FpgaV2::Layout::IMG[:root_c] * 4)
          before = @stats[:task_switch]
          w32(FpgaV2::Layout::IMG[:task_switching] * 4, 1)
          super
          @forced[site] = @stats[:task_switch] > before
          return
        end
        super
      end
    end
    ref = FpgaV2::Ref.new(FpgaV2::Build.image([FpgaV2::Build.compile_source(src)]))
    ref.singleton_class.prepend(hook)
    assert_equal host.b, ref.run
    assert_equal({ "exec" => true, "call_proc" => true, "vm_call_proc" => true, "ret" => true }, ref.forced.slice("exec", "call_proc", "vm_call_proc", "ret"))
    assert_operator ref.stats[:task_switch], :>=, 4
  end

  # C の関数の中 (firmware のフレームから呼んだ block) では切り替えない: 切り替えの所で switching が立っていても続ける
  def test_no_switch_across_a_c_function
    src = "[1, 2].each { |v| x = 0; x += 1 while x < 2; puts v }\n"
    hook = Module.new do
      def task_check
        w32(FpgaV2::Layout::IMG[:task_switching] * 4, 1) if across_c_boundary? && @ctx != r32(FpgaV2::Layout::IMG[:root_c] * 4)
        super
      end
    end
    ref = FpgaV2::Ref.new(FpgaV2::Build.image([FpgaV2::Build.compile_source(src)]))
    ref.singleton_class.prepend(hook)
    assert_equal "1\n2\n", ref.run
    assert_equal 0, ref.stats[:task_switch]
  end
end
