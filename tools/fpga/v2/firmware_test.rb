require_relative "../test_helper"
require "prism"
require_relative "build"

# firmware (fpga/firmware/*.rb) の決まりを確かめる
class FpgaV2FirmwareTest < Minitest::Test
  L = FpgaV2::Layout

  def value_of(name)
    case name
    when /\AIMG_(\w+)\z/ then L::IMG.fetch(Regexp.last_match(1).to_sym)
    when /\ATT_(\w+)\z/ then L::TT.fetch(Regexp.last_match(1).to_sym)
    else L.const_get(name)
    end
  end

  # 数の横の `# L:名前` は、その行に layout の値の数がある
  def test_layout_annotations_match_layout
    n = 0
    [*FpgaV2::Build.firmware_sources, FpgaV2::Build::HELPERS].each do |f|
      File.readlines(f).each_with_index do |line, i|
        code, comment = line.split("#", 2)
        next unless comment
        comment.scan(/L:(\w+)/).flatten.each do |name|
          v = value_of(name)
          nums = (code + comment).scan(/\b\d+\b/).map(&:to_i)
          assert_includes nums, v, "#{File.basename(f)}:#{i + 1}: L:#{name} = #{v}"
          n += 1
        end
      end
    end
    assert_operator n, :>, 30
  end

  # 像の見出しの語を番号で読み書きする所 (__fpga_image(N)、__fpga_ld32(N * 4) など) の N
  class ImageWords < Prism::Visitor
    MEM = %i[__fpga_ld8 __fpga_ld32 __fpga_ldv __fpga_st8 __fpga_st32 __fpga_stv].freeze
    attr_reader :words # [[行, N]]

    def initialize = (super; @words = [])

    def visit_call_node(node)
      a = node.arguments&.arguments&.first
      if node.name == :__fpga_image && a.is_a?(Prism::IntegerNode)
        @words << [a.location.start_line, a.value]
      elsif MEM.include?(node.name) && a.is_a?(Prism::CallNode) && a.name == :* && a.receiver.is_a?(Prism::IntegerNode)
        by = a.arguments.arguments.first
        @words << [a.location.start_line, a.receiver.value] if by.is_a?(Prism::IntegerNode) && by.value == 4
      end
      super
    end
  end

  # 行に L:IMG_<欄> があれば、その行の N はどれもその欄の中。同じ行の 1 つだけが合っていて、もう 1 つが古い番号のままなのを見つける
  # (bop_redefined を古い番号で読み、整数の比較が全部メソッドの呼び出しになっていた、2026-12-23)
  def test_every_image_word_on_a_labelled_line_is_the_labelled_field
    sizes = FpgaV2::Layout::IMG_FIELDS.to_h
    bad = [*FpgaV2::Build.firmware_sources, FpgaV2::Build::HELPERS].flat_map do |f|
      src = File.read(f, encoding: "UTF-8")
      lines = src.lines
      v = ImageWords.new
      Prism.parse(src).value.accept(v)
      v.words.filter_map do |ln, n|
        fields = lines[ln - 1].scan(/L:IMG_(\w+)/).flatten.map(&:to_sym)
        next if n.zero? || fields.empty? || fields.any? { |x| (FpgaV2::Layout::IMG.fetch(x)...FpgaV2::Layout::IMG.fetch(x) + sizes.fetch(x)).cover?(n) }

        "#{File.basename(f)}:#{ln}: #{n} is not #{fields.join(' or ')}"
      end
    end
    assert_empty bad
  end

  # 写し元の注釈 (計画 S2-4): firmware の全 def と layout.rb の全定数に `# C:`、写し元の名前がその file にある
  def test_every_def_and_layout_field_names_its_c_source
    skip_without_vendor!
    require_relative "annotations"
    assert_equal [], FpgaV2::Annotations.check
    assert_equal [], FpgaV2::Annotations.check_layout
  end

  # SEND 先 (計画 S2-4): firmware の def が送るのは、写し元の C の関数が動的に呼ぶもの (棚卸しの dyn) と __fpga_ だけ
  def test_sends_only_what_the_c_source_dispatches
    skip_without_mrbc!
    require_relative "annotations"
    assert_equal [], FpgaV2::Annotations.check_sends
  end

  # 計画 S6 §3.4 / §3.5: firmware は Proc を作らない (firmware のフレームは irep の番地で判る)、GC の本体は確保しない
  def test_no_proc_making_and_no_allocation_inside_the_gc
    skip_without_mrbc!
    require_relative "annotations"
    assert_equal [], FpgaV2::Annotations.check_alloc_ops
  end

  # 自分へ戻る helper は、一段ごとに context の余りを戻す (D140)。戻さないのは、深さが入力によらない物だけ
  BOUNDED_RECURSION = {
    __fpga_gc_mark: "印を付けた物のクラスへ 1 段",
    __fpga_raise: "GC と例外の道。確保に失敗した時の例外は用意済みの物を投げて、戻らない",
    __fpga_mt_grow: "広げた表へ入れ直すのは 1 回",
    __fpga_ht_set_as_ar: "ht から ar へ 1 段",
    __fpga_singleton_class_clone: "特異クラスの段の数",
    __fpga_obj_dup: "クラスの写しは特異クラスへ 1 段",
    __fpga_ary_set_put: "作り直した表へ入れ直すのは 1 回"
  }.freeze

  def test_recursive_helpers_restore_the_stack_reserve
    calls = Hash.new { |h, k| h[k] = [] }
    walk = lambda do |n, d|
      d = n.name if n.is_a?(Prism::DefNode)
      calls[d] << n.name if d && n.is_a?(Prism::CallNode)
      n.compact_child_nodes.each { |c| walk.(c, d) }
    end
    Dir[File.join(FpgaV2::Build::ROOT, "fpga/firmware/*.rb")].each { |f| walk.(Prism.parse_file(f).value, nil) }
    graph = calls.select { |k, v| k.start_with?("__fpga_") && !v.include?(:__fpga_stack_reserve) }.transform_values(&:uniq)
    reach = graph.to_h do |k, v|
      seen = {}
      todo = v.dup
      while (n = todo.pop)
        todo.concat(graph[n]) if graph.key?(n) && !seen[n] && (seen[n] = true)
      end
      [k, seen]
    end
    loops = graph.keys.select { |k| reach[k][k] }.group_by { |k| reach[k].keys.select { |n| reach[n][k] }.sort }.keys
    assert_empty loops.reject { |c| c.any? { |n| BOUNDED_RECURSION.key?(n) } }
    assert_empty BOUNDED_RECURSION.keys - loops.flatten
  end

  # 計画 S6 §3.5: GC の関所の表 (C の関数が辿って使う GC の API を firmware も使うか) は、commit したものが今の firmware と C から作ったものと同じ
  def test_gc_calls_table_is_current
    skip_without_mrbc!
    require_relative "annotations"
    assert_equal File.read(FpgaV2::Annotations::GC_CALLS), FpgaV2::Annotations.gc_calls_tsv, "rake fpga:v2:inventory で作り直す"
  end

  # 引数の数 (計画 S5): C のメソッドの写しの def は C の aspec と同じ範囲を受ける (mruby は呼ぶ前に調べる)
  def test_defs_take_the_c_aspec
    require_relative "annotations"
    assert_equal [], FpgaV2::Annotations.check_aspec
  end

  # 参照 v2 の命令は、名前がそのまま vm.c の CASE (OP_<名前>) で、命令の表 (ops.tsv) にある
  def test_ref_opcodes_are_vm_c_cases
    ops = File.readlines(File.join(FpgaV2::Build::ROOT, "fpga", "v2", "inventory", "ops.tsv"), chomp: true)
              .reject { |l| l.start_with?("#") }.map { |l| l.split("\t").first }
    handled = File.read(File.join(__dir__, "ref.rb")).scan(/when ((?:Op::[A-Z0-9_]+(?:, )?)+)/).flatten
                  .flat_map { |w| w.scan(/Op::([A-Z0-9_]+)/).flatten }.uniq
    refute_empty handled
    assert_equal [], handled - ops
  end

  # 探索の外れの罠は、中で命令と __fpga_* だけを使う (自分がまた外れて罠に入らない、設計 §14)
  def test_lookup_trap_calls_only_privileged_primitives
    skip_without_mrbc!
    img = FpgaV2::Image.new(firmware: FpgaV2::Build.firmware)
    img.build
    obj = img.classes.fetch("Object")
    pr = img.mt_get(img.r32(obj + L::C_ROM), img.syms.fetch("__fpga_trap_lookup"))
    ir = img.r32(pr + L::P_BODY)
    sends = []
    img.each_insn(ir) do |i|
      sends << img.sym_name(img.irep_sym(ir, i.b)) if i.name.match?(/\AS?SEND/)
      refute_includes %w[GETIDX GETIDX0 SETIDX STRING ARRAY], i.name, "#{i.name} sends or traps"
    end
    refute_empty sends
    sends.each { |s| assert_includes FpgaV2::Image::PRIMS, s, "__fpga_trap_lookup sends #{s}" } # 回路の primitive だけ (firmware の helper も __fpga_ で始まる)
  end

  # require の gem の表 (D106): firmware の __fpga_prebuilt_gems は build の gem (Build.prebuilt_gems) と同じ並び
  def test_prebuilt_gems_match_the_build
    src = File.read(File.join(FpgaV2::Build::FIRMWARE_DIR, "require.rb"), encoding: "UTF-8")
    list = src[/def __fpga_prebuilt_gems\n\s*(\[.*?\])\n\s*end/m, 1] or flunk "no __fpga_prebuilt_gems"
    assert_equal FpgaV2::Build.prebuilt_gems, list.scan(/"([^"]+)"/).flatten
  end
end
