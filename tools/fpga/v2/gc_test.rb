require "minitest/autorun"
require_relative "../test_helper"
require_relative "build"
require_relative "gc_edges"

# GC の独立の到達の検査 (計画 S6 §9.4)。参照 v2 の上の firmware (gc.rb) が走った後の記憶を、gc_edges.rb (gc.c の根と辺を独立に書いた表) で辿る。
#   必須: 辿れる物に FREE が無い、辿れる物は heap page の枠か RED (像の中の firmware の Proc) のどちらか
#   差だけ出す: 使っている枠 - 辿れる物 (最後の GC の後に作った物と arena から辿れる物の漏れ。数を出すだけで fail にしない)
class FpgaV2GcTest < Minitest::Test
  L = FpgaV2::Layout

  # 各型の物と、GC.start をまたぐ参照 (定数、グローバル、ローカル、iv、クラスの iv、閉じた env、iv の無い型の側の表) を作り、最後に GC.start
  PROGRAM = <<~RUBY
    class Box
      attr_accessor :a, :b
    end
    class StrSub < String
      attr_accessor :tag
    end
    Keep = []
    $g = [1, "g", :s, 2.5, nil]
    h = {}
    30.times { |i| h["k\#{i}"] = [i, i.to_s] }
    r = (1..10)
    counter = 0
    pr = Proc.new { counter += 1 }
    pr.call
    pr.call
    bx = Box.new
    bx.a = "a" * 10
    bx.b = { x: [bx.a] }
    Keep << bx << h << r << pr
    ss = StrSub.new("sub")
    ss.tag = ["tag", {t: 1}]
    Keep << ss
    e = (raise "boom" rescue $!)
    Keep << e
    garbage = nil
    200.times { |i| garbage = [i.to_s, { i => i.to_s }, "x" * 40] }
    GC.start
    300.times { |i| garbage = [i.to_s * 3, { i => [i] }] }
    class Box; def self.cv; @cv ||= []; end; end
    Box.cv << "classivar" << 3
    GC.start
    puts Keep.size, h.size, $g.inspect, bx.b.inspect, ss.tag.inspect, e.message, counter, Box.cv.inspect
    GC.start
  RUBY

  def test_everything_reachable_is_alive
    skip_without_mrbc!
    out, ref = FpgaV2::Build.run_source(PROGRAM, max_steps: 80_000_000)
    assert_equal "6\n30\n[1, \"g\", :s, 2.5, nil]\n{x: [\"aaaaaaaaaa\"]}\n[\"tag\", {t: 1}]\nboom\n2\n[\"classivar\", 3]\n", out
    w = FpgaV2::GcEdges.walk(ref)
    assert_equal [], w[:bad]
    used = w[:slots].count { |s| (ref.r32(s + L::H_FLAGS) & 0xFF) != L::TT[:FREE] }
    live = ref.r32(L::IMG.fetch(:gc_live) * 4)
    assert_equal used, live, "gc.live is the number of non-free slots"
    leaked = used - w[:seen].keys.count { |o| w[:in_heap][o] }
    assert_operator leaked, :>=, 0
    warn "gc_test: #{used} slots in use, #{used - leaked} reachable, #{leaked} unreachable, #{w[:slots].size / L::MRB_HEAP_PAGE_SIZE} page(s)" if ENV["GC_TEST_VERBOSE"]
    assert_operator ref.r32(L::IMG.fetch(:gc_heaps) * 4), :>, 0
  end

  # stress 1 (確保ごとに full GC、D87): 罠の途中 (キーワードとブロックの send、rescue) と、heap を辿る道 (継承されたクラスと module の ==
  # が mrb_gc_each_live_object を呼ぶ) で、生きている物が消えない
  STRESS_PROGRAM = <<~RUBY
    class A; end
    class B < A; end
    class A
      def ==(o) = o == :a
    end
    module Q
      def ==(o) = o == :q
    end
    class C; include Q; end
    def kw(a, b: [a], &blk) = blk.call(a.to_s + b.inspect)
    s = kw(1, b: { k: "v" }) { |x| x * 2 }
    e = begin; raise ArgumentError, "z" * 3; rescue => ex; ex; end
    puts B.new == :a, C.new == :q, C.new == :a, s, e.message, [1, [2, "3"]].inspect
  RUBY

  # 起動の後は region の枠が空いていて、負債の来るごとに minor GC が走り (gc_full は 0 のまま)、ごみは返り、古い page は印が付く
  def test_minor_gc_runs_without_a_major
    skip_without_mrbc!
    src = "a = nil\ni = 0\nwhile i < 6000\n  a = [i, i]\n  i += 1\nend\nputs a[0]"
    fulls = []
    spy = Module.new do
      define_method(:w32) do |a, v|
        fulls << r32(FpgaV2::At::GC_FULL) if a == FpgaV2::At::GC_STATE && v.zero? && !r32(a).zero?
        super(a, v)
      end
    end
    out, fulls, used, old, pages = FpgaV2::Build.with_booted([FpgaV2::Build.compile_source(src)], max_steps: 80_000_000) do |ref|
      ref.extend(spy)
      text = ref.run # 子の process の中なので、数えた物は値で返す
      old = 0
      pages = 0
      page = ref.r32(L::IMG.fetch(:gc_heaps) * 4)
      until page.zero?
        pages += 1
        old += 1 unless (ref.r32(page + L::HP_FLAGS) & L::HP_OLD).zero?
        page = ref.r32(page + L::HP_NEXT)
      end
      [text, fulls, ref.r32(L::IMG.fetch(:gc_live) * 4), old, pages]
    end
    assert_equal "5999\n", out
    assert_operator fulls.size, :>=, 4
    assert_equal [0], fulls.uniq, "every cycle is a minor one"
    assert_operator used, :<, 3200
    assert_operator old, :>, 0
    assert_operator pages, :>=, 16
  end

  def test_stress_keeps_live_objects
    skip_without_mrbc!
    out, ref = FpgaV2::Build.run_source(STRESS_PROGRAM, max_steps: 1_000_000_000, gc_stress: 1)
    assert_equal "true\ntrue\nfalse\n1{k: \"v\"}1{k: \"v\"}\nzzz\n[1, [2, \"3\"]]\n", out
    assert_operator ref.r32(L::IMG.fetch(:gc_stress) * 4), :==, 1
  end

  # incremental の stress (確保ごとに 1 step、step_limit 16、S6-6): 黒い物 (印を付け終えた) へ後から書く所 (iv、attr、配列の push と []=、
  # Hash、外の変数 (SETUPVAR)、Exception の dup) の barrier。ref の検査が MARK の一歩ごとに黒→白の辺が無いことを確かめる
  INCREMENTAL_PROGRAM = <<~RUBY
    class Q; attr_accessor :v; end
    q = Q.new
    keep = [q]
    h = {}
    c = []
    30.times do |i|
      q.v = [i, "s\#{i}"]
      keep << "k\#{i}"
      keep[0] = q
      h["h\#{i}"] = [i.to_s]
      c = c + ["c\#{i}"]
    end
    up = nil
    Proc.new { 20.times { |i| up = "up\#{i}" } }.call
    e = (raise ArgumentError, "z" * 2 rescue $!)
    puts q.v.inspect, keep.size, h["h29"].inspect, c.size, up, e.dup.message, e.clone.message
  RUBY

  def test_incremental_stress_keeps_live_objects
    skip_without_mrbc!
    out, ref = FpgaV2::Build.run_source(INCREMENTAL_PROGRAM, max_steps: 1_000_000_000, gc_stress: 1, gc_stress_incremental: true)
    assert_equal "[29, \"s29\"]\n31\n[\"29\"]\n30\nup19\nzz\nzz\n", out
    assert_operator ref.stats[:gc_mark_steps], :>, 100
  end

  # task の印 (mruby-task の mrb_task_mark_all、計画 S7-6a): sleep で待つ main の task の stack と ci は、scheduler が root の context で
  # 回す incremental GC の一歩 (task_run_body の mrb_incremental_gc) でも印が付き、起きた task の局所変数の物が生きている。
  # 走り終えた後、gc_edges の task の根 (task_roots) から辿れる物に FREE が無い
  TASK_PROGRAM = <<~RUBY
    keep = ["k" * 3, { a: [1, "b"] }]
    8.times do |i|
      tmp = "t\#{i}" * 2
      sleep_ms 4
      keep << tmp
      x = [i.to_s] * 3
    end
    puts keep.inspect
  RUBY

  def test_parked_task_is_marked
    skip_without_mrbc!
    out, ref = FpgaV2::Build.run_source(TASK_PROGRAM, max_steps: 1_000_000_000, gc_stress: 1, gc_stress_incremental: true)
    assert_equal "[\"kkk\", {a: [1, \"b\"]}, \"t0t0\", \"t1t1\", \"t2t2\", \"t3t3\", \"t4t4\", \"t5t5\", \"t6t6\", \"t7t7\"]\n", out
    assert_operator ref.stats[:task_switch], :>=, 8
    t = ref.r32(L::IMG.fetch(:task_q_dormant) * 4)
    refute_equal 0, t
    roots = FpgaV2::GcEdges.task_roots(ref)
    assert_includes roots, ref.r32(ref.r32(t + L::TK_C + L::CTX_CIBASE) + L::CI_PROC) # task の ci の proc
    assert_equal [], FpgaV2::GcEdges.walk(ref)[:bad]
  end
end
