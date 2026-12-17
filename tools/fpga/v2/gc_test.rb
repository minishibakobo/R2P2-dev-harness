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

  def walk(ref)
    pages = []
    pg = ref.r32(L::IMG.fetch(:gc_heaps) * 4)
    until pg.zero?
      pages << pg
      pg = ref.r32(pg + L::HP_NEXT)
    end
    pages
  end

  def test_everything_reachable_is_alive
    skip_without_mrbc!
    out, ref = FpgaV2::Build.run_source(PROGRAM, max_steps: 80_000_000)
    assert_equal "6\n30\n[1, \"g\", :s, 2.5, nil]\n{x: [\"aaaaaaaaaa\"]}\n[\"tag\", {t: 1}]\nboom\n2\n[\"classivar\", 3]\n", out
    pages = walk(ref)
    slots = pages.flat_map { |pg| (0...L::MRB_HEAP_PAGE_SIZE).map { |k| pg + L::HP_OBJECTS + k * L::SLOT } }
    in_heap = slots.to_h { |s| [s, true] }
    used = slots.count { |s| (ref.r32(s + L::H_FLAGS) & 0xFF) != L::TT[:FREE] }
    seen = {}
    todo = FpgaV2::GcEdges.roots(ref)
    until todo.empty?
      o = todo.pop
      next if seen[o]

      seen[o] = true
      f = ref.r32(o + L::H_FLAGS)
      color = (f >> L::H_COLOR_SHIFT) & L::GC_COLOR_MASK
      assert in_heap[o] || color == L::GC_RED, "object #{o} is outside the heap pages and not RED (color #{color})"
      assert_operator f & 0xFF, :!=, L::TT[:FREE], "a freed object is reachable: #{o}"
      todo.concat(FpgaV2::GcEdges.children(ref, o)) unless color == L::GC_RED
    end
    live = ref.r32(L::IMG.fetch(:gc_live) * 4)
    assert_equal used, live, "gc.live is the number of non-free slots"
    leaked = used - seen.keys.count { |o| in_heap[o] }
    assert_operator leaked, :>=, 0
    warn "gc_test: #{used} slots in use, #{used - leaked} reachable, #{leaked} unreachable, #{pages.size} page(s)" if ENV["GC_TEST_VERBOSE"]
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

  def test_stress_keeps_live_objects
    skip_without_mrbc!
    out, ref = FpgaV2::Build.run_source(STRESS_PROGRAM, max_steps: 1_000_000_000, gc_stress: 1)
    assert_equal "true\ntrue\nfalse\n1{k: \"v\"}1{k: \"v\"}\nzzz\n[1, [2, \"3\"]]\n", out
    assert_operator ref.r32(L::IMG.fetch(:gc_stress) * 4), :==, 1
  end

end
