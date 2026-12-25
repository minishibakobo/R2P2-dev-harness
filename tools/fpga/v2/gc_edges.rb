# GC の根と辺の表 (計画 S6 §9.4、Ruby コード)。firmware の gc.rb (mruby ソースコード) の写しを使わず、gc.c の `root_scan_phase` と
# `gc_mark_children` を layout.rb の欄から独立に書き直した物。gc_test (ref が走り終えた後) と gc_check (stress の各 GC の後) が記憶を辿るのに使う。
# 各行の `# C:` が写し元。辿る実装だけがここにあり、印の付け方 (色、gray stack) は持たない。
# ref.rb と同じく Spinel でも compile する (ref_native.rb): 物の番地の並びは Integer だけの Array で、番地 0 (物でない、無い) は最後に捨てる
require_relative "ref_consts"

module FpgaV2
  module GcEdges
    include Layout
    module_function

    # 番地 a の値 (タグと 64bit) が物なら番地、ほかは 0
    #: (Ref, Integer) -> Integer
    def obj_at(ref, a) = ref.r32(a) == TAG_OBJ ? ref.r64(a + 8) : 0

    # 番地 a から並ぶ n 個の値の物を out に足す
    #: (Ref, Integer, Integer, Array[Integer]) -> void
    def values(ref, a, n, out)
      k = 0
      while k < n
        out << obj_at(ref, a + k * VALUE)
        k += 1
      end
    end

    # iv の表 (D06) の値の物を out に足す
    # C: src/variable.c mark_tbl (D06)
    #: (Ref, Integer, Array[Integer]) -> void
    def tbl_values(ref, t, out)
      return if t.zero?

      rows = ref.r32(t + MT_ROWS)
      ref.r32(t + MT_CAPA).times do |k|
        out << obj_at(ref, rows + k * IV_ENTRY + IV_VAL) unless ref.r32(rows + k * IV_ENTRY) == MT_EMPTY
      end
    end

    # khash (gcroot と giv: key 4 バイト、値 4 バイト) の {key => 値}
    # C: include/mruby/khash.h KHASH_DEFINE
    #: (Ref, Integer) -> Hash[Integer, Integer]
    def kh_pairs(ref, h)
      out = {}
      return out if h.zero?

      n = ref.r32(h + 4)
      data = ref.r32(h)
      n.times do |i|
        flags = ref.r8(data + n * 8 + i / 4)
        out[ref.r32(data + i * 4)] = ref.r32(data + n * 4 + i * 4) unless flags.anybits?(3 << (2 * (i % 4)))
      end
      out
    end

    # mrb_state の欄のうち、いつも根になる物の欄の番地
    # C: src/gc.c root_scan_phase
    ROOT_FIELDS = [
      At::OBJECT_CLASS, At::CLASS_CLASS, At::MODULE_CLASS, At::PROC_CLASS, At::STRING_CLASS, At::ARRAY_CLASS, At::HASH_CLASS, At::RANGE_CLASS,
      At::FLOAT_CLASS, At::INTEGER_CLASS, At::TRUE_CLASS, At::FALSE_CLASS, At::NIL_CLASS, At::SYMBOL_CLASS, At::KERNEL_MODULE,
      At::EEXCEPTION_CLASS, At::ESTANDARDERROR_CLASS, At::TOP_SELF, At::EXC, At::NOMEM_ERR, At::STACK_ERR
    ].freeze

    # C: src/gc.c root_scan_phase
    #: (Ref) -> Array[Integer]
    def roots(ref)
      r = ROOT_FIELDS.map { |a| ref.r32(a) }
      tbl_values(ref, ref.r32(At::GLOBALS), r)
      kh_pairs(ref, ref.r32(At::GC_ROOT)).each_key { |o| r << o }
      arena = ref.r32(At::GC_ARENA)
      ref.r32(At::GC_ARENA_IDX).times { |i| r << ref.r32(arena + i * WORD) }
      c = ref.r32(At::C)
      root_c = ref.r32(At::ROOT_C)
      context_roots(ref, c, r)
      context_roots(ref, root_c, r) unless root_c == c
      r.concat(task_roots(ref))
      r.reject(&:zero?)
    end

    TASK_QUEUES = [At::TASK_Q_DORMANT, At::TASK_Q_READY, At::TASK_Q_WAITING, At::TASK_Q_SUSPENDED].freeze

    # task の queue (dormant、ready、waiting、suspended) の各 task の context (stack と ci)、self、result、raise、name と main_task
    # C: mrbgems/mruby-task/src/task.c mrb_task_mark_all
    #: (Ref) -> Array[Integer]
    def task_roots(ref)
      r = [0]
      mt = ref.r32(At::TASK_MAIN_TASK)
      task_values(ref, mt, r) unless mt.zero?
      TASK_QUEUES.each do |q|
        t = ref.r32(q)
        until t.zero?
          c = t + TK_C
          context_roots(ref, c, r) unless ref.r32(c + CTX_CIBASE).zero? || ref.r32(c + CTX_CI).zero?
          task_values(ref, t, r)
          r << ref.r32(t + TK_RAISE)
          t = ref.r32(t + TK_NEXT)
        end
      end
      r.reject(&:zero?)
    end

    # C: mrbgems/mruby-task/src/task.c mrb_task_mark_all
    #: (Ref, Integer, Array[Integer]) -> void
    def task_values(ref, t, out)
      out << obj_at(ref, t + TK_SELF)
      out << obj_at(ref, t + TK_RESULT)
      out << obj_at(ref, t + TK_NAME)
    end

    # 呼び出しの引数の数が窓に広がる分 (D12) と irep の nregs の大きい方まで。上は nil のはず
    # C: src/gc.c mark_context
    #: (Ref, Integer, Array[Integer]) -> void
    def context_roots(ref, c, out)
      stbase = ref.r32(c + CTX_STBASE)
      cibase = ref.r32(c + CTX_CIBASE)
      top = ref.r32(c + CTX_CI)
      return if stbase.zero?

      nregs = ref.r16(ref.r32(ref.r32(top + CI_PROC) + P_BODY) + I_NREGS)
      window = ref.r32(top + CI_ARGC) + 3
      values(ref, stbase, (ref.r32(top + CI_STACK) - stbase) / VALUE + (window > nregs ? window : nregs), out)
      sv = ref.r32(c + CTX_SVARS) # the frames' special variables (mrb_ci_svar)
      ((top - cibase) / CI_SIZE + 1).times do |i|
        ci = cibase + i * CI_SIZE
        out << ref.r32(ci + CI_PROC)
        out << ref.r32(ci + CI_U)
        out << ref.r32(sv + i * WORD) unless sv.zero?
      end
      out << ref.r32(c + CTX_FIB)
    end

    # giv の表 (物 → iv の表)
    # C: src/variable.c mrb_gc_giv_p
    #: (Ref) -> Hash[Integer, Integer]
    def giv_map(ref) = kh_pairs(ref, ref.r32(At::GIV))

    # 実行時のメソッド表の Proc (ROM の層は辿らない、D80)
    # C: src/class.c mrb_gc_mark_mt
    #: (Ref, Integer, Array[Integer]) -> void
    def mt_procs(ref, t, out)
      return if t.zero?

      rows = ref.r32(t + MT_ROWS)
      ref.r32(t + MT_CAPA).times do |k|
        row = rows + k * MT_ENTRY
        out << (ref.r32(row + 4) & ~VIS_MASK) unless ref.r32(row) == MT_EMPTY
      end
    end

    # 子 (印を付ける物)。givs は giv_map (辿る間は 1 回だけ作って渡す)
    # C: src/gc.c gc_mark_children
    #: (Ref, Integer, Hash[Integer, Integer]) -> Array[Integer]
    def children(ref, o, givs)
      f = ref.r32(o + H_FLAGS)
      ch = [ref.r32(o + H_CLASS)] # mrb_gc_mark(obj->c)
      giv = givs[o] # mrb_gc_giv_p
      tbl_values(ref, giv, ch) unless giv.nil?
      case f & 0xFF
      when Tt::ICLASS # C: gc_mark_children MRB_TT_ICLASS
        mt_procs(ref, ref.r32(o + C_MT), ch) if f.anybits?(CLASS_IS_ORIGIN)
        ch << ref.r32(o + C_SUPER)
      when Tt::CLASS, Tt::MODULE, Tt::SCLASS # C: gc_mark_children MRB_TT_CLASS
        ch << ref.r32(o + C_SUPER)
        ch << ref.r32(o + C_OUTER)
        mt_procs(ref, ref.r32(o + C_MT), ch)
        tbl_values(ref, ref.r32(o + IV), ch)
      when Tt::OBJECT, Tt::CDATA # C: gc_mark_children MRB_TT_OBJECT
        tbl_values(ref, ref.r32(o + IV), ch)
      when Tt::PROC # C: gc_mark_children MRB_TT_PROC
        ch << ref.r32(o + P_UPPER)
        ch << ref.r32(o + P_ENV)
        ch << ref.r32(o + P_TCLASS)
      when Tt::ENV # C: gc_mark_children MRB_TT_ENV
        # the escaped scope's container (MRB_ENV_SVAR_SLOT) は locals の 1 つ後ろ
        values(ref, ref.r32(o + E_STACK), ((f >> H_FLAGS_SHIFT) & 0xFF) + (f.anybits?(ENV_SVAR) ? 1 : 0), ch)
      when Tt::ARRAY, Tt::STRUCT # C: gc_mark_children MRB_TT_ARRAY
        values(ref, ref.r32(o + A_PTR), ref.r32(o + A_LEN), ch)
      when Tt::HASH # C: gc_mark_children MRB_TT_HASH
        tbl_values(ref, ref.r32(o + IV), ch)
        hash_entries(ref, o, f, ch)
      when Tt::RANGE # C: gc_mark_children MRB_TT_RANGE
        values(ref, ref.r32(o + RG_EDGES), 2, ch) if f.anybits?(RANGE_INITIALIZED_FLAG << H_FLAGS_SHIFT)
      when Tt::SVAR # C: gc_mark_children MRB_TT_SVAR
        slots = ref.r32(o + SV_SLOTS)
        values(ref, slots, MRB_SVAR_MAX, ch) unless slots.zero?
      when Tt::BREAK # C: gc_mark_children MRB_TT_BREAK
        ch << obj_at(ref, o + BRK_VAL)
      when Tt::EXCEPTION # C: gc_mark_children MRB_TT_EXCEPTION
        tbl_values(ref, ref.r32(o + IV), ch)
        ch << ref.r32(o + EX_MESG)
        ch << ref.r32(o + EX_BACKTRACE)
      end
      ch.reject(&:zero?)
    end

    # C: src/hash.c mrb_gc_mark_hash
    #: (Ref, Integer, Integer, Array[Integer]) -> void
    def hash_entries(ref, o, flags, out)
      left = ref.r32(o + HS_SIZE)
      return if left.zero?

      hsh = ref.r32(o + HS_HSH)
      ht = flags.anybits?(MRB_HASH_HT << H_FLAGS_SHIFT)
      ea = ht ? ref.r32(hsh + HT_EA) : hsh
      capa = ht ? ref.r32(hsh + HT_EA_CAPA) : ((flags >> H_FLAGS_SHIFT) & MRB_HASH_AR_EA_CAPA_MASK)
      k = 0
      while k < capa && left.positive?
        e = ea + k * HASH_ENTRY
        unless ref.r32(e) == TAG_UNDEF
          out << obj_at(ref, e)
          out << obj_at(ref, e + HE_VAL)
          left -= 1
        end
        k += 1
      end
    end

    # heap page の番地の並び (gc.heaps から HP_NEXT で)
    #: (Ref) -> Array[Integer]
    def pages(ref)
      out = []
      pg = ref.r32(At::GC_HEAPS)
      until pg.zero?
        out << pg
        pg = ref.r32(pg + HP_NEXT)
      end
      out
    end

    # 根から辿った結果。seen: 辿れた物、slots: heap page の枠、in_heap: 枠の表、bad: 守られていない所
    Walk = Struct.new(:seen, :slots, :in_heap, :bad)

    # 根から辿る (計画 S6 §9.4)。
    # bad: 辿れる物が FREE、辿れる物が heap page の枠でも RED (像の中の firmware の Proc) でもない
    #: (Ref) -> Walk
    def walk(ref)
      slots = []
      in_heap = {}
      pages(ref).each do |pg|
        MRB_HEAP_PAGE_SIZE.times do |k|
          slots << pg + HP_OBJECTS + k * SLOT
          in_heap[pg + HP_OBJECTS + k * SLOT] = true
        end
      end
      seen = {}
      bad = []
      todo = roots(ref)
      givs = giv_map(ref)
      until todo.empty?
        o = todo.pop.to_i
        next if seen.key?(o)

        seen[o] = true
        f = ref.r32(o + H_FLAGS)
        color = (f >> H_COLOR_SHIFT) & GC_COLOR_MASK
        bad << "object #{o} is outside the heap pages and not RED (color #{color})" unless in_heap.key?(o) || color == GC_RED
        freed = (f & 0xFF) == Tt::FREE
        bad << "a freed object is reachable: #{o}" if freed
        todo.concat(children(ref, o, givs)) unless color == GC_RED || freed
      end
      Walk.new(seen, slots, in_heap, bad)
    end
  end
end
