# ref の stress の検査 (計画 S6 §3.6、§9.2、§9.4、Ruby コード)。意味は変えない。`Ref.new(image, gc_check: true)` の時だけ
# Ref に prepend し、ふだんの道 (w32、レジスタの書き込み、primitive) には何も足さない。
#   - 各 GC の後 (collecting が 1 から 0 に戻った時): 根から辿れる物に FREE が無い、辿れる物は heap page の枠か RED (GcEdges.walk)
#   - gray stack に積む物の tt が型の範囲の中 (gc.c add_gray_list の MRB_GC_STRESS の abort)
#   - incremental (S6-6): MARK の途中で一歩を終えた時、黒い物から白い物への辺が無い (barrier の抜け、計画 S6 §9.2 / §9.4)。
#     開いた ENV (中身が VM のスタック、E_CXT が 0 でない) は除く: スタックへの書き込みは barrier を通らず、C も final_marking_phase の
#     mark_context_stack で辿り直す
#   - 解放後の使用: GC が解放した枠の番地と同じ Integer を持つ firmware のフレームのレジスタに印を付け、MOVE と ADDI / ADD (枠の中を指す間)
#     で運び、別の値を書けば消す。印のあるレジスタが __fpga_ld* / __fpga_st* / __fpga_obj / __fpga_copy / __fpga_fill の番地の引数なら Error
# stat: gc (GC を回した数。incremental では一歩ごと)、gc_mark_steps (MARK の途中で終えた一歩)、gc_freed (解放した枠)、heap_page_free (返した heap page)、stress_alloc (stress が始まった後の枠の確保の数 E、計画 S6 §9.2)
require_relative "ref_consts"
require_relative "gc_edges"

module FpgaV2
  class Ref
    module GcCheck
      include Layout

      COLLECTING = At::GC_COLLECTING
      STATE = At::GC_STATE
      STRESS = At::GC_STRESS
      GRAY_STACK = At::GC_GRAY_STACK
      GRAY_STACK_END = At::GC_GRAY_STACK_TOP # 並びのすぐ後ろの欄
      # C: include/mruby/value.h MRB_TT_MAXDEFINE (型の列挙の次の値)
      TT_MAXDEFINE = Tt::SVAR + 1
      # 番地を取る primitive と、番地の引数の位置
      ADDR_ARGS = {
        "__fpga_ld8" => [0], "__fpga_st8" => [0], "__fpga_ld32" => [0], "__fpga_st32" => [0], "__fpga_ldv" => [0], "__fpga_stv" => [0],
        "__fpga_obj" => [0], "__fpga_copy" => [0, 1], "__fpga_fill" => [0]
      }.freeze

      # @rbs @gc_freed: Hash[Integer, bool]
      # @rbs @gc_marks: Hash[Integer, Integer]
      # @rbs @gc_checks: Integer
      # @rbs @gc_pages: Integer
      # @rbs @gc_alloc0: Integer?

      attr_reader :gc_checks

      #: () -> void
      def gc_check_init
        @gc_freed = {} # この GC で解放した枠
        @gc_marks = {} # スタックの番地 → 解放した枠の番地
        @gc_checks = 0
        @gc_pages = GcEdges.pages(self).size
        @gc_alloc0 = r32(STRESS).zero? ? nil : 0 # stress が始まった時の枠の確保の数 (起動からの stress は 0)
      end

      # native の、検査つきの class (ref_native.rb) では、付ける物はもう付いている
      #: () -> void
      def check_gc = gc_check_init

      # native の process との受け渡し (ref_state.rb)
      def dump_check(out)
        out << "gc_check #{@gc_checks} #{@gc_pages} #{@gc_alloc0.nil? ? -1 : @gc_alloc0}"
        @gc_freed.each { |o, _| out << "gc_freed #{o}" }
        @gc_marks.each { |a, o| out << "gc_mark #{a} #{o}" }
        nil
      end

      def load_check(name, v)
        case name
        when "gc_check"
          @gc_checks = v[0].to_i
          @gc_pages = v[1].to_i
          @gc_alloc0 = v[2].to_i.negative? ? nil : v[2].to_i
          @gc_freed.clear
          @gc_marks.clear
        when "gc_freed" then @gc_freed[v[0].to_i] = true
        when "gc_mark" then @gc_marks[v[0].to_i] = v[1].to_i
        else super
        end
        nil
      end

      # stress が始まってからの枠の確保の数 (E)
      #: () -> Integer
      def stress_alloc = @gc_alloc0 ? @stats[:obj_alloc_fast] + @stats[:obj_alloc_trap] - @gc_alloc0 : 0

      #: (Integer, Integer) -> void
      def w32(a, v)
        if a == COLLECTING
          was = r32(a)
          super
          gc_checked if !was.zero? && (v & 0xFFFF_FFFF).zero?
          return
        end
        if a == STRESS
          @gc_alloc0 ||= @stats[:obj_alloc_fast] + @stats[:obj_alloc_trap] unless (v & 0xFFFF_FFFF).zero?
        elsif a >= GRAY_STACK && a < GRAY_STACK_END
          tt = r32(v + H_FLAGS) & 0xFF
          raise Error, "add_gray_list: object #{v} has tt #{tt} (> MRB_TT_MAXDEFINE)" if tt > TT_MAXDEFINE
        elsif (v & 0xFF) == Tt::FREE && (r32(a) & 0xFF) != Tt::FREE && !r32(COLLECTING).zero?
          @gc_freed[a - H_FLAGS] = true
        end
        super
      end

      # 1 回の GC が終わった所: 到達の検査と、解放した枠を持つレジスタの印
      #: () -> void
      def gc_checked
        @gc_checks += 1
        @stats[:gc] += 1
        @stats[:gc_freed] += @gc_freed.size
        pages = GcEdges.pages(self).size
        @stats[:heap_page_free] += @gc_pages - pages if pages < @gc_pages
        @gc_pages = pages
        @stats[:stress_alloc] = stress_alloc
        bad = GcEdges.walk(self).bad
        raise Error, "GC check #{@gc_checks}: #{bad.first(3).join('; ')}" unless bad.empty?

        check_tricolor if r32(STATE) == MRB_GC_STATE_MARK
        mark_freed_registers unless @gc_freed.empty?
        @gc_freed.clear
      end

      # MARK の途中: 黒い物から白い物への辺が無い (開いた ENV を除く)
      #: () -> void
      def check_tricolor
        @stats[:gc_mark_steps] += 1
        givs = GcEdges.giv_map(self)
        GcEdges.pages(self).each do |pg|
          MRB_HEAP_PAGE_SIZE.times do |k|
            o = pg + HP_OBJECTS + k * SLOT
            f = r32(o + H_FLAGS)
            next unless ((f >> H_COLOR_SHIFT) & GC_COLOR_MASK) == GC_BLACK && (f & 0xFF) != Tt::FREE
            next if (f & 0xFF) == Tt::ENV && !r32(o + E_CXT).zero?

            GcEdges.children(self, o, givs).each do |c|
              cc = gc_color(c)
              next unless cc.anybits?(GC_WHITES) && cc != GC_RED

              raise Error, "GC check #{@gc_checks}: black object #{o} (tt #{f & 0xFF}) points to white #{c} (tt #{r32(c + H_FLAGS) & 0xFF}) in MARK"
            end
          end
        end
      end

      #: () -> void
      def mark_freed_registers
        ci = r32(@ctx + CTX_CIBASE)
        top = r32(@ctx + CTX_CI)
        while ci <= top
          f = Ci.new(self, ci)
          if f.fw
            r16(f.irep + I_NREGS).times do |i|
              a = f.base + i * VALUE
              next unless r32(a) == TAG_INT

              v = r64(a + 8)
              @gc_marks[a] = v if @gc_freed[v]
            end
          end
          ci += CI_SIZE
        end
      end

      # 印の枠の中を指す Integer か
      #: (Integer, Integer) -> bool
      def in_slot?(a, slot)
        r32(a) == TAG_INT && (v = r64(a + 8)) >= slot && v < slot + SLOT
      end

      # 値を書いた枠の印は消える。印を運ぶのは move と、枠の中を指す間の足し算だけ
      #: (Integer, Integer, Integer) -> void
      def put(a, tag, v)
        super
        @gc_marks.delete(a) unless @gc_marks.empty?
        nil
      end

      #: (Integer, Integer) -> void
      def move(a, b)
        m = @gc_marks.empty? ? nil : @gc_marks[reg_at(b)]
        super
        @gc_marks[reg_at(a)] = m unless m.nil?
        nil
      end

      # 引数の並べ直し (回路の ENTER) は引数とブロックの枠を書く
      #: (Integer) -> void
      def enter(aspec)
        frame = @f.addr
        super
        return if @gc_marks.empty? || @f.addr != frame

        (1..@f.argc + 1).each { |i| @gc_marks.delete(reg_at(i)) }
        nil
      end

      #: (Integer, Integer, Integer) -> void
      def addi(a, imm, op)
        m = @gc_marks.empty? ? nil : @gc_marks[reg_at(a)]
        super
        @gc_marks[reg_at(a)] = m if !m.nil? && in_slot?(reg_at(a), m)
        nil
      end

      #: (Integer, Integer) -> void
      def arith(op, a)
        m = @gc_marks.empty? ? nil : (@gc_marks[reg_at(a)] || @gc_marks[reg_at(a + 1)])
        super
        @gc_marks[reg_at(a)] = m if !m.nil? && op == Op::ADD && in_slot?(reg_at(a), m)
        nil
      end

      #: (Integer, Integer, Integer) -> void
      def prim_call(k, a, n)
        check_addr_args(k, a) unless @gc_marks.empty?
        super
      end

      #: (Integer, Integer) -> void
      def check_addr_args(k, a)
        name = Image::PRIMS[k]
        js = ADDR_ARGS[name]
        return if js.nil?

        js.each do |j|
          ra = reg_at(a + 1 + j)
          slot = @gc_marks[ra]
          next if slot.nil? || !in_slot?(ra, slot)

          raise Error, "use after free: #{name} reads or writes #{r64(ra + 8)} in the slot #{slot} the GC freed " \
                       "(firmware frame irep #{@f.irep}, pc #{@f.pc})"
        end
        nil
      end
    end
  end
end
