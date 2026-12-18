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
require_relative "layout"
require_relative "gc_edges"

module FpgaV2
  class Ref
    module GcCheck
      include Layout

      COLLECTING = IMG.fetch(:gc_collecting) * WORD
      STATE = IMG.fetch(:gc_state) * WORD
      STRESS = IMG.fetch(:gc_stress) * WORD
      GRAY_STACK = IMG.fetch(:gc_gray_stack) * WORD
      GRAY_STACK_END = GRAY_STACK + MRB_GRAY_STACK_SIZE * WORD
      # C: include/mruby/value.h MRB_TT_MAXDEFINE (型の列挙の次の値)
      TT_MAXDEFINE = TT.values.max + 1
      # 番地を取る primitive と、番地の引数の位置
      ADDR_ARGS = {
        "__fpga_ld8" => [0], "__fpga_st8" => [0], "__fpga_ld32" => [0], "__fpga_st32" => [0], "__fpga_ldv" => [0], "__fpga_stv" => [0],
        "__fpga_obj" => [0], "__fpga_copy" => [0, 1], "__fpga_fill" => [0]
      }.freeze

      attr_reader :gc_checks

      def gc_check_init
        @gc_freed = {} # この GC で解放した枠
        @gc_marks = {} # スタックの番地 → 解放した枠の番地
        @gc_checks = 0
        @gc_pages = GcEdges.pages(self).size
        @gc_alloc0 = r32(STRESS).zero? ? nil : 0 # stress が始まった時の枠の確保の数 (起動からの stress は 0)
      end

      # stress が始まってからの枠の確保の数 (E)
      def stress_alloc = @gc_alloc0 ? @stats[:obj_alloc_fast] + @stats[:obj_alloc_trap] - @gc_alloc0 : 0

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
        elsif (v & 0xFF) == TT[:FREE] && (r32(a) & 0xFF) != TT[:FREE] && !r32(COLLECTING).zero?
          @gc_freed[a - H_FLAGS] = true
        end
        super
      end

      # 1 回の GC が終わった所: 到達の検査と、解放した枠を持つレジスタの印
      def gc_checked
        @gc_checks += 1
        @stats[:gc] += 1
        @stats[:gc_freed] += @gc_freed.size
        pages = GcEdges.pages(self).size
        @stats[:heap_page_free] += @gc_pages - pages if pages < @gc_pages
        @gc_pages = pages
        @stats[:stress_alloc] = stress_alloc
        bad = GcEdges.walk(self)[:bad]
        raise Error, "GC check #{@gc_checks}: #{bad.first(3).join('; ')}" unless bad.empty?

        check_tricolor if r32(STATE) == MRB_GC_STATE_MARK
        mark_freed_registers unless @gc_freed.empty?
        @gc_freed.clear
      end

      # MARK の途中: 黒い物から白い物への辺が無い (開いた ENV を除く)
      def check_tricolor
        @stats[:gc_mark_steps] += 1
        givs = GcEdges.giv_map(self)
        GcEdges.pages(self).each do |pg|
          MRB_HEAP_PAGE_SIZE.times do |k|
            o = pg + HP_OBJECTS + k * SLOT
            f = r32(o + H_FLAGS)
            next unless ((f >> H_COLOR_SHIFT) & GC_COLOR_MASK) == GC_BLACK && (f & 0xFF) != TT[:FREE]
            next if (f & 0xFF) == TT[:ENV] && !r32(o + E_CXT).zero?

            GcEdges.children(self, o, givs).each do |c|
              cc = gc_color(c)
              next unless cc.anybits?(GC_WHITES) && cc != GC_RED

              raise Error, "GC check #{@gc_checks}: black object #{o} (tt #{f & 0xFF}) points to white #{c} (tt #{r32(c + H_FLAGS) & 0xFF}) in MARK"
            end
          end
        end
      end

      def mark_freed_registers
        ci = r32(@ctx + CTX_CIBASE)
        top = r32(@ctx + CTX_CI)
        while ci <= top
          f = Ci.new(self, ci)
          if f.fw
            base = @stbase + f.bp * VALUE
            r16(f.irep + I_NREGS).times do |i|
              a = base + i * VALUE
              next unless r32(a) == TAG_INT

              v = @m.get_value(:S64, a + 8)
              @gc_marks[a] = v if @gc_freed[v]
            end
          end
          ci += CI_SIZE
        end
      end

      def reg_at(i) = @stbase + (@f.bp + i) * VALUE

      # 印の枠の中を指す Integer か
      def in_slot?(a, slot)
        r32(a) == TAG_INT && (v = @m.get_value(:S64, a + 8)) >= slot && v < slot + SLOT
      end

      def setreg(i, v)
        super
        @gc_marks.delete(reg_at(i)) unless @gc_marks.empty?
      end

      def wv(a, val)
        super
        @gc_marks.delete(a) unless @gc_marks.empty?
      end

      def move(a, b)
        super
        return if @gc_marks.empty?

        m = @gc_marks[reg_at(b)]
        m ? @gc_marks[reg_at(a)] = m : @gc_marks.delete(reg_at(a))
      end

      def addi(a, b, op)
        m = @gc_marks.empty? ? nil : @gc_marks[reg_at(a)]
        r = super
        @gc_marks[reg_at(a)] = m if m && in_slot?(reg_at(a), m)
        r
      end

      def arith(name, a)
        m = @gc_marks.empty? ? nil : (@gc_marks[reg_at(a)] || @gc_marks[reg_at(a + 1)])
        r = super
        @gc_marks[reg_at(a)] = m if m && name == "ADD" && in_slot?(reg_at(a), m)
        r
      end

      def prim_call(k, a, n)
        unless @gc_marks.empty?
          name = Image::PRIMS.fetch(k)
          ADDR_ARGS[name]&.each do |j|
            ra = reg_at(a + 1 + j)
            slot = @gc_marks[ra]
            next unless slot && in_slot?(ra, slot)

            raise Error, "use after free: #{name} reads or writes #{@m.get_value(:S64, ra + 8)} in the slot #{slot} the GC freed " \
                         "(firmware frame irep #{@f.irep}, pc #{@f.pc})"
          end
        end
        super
      end
    end
  end
end
