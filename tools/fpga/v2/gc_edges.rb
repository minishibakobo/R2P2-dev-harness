# GC の根と辺の表 (計画 S6 §9.4、Ruby コード)。firmware の gc.rb (mruby ソースコード) の写しを使わず、gc.c の `root_scan_phase` と
# `gc_mark_children` を layout.rb の欄から独立に書き直した物。gc_test (ref が走り終えた後) と gc_check (stress の各 GC の後) が記憶を辿るのに使う。
# 各行の `# C:` が写し元。辿る実装だけがここにあり、印の付け方 (色、gray stack) は持たない
require_relative "layout"

module FpgaV2
  module GcEdges
    include Layout
    module_function

    # 値 (ref の rv: [tag, 値]) が物なら番地
    def obj_of(v) = v[0] == TAG_OBJ ? v[1] : nil

    # iv の表 (D06) の値の物
    # C: src/variable.c mark_tbl (D06)
    def tbl_values(ref, t)
      return [] if t.zero?

      capa = ref.r32(t + MT_CAPA)
      rows = ref.r32(t + MT_ROWS)
      (0...capa).filter_map { |k| ref.r32(rows + k * IV_ENTRY) == MT_EMPTY ? nil : obj_of(ref.rv(rows + k * IV_ENTRY + 4)) }
    end

    # khash (gcroot と giv: key 4 バイト、値 4 バイト) の [key, 値] の並び
    # C: include/mruby/khash.h KHASH_DEFINE
    def kh_pairs(ref, h)
      return [] if h.zero?

      n = ref.r32(h + 4)
      data = ref.r32(h)
      (0...n).filter_map do |i|
        flags = ref.r8(data + n * 8 + i / 4)
        next if flags.anybits?(3 << (2 * (i % 4)))

        [ref.r32(data + i * 4), ref.r32(data + n * 4 + i * 4)]
      end
    end

    # C: src/gc.c root_scan_phase
    def roots(ref)
      img = ->(k) { ref.r32(IMG.fetch(k) * WORD) }
      r = tbl_values(ref, img.(:globals))
      r += kh_pairs(ref, img.(:gc_root)).map(&:first)
      r += (0...img.(:gc_arena_idx)).map { |i| ref.r32(img.(:gc_arena) + i * WORD) }
      r += %i[object_class class_class module_class proc_class string_class array_class hash_class range_class float_class integer_class
              true_class false_class nil_class symbol_class kernel_module eException_class eStandardError_class top_self exc].map { |k| img.(k) }
      r += %i[nomem_err stack_err].map { |k| img.(k) }
      ctxs = [img.(:c), img.(:root_c)].uniq
      ctxs.each { |c| r += context_roots(ref, c) }
      r += task_roots(ref)
      r.reject(&:zero?)
    end

    # task の queue (dormant、ready、waiting、suspended) の各 task の context (stack と ci)、self、result、raise、name と main_task
    # C: mrbgems/mruby-task/src/task.c mrb_task_mark_all
    def task_roots(ref)
      img = ->(k) { ref.r32(IMG.fetch(k) * WORD) }
      r = []
      mt = img.(:task_main_task)
      r += [TK_SELF, TK_RESULT, TK_NAME].map { |o| obj_of(ref.rv(mt + o)) } unless mt.zero?
      %i[task_q_dormant task_q_ready task_q_waiting task_q_suspended].each do |q|
        t = img.(q)
        until t.zero?
          c = t + TK_C
          r += context_roots(ref, c) unless ref.r32(c + CTX_CIBASE).zero? || ref.r32(c + CTX_CI).zero?
          r += [TK_SELF, TK_RESULT, TK_NAME].map { |o| obj_of(ref.rv(t + o)) } << ref.r32(t + TK_RAISE)
          t = ref.r32(t + TK_NEXT)
        end
      end
      r.compact
    end

    # 呼び出しの引数の数が窓に広がる分 (D12) と irep の nregs の大きい方まで。上は nil のはず
    # C: src/gc.c mark_context
    def context_roots(ref, c)
      stbase = ref.r32(c + CTX_STBASE)
      cibase = ref.r32(c + CTX_CIBASE)
      top = ref.r32(c + CTX_CI)
      return [] if stbase.zero?

      r = []
      stack = ref.r32(top + CI_STACK)
      pr = ref.r32(top + CI_PROC)
      nregs = [ref.r32(top + CI_ARGC) + 3, ref.r16(ref.r32(pr + P_BODY) + I_NREGS)].max
      e = (stack - stbase) / VALUE + nregs
      (0...e).each { |i| r << obj_of(ref.rv(stbase + i * VALUE)) }
      (cibase..top).step(CI_SIZE) { |ci| r << ref.r32(ci + CI_PROC) << ref.r32(ci + CI_U) }
      sv = ref.r32(c + CTX_SVARS) # the frames' special variables (mrb_ci_svar)
      (0..(top - cibase) / CI_SIZE).each { |i| r << ref.r32(sv + i * WORD) } unless sv.zero?
      r << ref.r32(c + CTX_FIB)
      r.compact
    end

    # giv の表 (物 → iv の表)
    # C: src/variable.c mrb_gc_giv_p
    def giv_map(ref) = kh_pairs(ref, ref.r32(IMG.fetch(:giv) * WORD)).to_h

    # 子 (印を付ける物)。givs は giv_map (辿る間は 1 回だけ作って渡す)
    # C: src/gc.c gc_mark_children
    def children(ref, o, givs = giv_map(ref))
      f = ref.r32(o + H_FLAGS)
      tt = f & 0xFF
      ch = [ref.r32(o + H_CLASS)] # mrb_gc_mark(obj->c)
      ch += tbl_values(ref, givs[o]) if givs[o] # mrb_gc_giv_p
      mt = lambda do # C: src/class.c mrb_gc_mark_mt (ROM の層は辿らない、D80)
        t = ref.r32(o + C_MT)
        next [] if t.zero?

        (0...ref.r32(t + MT_CAPA)).filter_map do |k|
          row = ref.r32(t + MT_ROWS) + k * MT_ENTRY
          ref.r32(row) == MT_EMPTY ? nil : (ref.r32(row + 4) & ~VIS_MASK)
        end.reject(&:zero?)
      end
      case tt
      when TT[:ICLASS] # C: gc_mark_children MRB_TT_ICLASS
        ch += mt.() if f.anybits?(CLASS_IS_ORIGIN)
        ch << ref.r32(o + C_SUPER)
      when TT[:CLASS], TT[:MODULE], TT[:SCLASS] # C: gc_mark_children MRB_TT_CLASS
        ch << ref.r32(o + C_SUPER) << ref.r32(o + C_OUTER)
        ch += mt.() + tbl_values(ref, ref.r32(o + IV))
      when TT[:OBJECT], TT[:CDATA] # C: gc_mark_children MRB_TT_OBJECT
        ch += tbl_values(ref, ref.r32(o + IV))
      when TT[:PROC] # C: gc_mark_children MRB_TT_PROC
        ch << ref.r32(o + P_UPPER) << ref.r32(o + P_ENV) << ref.r32(o + P_TCLASS)
      when TT[:ENV] # C: gc_mark_children MRB_TT_ENV
        len = (f >> H_FLAGS_SHIFT) & 0xFF
        ch += (0...len).map { |i| obj_of(ref.rv(ref.r32(o + E_STACK) + i * VALUE)) }
        ch << obj_of(ref.rv(ref.r32(o + E_STACK) + len * VALUE)) if f.anybits?(ENV_SVAR) # the escaped scope's container (MRB_ENV_SVAR_SLOT)
      when TT[:ARRAY], TT[:STRUCT] # C: gc_mark_children MRB_TT_ARRAY
        ch += (0...ref.r32(o + A_LEN)).map { |i| obj_of(ref.rv(ref.r32(o + A_PTR) + i * VALUE)) }
      when TT[:HASH] # C: gc_mark_children MRB_TT_HASH
        ch += tbl_values(ref, ref.r32(o + IV))
        ch += hash_entries(ref, o, f)
      when TT[:RANGE] # C: gc_mark_children MRB_TT_RANGE
        if f.anybits?(RANGE_INITIALIZED_FLAG << H_FLAGS_SHIFT)
          e = ref.r32(o + RG_EDGES)
          ch << obj_of(ref.rv(e)) << obj_of(ref.rv(e + VALUE))
        end
      when TT[:SVAR] # C: gc_mark_children MRB_TT_SVAR
        slots = ref.r32(o + SV_SLOTS)
        ch += (0...MRB_SVAR_MAX).map { |i| obj_of(ref.rv(slots + i * VALUE)) } unless slots.zero?
      when TT[:BREAK] # C: gc_mark_children MRB_TT_BREAK
        ch << obj_of(ref.rv(o + BRK_VAL))
      when TT[:EXCEPTION] # C: gc_mark_children MRB_TT_EXCEPTION
        ch += tbl_values(ref, ref.r32(o + IV))
        ch << ref.r32(o + EX_MESG) << ref.r32(o + EX_BACKTRACE)
      end
      ch.compact.reject(&:zero?)
    end

    # C: src/hash.c mrb_gc_mark_hash
    def hash_entries(ref, o, flags)
      size = ref.r32(o + HS_SIZE)
      return [] if size.zero?

      hsh = ref.r32(o + HS_HSH)
      ht = flags.anybits?(MRB_HASH_HT << H_FLAGS_SHIFT)
      ea = ht ? ref.r32(hsh + HT_EA) : hsh
      capa = ht ? ref.r32(hsh + HT_EA_CAPA) : ((flags >> H_FLAGS_SHIFT) & MRB_HASH_AR_EA_CAPA_MASK)
      out = []
      seen = 0
      (0...capa).each do |k|
        break if seen >= size

        key = ref.rv(ea + k * HASH_ENTRY)
        next if key[0] == TAG_UNDEF

        out << obj_of(key) << obj_of(ref.rv(ea + k * HASH_ENTRY + HE_VAL))
        seen += 1
      end
      out
    end

    # heap page の番地の並び (gc.heaps から HP_NEXT で)
    def pages(ref)
      out = []
      pg = ref.r32(IMG.fetch(:gc_heaps) * WORD)
      until pg.zero?
        out << pg
        pg = ref.r32(pg + HP_NEXT)
      end
      out
    end

    # 根から辿る (計画 S6 §9.4)。{ seen: 辿れた物, slots: heap page の枠, in_heap:, bad: 守られていない所 } を返す。
    # bad: 辿れる物が FREE、辿れる物が heap page の枠でも RED (像の中の firmware の Proc) でもない
    def walk(ref)
      slots = pages(ref).flat_map { |pg| (0...MRB_HEAP_PAGE_SIZE).map { |k| pg + HP_OBJECTS + k * SLOT } }
      in_heap = slots.to_h { |o| [o, true] }
      seen = {}
      bad = []
      todo = roots(ref)
      givs = giv_map(ref)
      until todo.empty?
        o = todo.pop
        next if seen[o]

        seen[o] = true
        f = ref.r32(o + H_FLAGS)
        color = (f >> H_COLOR_SHIFT) & GC_COLOR_MASK
        bad << "object #{o} is outside the heap pages and not RED (color #{color})" unless in_heap[o] || color == GC_RED
        freed = (f & 0xFF) == TT[:FREE]
        bad << "a freed object is reachable: #{o}" if freed
        todo.concat(children(ref, o, givs)) unless color == GC_RED || freed
      end
      { seen: seen, slots: slots, in_heap: in_heap, bad: bad }
    end
  end
end
