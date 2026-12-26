# firmware: 記憶の管理 (mruby の src/gc.c、計画 S6)。確保 (mrb_obj_alloc_core と heap page、mrb_malloc 系) と arena。
# mrb_state.gc (struct mrb_gc) の欄は記憶の IMG の語 (tools/fpga/v2/layout.rb の gc_*)。可変長の確保は estalloc (estalloc.rb) の上。
# GC の本体 (印と sweep、write barrier、gcroot、giv) は S6-4、incremental の駆動 (step の上限) と barrier を呼ぶ所は S6-6。
# このファイルの def は物を作る命令を持たない (firmware_test、計画 S6 §3.5)
class Object
  # mrb_int の欄 (gc_debt は上と下の 2 語)
  # C: include/mruby/gc.h mrb_gc
  def __fpga_gc_debt
    __fpga_s64(__fpga_image(1053), __fpga_image(1054)) # L:IMG_gc_debt L:IMG_gc_debt_lo
  end

  # C: include/mruby/gc.h mrb_gc
  def __fpga_gc_set_debt(v)
    __fpga_st32(1053 * 4, __fpga_shr(v, 32)) # L:IMG_gc_debt L:WORD
    __fpga_st32(1054 * 4, v) # L:IMG_gc_debt_lo L:WORD
  end

  # 記憶を 0 で埋める (libc の memset、D17。回路の primitive __fpga_fill で 1 命令)
  # C: none (D17)
  def __fpga_memzero(p, n)
    __fpga_fill(p, 0, n)
  end

  # MRB_GC_STRESS の「毎回」を N 回に 1 回にする数え (D87)。像の見出しの gc_stress が N (0 は stress でない)。
  # 枠の確保 (mrb_obj_alloc_core と回路の速い道) と mrb_realloc_simple を同じ数えで数える
  # C: none (D87)
  def __fpga_gc_stress_due
    n = __fpga_image(1111) # L:IMG_gc_stress
    return false if n == 0
    c = __fpga_image(1112) + 1 # L:IMG_gc_stress_count
    if c >= n
      __fpga_st32(1112 * 4, 0) # L:IMG_gc_stress_count L:WORD
      return true
    end
    __fpga_st32(1112 * 4, c) # L:IMG_gc_stress_count L:WORD
    false
  end

  # C: src/gc.c mrb_realloc_simple
  def __fpga_realloc_simple(p, len)
    if __fpga_image(1111) > 0 && __fpga_image(1114) == 0 && __fpga_gc_stress_due && __fpga_image(1056) < 2 # L:IMG_gc_stress L:IMG_gc_stress_incremental L:IMG_gc_state L:MRB_GC_STATE_SWEEP
      __fpga_full_gc # MRB_GC_STRESS && MRB_DEBUG (D87): state != SWEEP (SWEEP は一番大きい状態)。incremental の stress では数えない
    end
    p2 = __fpga_basic_alloc_func(p, len)
    if p2 == 0 && len > 0 && __fpga_image(21) > 0 && __fpga_image(1064) == 0 && __fpga_image(1061) == 0 && __fpga_image(1060) == 0 # L:IMG_gc_heaps L:IMG_gc_collecting L:IMG_gc_disabled L:IMG_gc_iterating
      if __fpga_image(1056) == 2 # L:IMG_gc_state L:MRB_GC_STATE_SWEEP
        __fpga_incremental_gc_finish
      else
        __fpga_full_gc
      end
      p2 = __fpga_basic_alloc_func(p, len)
    end
    if p2 > 0 && len > 0
      __fpga_st32(1068 * 4, __fpga_image(1068) + len) # L:IMG_gc_malloc_increase L:WORD
      if p == 0 && __fpga_image(1069) > 0 && __fpga_image(1068) >= __fpga_image(1069) && # L:IMG_gc_malloc_threshold L:IMG_gc_malloc_increase
         __fpga_image(1064) == 0 && __fpga_image(1061) == 0 && __fpga_image(1060) == 0 && __fpga_image(1065) > 0 # L:IMG_gc_collecting L:IMG_gc_disabled L:IMG_gc_iterating L:IMG_gc_auto_step
        __fpga_st32(1068 * 4, 0) # L:IMG_gc_malloc_increase L:WORD
        __fpga_incremental_gc
      end
    end
    p2
  end

  # 番地 (0 は NULL)。len が 0 でなく確保できなければ NoMemoryError
  # C: src/gc.c mrb_realloc
  def __fpga_realloc(p, len)
    p2 = __fpga_realloc_simple(p, len)
    return p2 if len == 0
    __fpga_raise_nomemory if p2 == 0
    p2
  end

  # C: src/gc.c mrb_malloc
  def __fpga_malloc(len)
    __fpga_realloc(0, len)
  end

  # C: src/gc.c mrb_malloc_simple
  def __fpga_malloc_simple(len)
    __fpga_realloc_simple(0, len)
  end

  # C: src/gc.c mrb_calloc
  def __fpga_calloc(nelem, len)
    return 0 if nelem == 0 || len == 0
    __fpga_raise_alloc_overflow if nelem > 4294967295 / len # SIZE_MAX (32bit)
    p = __fpga_malloc(nelem * len)
    __fpga_memzero(p, nelem * len)
    p
  end

  # C: src/gc.c mrb_free
  def __fpga_free(p)
    __fpga_basic_alloc_func(p, 0)
  end

  # C の関数の自動変数 (struct、char の並び) の置き場 (D84): 中身を持つ String の物。arena が C の関数の間守り、GC が返す
  # C: src/gc.c mrb_temp_alloc (D84)
  def __fpga_temp_alloc(size)
    s = __fpga_slot(0, 18) # L:TT_STRING MRB_OBJ_ALLOC(mrb, MRB_TT_STRING, NULL)
    return s + 24 if size <= 40 # L:S_EMBED_AT 枠の中に収まる (S_PTR は 0 のまま)
    p = __fpga_malloc(size)
    __fpga_st32(s + 16, p) # L:S_PTR
    p
  end

  # nomem_err が NULL の時の mrb_core_init_abort は無い
  # C: src/error.c mrb_raise_nomemory (D139)
  def __fpga_raise_nomemory
    __fpga_exc_raise(__fpga_obj(__fpga_image(1080))) # L:IMG_nomem_err
  end

  # C: src/gc.c heap_p
  def __fpga_heap_p(object)
    page = __fpga_image(21) # L:IMG_gc_heaps
    while page > 0
      p = page + 16 # L:HP_OBJECTS
      return true if object >= p && object - p <= (128 - 1) * 64 # L:MRB_HEAP_PAGE_SIZE L:SLOT
      page = __fpga_ld32(page + 4) # L:HP_NEXT
    end
    false
  end

  # is_dead: 色が今の白でない方の白か、FREE
  # C: src/gc.c mrb_object_dead_p
  def __fpga_object_dead_p(object)
    return true unless __fpga_heap_p(object)
    f = __fpga_ld32(object + 4) # L:H_FLAGS
    other = __fpga_xor(__fpga_image(1059), 3) # L:IMG_gc_current_white_part L:GC_WHITES other_white_part
    __fpga_and(__fpga_and(__fpga_shr(f, 8), 7), __fpga_and(other, 3)) > 0 || __fpga_and(f, 255) == 4 # L:H_COLOR_SHIFT L:GC_COLOR_MASK L:GC_WHITES L:TT_FREE
  end

  # C: src/gc.c link_heap_page
  def __fpga_link_heap_page(page)
    __fpga_st32(page + 4, __fpga_image(21)) # L:HP_NEXT L:IMG_gc_heaps
    __fpga_st32(21 * 4, page) # L:IMG_gc_heaps L:WORD
    __fpga_st32(page + 8, __fpga_image(22)) # L:HP_FREE_NEXT L:IMG_gc_free_heaps
    __fpga_st32(22 * 4, page) # L:IMG_gc_free_heaps L:WORD
  end

  # C: src/gc.c init_heap_page
  def __fpga_init_heap_page(page)
    prev = 0
    k = 0
    while k < 128 # L:MRB_HEAP_PAGE_SIZE
      p = page + 16 + k * 64 # L:HP_OBJECTS L:SLOT
      __fpga_st32(p + 4, 4) # L:H_FLAGS L:TT_FREE
      __fpga_st32(p + 8, prev) # L:FREE_NEXT
      prev = p
      k += 1
    end
    __fpga_st32(page + 0, prev) # L:HP_FREELIST
  end

  # C: src/gc.c add_heap
  def __fpga_add_heap
    page = __fpga_calloc(1, 16 + 128 * 64) # L:HP_OBJECTS L:MRB_HEAP_PAGE_SIZE L:SLOT sizeof(mrb_heap_page)
    __fpga_init_heap_page(page)
    __fpga_link_heap_page(page)
  end

  # start から size バイトの連なりを heap page に切って足す (sweep で返さない page)。足した枚数。
  # mrb_malloc と mrb_heap_page の境界の詰めは無い: start は __fpga_malloc の番地で揃っている (D132)
  # C: src/gc.c mrb_gc_add_region (D132)
  def __fpga_gc_add_region(start, size)
    n = size / 8208 # L:HEAP_PAGE sizeof(mrb_heap_page)
    return 0 if n == 0
    region = __fpga_malloc(16) # L:HEAP_REGION_SIZE
    __fpga_st32(region + 0, start) # L:HR_BASE
    __fpga_st32(region + 4, size) # L:HR_SIZE
    __fpga_st32(region + 8, n) # L:HR_PAGE_COUNT
    __fpga_st32(region + 12, __fpga_image(24)) # L:HR_NEXT L:IMG_gc_regions
    __fpga_st32(24 * 4, region) # L:IMG_gc_regions L:WORD
    i = 0
    while i < n
      page = start + i * 8208 # L:HEAP_PAGE
      __fpga_fill(page, 0, 8208) # L:HEAP_PAGE
      __fpga_st32(page + 12, 2) # L:HP_FLAGS L:HP_REGION page->region = TRUE
      __fpga_init_heap_page(page)
      __fpga_link_heap_page(page)
      i += 1
    end
    n
  end

  # 起動の終わりに枠を先に足し、起動のごみを片付けて GC の 1 周を閉じる。空いた枠が GC_STEP_SIZE より少ないと、minor GC の
  # 番 (負債) が来る前に枠が尽き、確保の道が毎回 full GC をするため
  # C: none (D189)
  def __fpga_gc_region_init
    size = 16 * 8208 # L:HEAP_PAGE
    __fpga_gc_add_region(__fpga_malloc(size), size)
    __fpga_full_gc
  end

  # arena を広げる。溢れる前に広げる (arena_idx + 1 == arena_capa、D91)
  # C: src/gc.c gc_arena_keep (D91)
  def __fpga_gc_arena_keep
    capa = __fpga_image(1073) # L:IMG_gc_arena_capa
    if __fpga_image(1074) + 1 >= capa # L:IMG_gc_arena_idx
      newcapa = capa * 3 / 2
      __fpga_st32(1072 * 4, __fpga_realloc(__fpga_image(1072), newcapa * 4)) # L:IMG_gc_arena L:WORD
      __fpga_st32(1073 * 4, newcapa) # L:IMG_gc_arena_capa L:WORD
    end
  end

  #: %a{place:microcode} (Integer p) -> void
  # C: src/gc.c gc_protect
  def __fpga_gc_protect(p)
    idx = __fpga_image(1074) # L:IMG_gc_arena_idx
    __fpga_st32(__fpga_image(1072) + idx * 4, p) # L:IMG_gc_arena L:WORD
    __fpga_st32(1074 * 4, idx + 1) # L:IMG_gc_arena_idx L:WORD
  end

  # 値 obj を arena に積む (即値と RED の物は積まない)
  # C: src/gc.c mrb_gc_protect
  def __fpga_gc_protect_value(obj)
    return nil unless __fpga_tag(obj) == 7 # L:TAG_OBJ mrb_immediate_p
    p = __fpga_addr(obj)
    return nil if __fpga_and(__fpga_shr(__fpga_ld32(p + 4), 8), 7) == 7 # L:H_FLAGS L:H_COLOR_SHIFT L:GC_COLOR_MASK L:GC_RED is_red
    __fpga_gc_arena_keep
    __fpga_gc_protect(p)
  end

  #: %a{place:microcode} () -> Integer
  # C: include/mruby.h mrb_gc_arena_save
  def __fpga_gc_arena_save
    __fpga_image(1074) # L:IMG_gc_arena_idx
  end

  # C: include/mruby.h mrb_gc_arena_restore
  def __fpga_gc_arena_restore(idx)
    __fpga_st32(1074 * 4, idx) # L:IMG_gc_arena_idx L:WORD
  end

  # 若い物だけの 1 周で空きを作れるなら回す (回したら true)
  # C: src/gc.c gc_reclaim_minor
  def __fpga_gc_reclaim_minor
    return false if __fpga_image(0) == 0 || __fpga_image(1061) > 0 || __fpga_image(1060) > 0 # L:IMG_c L:IMG_gc_disabled L:IMG_gc_iterating
    return false if __fpga_minor_gc_p == false || __fpga_image(1056) > 0 # L:IMG_gc_state L:MRB_GC_STATE_ROOT
    __fpga_incremental_gc_run
    true
  end

  # 枠を 1 つ作る (見出しの語 ttype と、クラス cls)。回路の速い道 (__fpga_obj_alloc) が条件に合わない時の落ち先
  # C: src/gc.c mrb_obj_alloc_core
  def __fpga_obj_alloc_core(ttype, cls)
    if __fpga_gc_stress_due # MRB_GC_STRESS
      if __fpga_image(1114) > 0 # L:IMG_gc_stress_incremental incremental の stress は 1 step (D87)
        __fpga_incremental_gc
      else
        __fpga_full_gc
      end
    end
    debt = __fpga_gc_debt + 1
    __fpga_gc_set_debt(debt)
    if debt > 0
      __fpga_incremental_gc
      if __fpga_image(1065) == 0 && __fpga_s64(__fpga_image(1070), __fpga_image(1071)) > 0 && # L:IMG_gc_auto_step L:IMG_gc_debt_limit L:IMG_gc_debt_limit_lo
         __fpga_gc_debt > __fpga_s64(__fpga_image(1070), __fpga_image(1071)) && __fpga_image(1061) == 0 && __fpga_image(1060) == 0 # L:IMG_gc_debt_limit L:IMG_gc_debt_limit_lo L:IMG_gc_disabled L:IMG_gc_iterating
        __fpga_incremental_gc_run
      end
    end
    __fpga_gc_arena_keep
    if __fpga_image(22) == 0 # L:IMG_gc_free_heaps
      if __fpga_image(1065) > 0 && __fpga_image(1064) == 0 # L:IMG_gc_auto_step L:IMG_gc_collecting
        capacity = 0
        page = __fpga_image(21) # L:IMG_gc_heaps
        while page > 0
          capacity += 128 # L:MRB_HEAP_PAGE_SIZE
          page = __fpga_ld32(page + 4) # L:HP_NEXT
        end
        slack = capacity / 10
        slack = 64 if slack < 64 # MRB_HEAP_PAGE_SIZE/2
        hold = __fpga_image(1108) # L:IMG_gc_reclaim_hold
        if capacity < hold
          hold = 0
          __fpga_st32(1108 * 4, 0) # L:IMG_gc_reclaim_hold L:WORD
        end
        if __fpga_image(1052) + slack < capacity && (hold == 0 || capacity >= hold + hold / 2) # L:IMG_gc_live_after_mark
          before = __fpga_image(1051) # L:IMG_gc_live
          enough = slack
          if __fpga_gc_reclaim_minor
            enough = slack / 2
          else
            __fpga_full_gc
          end
          freed = before > __fpga_image(1051) ? before - __fpga_image(1051) : 0 # L:IMG_gc_live
          __fpga_st32(1108 * 4, freed < enough ? capacity : 0) # L:IMG_gc_reclaim_hold L:WORD
        end
      end
      __fpga_add_heap if __fpga_image(22) == 0 # L:IMG_gc_free_heaps
    end
    fh = __fpga_image(22) # L:IMG_gc_free_heaps
    p = __fpga_ld32(fh + 0) # L:HP_FREELIST
    __fpga_st32(fh + 0, __fpga_ld32(p + 8)) # L:HP_FREELIST L:FREE_NEXT
    __fpga_st32(22 * 4, __fpga_ld32(fh + 8)) if __fpga_ld32(fh + 0) == 0 # L:IMG_gc_free_heaps L:WORD L:HP_FREE_NEXT L:HP_FREELIST
    __fpga_st32(1051 * 4, __fpga_image(1051) + 1) # L:IMG_gc_live L:WORD
    __fpga_gc_protect(p)
    __fpga_fill(p, 0, 64) # L:SLOT *p = RVALUE_zero
    __fpga_st32(p + 0, cls) # L:H_CLASS
    __fpga_st32(p + 4, __fpga_or(ttype, __fpga_shl(__fpga_image(1059), 8))) # L:H_FLAGS L:IMG_gc_current_white_part L:H_COLOR_SHIFT paint_partial_white (MRB_TT_OBJECT の MRB_FL_OBJ_SHAPED は立てない、D138)
    p
  end

  # --- 色 (gc.c の paint_* と is_*)。色は見出しの語の bit 8〜10 (gray 0、white A 1、white B 2、black 4、red 7)
  #: %a{place:microcode} (Integer o) -> Integer
  # C: src/gc.c GC_COLOR_MASK
  def __fpga_gc_color(o)
    __fpga_and(__fpga_shr(__fpga_ld32(o + 4), 8), 7) # L:H_FLAGS L:H_COLOR_SHIFT L:GC_COLOR_MASK
  end

  # C: src/gc.c paint_gray
  def __fpga_gc_paint(o, color)
    __fpga_st32(o + 4, __fpga_or(__fpga_and(__fpga_ld32(o + 4), -1793), __fpga_shl(color, 8))) # L:H_FLAGS L:H_COLOR_SHIFT -1793 は色の 3bit を消す
  end

  # C: src/gc.c is_white
  def __fpga_is_white(o)
    __fpga_and(__fpga_gc_color(o), 3) > 0 # L:GC_WHITES
  end

  # C: src/gc.c is_dead
  def __fpga_is_dead(o)
    f = __fpga_ld32(o + 4) # L:H_FLAGS
    other = __fpga_xor(__fpga_image(1059), 3) # L:IMG_gc_current_white_part L:GC_WHITES other_white_part
    __fpga_and(__fpga_and(__fpga_shr(f, 8), other), 3) > 0 || __fpga_and(f, 255) == 4 # L:H_COLOR_SHIFT L:GC_WHITES L:TT_FREE
  end

  # 値 v が物なら印を付ける
  # C: include/mruby.h mrb_gc_mark_value
  def __fpga_gc_mark_value(v)
    __fpga_gc_mark(__fpga_addr(v)) if __fpga_tag(v) == 7 # L:TAG_OBJ
  end

  # C: src/gc.c add_gray_list
  def __fpga_add_gray_list(obj)
    __fpga_st32(obj + 4, __fpga_and(__fpga_ld32(obj + 4), -1793)) # L:H_FLAGS paint_gray
    top = __fpga_image(1049) # L:IMG_gc_gray_stack_top
    if top < 256 # L:MRB_GRAY_STACK_SIZE
      __fpga_st32((25 + top) * 4, obj) # L:IMG_gc_gray_stack L:WORD
      __fpga_st32(1049 * 4, top + 1) # L:IMG_gc_gray_stack_top L:WORD
    else
      __fpga_st32(1050 * 4, 1) # L:IMG_gc_gray_overflow L:WORD
    end
  end

  # C: src/gc.c mrb_gc_mark
  def __fpga_gc_mark(obj)
    return if obj == 0
    f = __fpga_ld32(obj + 4) # L:H_FLAGS
    # 印付けの一番内側なので、色は語の中の位置のまま比べる (768 は GC_WHITES << 8、1792 は GC_RED << 8、1024 は GC_BLACK << 8)
    return if __fpga_and(f, 768) == 0 # !is_white
    return if __fpga_and(f, 1792) == 1792 # is_red
    tt = __fpga_and(f, 255)
    if tt == 18 # L:TT_STRING
      if __fpga_and(f, 2147483648) == 0 # L:MRB_FL_HAS_GIV (fshared は無い、D132)
        __fpga_st32(obj + 4, __fpga_or(__fpga_and(f, -1793), 1024)) # L:H_FLAGS paint_black
        __fpga_gc_mark(__fpga_ld32(obj + 0)) # L:H_CLASS
        return
      end
    elsif tt == 6 || tt == 7 || tt == 27 # L:TT_INTEGER L:TT_CPTR L:TT_BIGINT leaf types
      __fpga_st32(obj + 4, __fpga_or(__fpga_and(f, -1793), 1024)) # L:H_FLAGS paint_black
      __fpga_gc_mark(__fpga_ld32(obj + 0)) # L:H_CLASS
      return
    end
    __fpga_add_gray_list(obj)
  end

  # iv の表 (variable.c の iv_tbl、D06) の値に印を付ける。数を返す
  # C: src/variable.c mark_tbl (D06)
  def __fpga_gc_mark_tbl(t)
    return 0 if t == 0
    capa = __fpga_ld32(t + 4) # L:MT_CAPA
    p = __fpga_ld32(t + 8) # L:MT_ROWS
    e = p + capa * 24 # L:IV_ENTRY
    while p < e
      if __fpga_ld32(p) < 4294967295 # L:MT_EMPTY
        v = __fpga_ldv(p + 8) # L:IV_VAL
        __fpga_gc_mark(__fpga_addr(v)) if __fpga_tag(v) == 7 # L:TAG_OBJ mrb_gc_mark_value
      end
      p += 24 # L:IV_ENTRY
    end
    __fpga_ld32(t + 0) # L:MT_COUNT
  end

  # C: src/variable.c mrb_gc_mark_gv
  def __fpga_gc_mark_gv
    __fpga_gc_mark_tbl(__fpga_image(2)) # L:IMG_globals
  end

  # C: src/variable.c mrb_gc_mark_iv
  def __fpga_gc_mark_iv(obj)
    __fpga_gc_mark_tbl(__fpga_ld32(obj + 60)) # L:IV
  end

  # iv の表を返す (D06)
  # C: src/variable.c iv_free (D06)
  def __fpga_iv_free(t)
    __fpga_tbl_free_rows(t, __fpga_ld32(t + 8)) # L:MT_ROWS
    __fpga_free(t)
  end

  # C: src/variable.c mrb_gc_free_iv
  def __fpga_gc_free_iv(obj)
    t = __fpga_ld32(obj + 60) # L:IV
    __fpga_iv_free(t) if t > 0
  end

  # メソッド表 (D05) の実行時の層の Proc に印を付ける。ROM の層 (C_ROM) は辿らない (D80)。数を返す
  # C: src/class.c mrb_gc_mark_mt
  def __fpga_gc_mark_mt(c)
    t = __fpga_ld32(c + 12) # L:C_MT
    return 0 if t == 0
    capa = __fpga_ld32(t + 4) # L:MT_CAPA
    p = __fpga_ld32(t + 8) # L:MT_ROWS
    e = p + capa * 8 # L:MT_ENTRY
    while p < e
      if __fpga_ld32(p) < 4294967295 # L:MT_EMPTY
        v = __fpga_and(__fpga_ld32(p + 4), -4) # 下位 2bit は可視性 (VIS_MASK)
        __fpga_gc_mark(v) if v > 0
      end
      p += 8 # L:MT_ENTRY
    end
    __fpga_ld32(t + 0) # L:MT_COUNT
  end

  # C: src/class.c mrb_gc_free_mt
  def __fpga_gc_free_mt(c)
    t = __fpga_ld32(c + 12) # L:C_MT
    return if t == 0
    __fpga_free(__fpga_ld32(t + 8)) # L:MT_ROWS
    __fpga_free(t)
  end

  # C: src/hash.c mrb_gc_mark_hash
  def __fpga_gc_mark_hash(h)
    size = __fpga_h_size(h)
    return 0 if size == 0
    ea = __fpga_h_ea(h)
    capa = __fpga_h_ea_capa(h)
    k = 0
    seen = 0
    while k < capa && seen < size
      e = ea + k * 32 # L:HASH_ENTRY
      unless __fpga_tag(__fpga_ldv(e)) == 6 # L:TAG_UNDEF 消した行
        __fpga_gc_mark_value(__fpga_ldv(e))
        __fpga_gc_mark_value(__fpga_ldv(e + 16)) # L:HE_VAL
        seen += 1
      end
      k += 1
    end
    size * 2
  end

  # C: src/range.c mrb_gc_mark_range
  def __fpga_gc_mark_range(r)
    return 0 if __fpga_and(__fpga_ld32(r + 4), 4096) == 0 # L:H_FLAGS L:RANGE_INITIALIZED_FLAG (flags の bit 0 は語の 1 << 12)
    e = __fpga_ld32(r + 8) # L:RG_EDGES
    __fpga_gc_mark_value(__fpga_ldv(e))
    __fpga_gc_mark_value(__fpga_ldv(e + 16)) # L:VALUE
    2
  end

  # 値の領域 (REnv の stack、RArray の ptr) の n 個に印を付ける
  # C: src/gc.c gc_mark_children
  def __fpga_gc_mark_values(p, n)
    k = 0
    while k < n
      __fpga_gc_mark_value(__fpga_ldv(p + k * 16)) # L:VALUE
      k += 1
    end
  end

  # C: src/gc.c gc_mark_children
  def __fpga_gc_mark_children(obj)
    children = 0
    f = __fpga_ld32(obj + 4) # L:H_FLAGS
    tt = __fpga_and(f, 255)
    __fpga_st32(obj + 4, __fpga_or(__fpga_and(f, -1793), 1024)) # L:H_FLAGS paint_black (GC_BLACK << 8)
    __fpga_gc_mark(__fpga_ld32(obj + 0)) # L:H_CLASS
    if tt == 16 # L:TT_PROC 一番多いので先に見る (C は switch)
      __fpga_gc_mark(__fpga_ld32(obj + 24)) # L:P_UPPER
      __fpga_gc_mark(__fpga_ld32(obj + 16)) # L:P_ENV
      __fpga_gc_mark(__fpga_ld32(obj + 20)) # L:P_TCLASS e.env と e.target_class は C では同じ共用体 (D135)
      return 2 if __fpga_image(1109) == 0 # L:IMG_gc_giv_proc
      return 2 + (__fpga_gc_giv_p(obj) ? __fpga_gc_mark_giv(obj) : 0)
    end
    children += __fpga_gc_mark_giv(obj) if __fpga_gc_giv_p(obj)
    if tt == 15 # L:TT_ICLASS
      children += __fpga_gc_mark_mt(obj) if __fpga_and(f, 1073741824) > 0 # L:CLASS_IS_ORIGIN
      __fpga_gc_mark(__fpga_ld32(obj + 8)) # L:C_SUPER
      children += 1
    elsif tt == 9 || tt == 10 || tt == 11 # L:TT_CLASS L:TT_MODULE L:TT_SCLASS
      __fpga_gc_mark(__fpga_ld32(obj + 8)) # L:C_SUPER
      children += __fpga_gc_mark_mt(obj)
      children += 1
      __fpga_gc_mark(__fpga_ld32(obj + 28)) # L:C_OUTER mruby は __outer__ と __attached__ を iv に置く (D135)
      children += __fpga_gc_mark_iv(obj)
    elsif tt == 8 || tt == 13 # L:TT_OBJECT L:TT_CDATA
      children += __fpga_gc_mark_iv(obj)
    elsif tt == 20 # L:TT_ENV
      len = __fpga_and(__fpga_shr(f, 12), 255) # L:H_FLAGS_SHIFT MRB_ENV_LEN
      __fpga_gc_mark_values(__fpga_ld32(obj + 8), len) # L:E_STACK
      if __fpga_and(f, 134217728) > 0 # L:ENV_SVAR the escaped scope's special-variable container, one slot past the locals
        __fpga_gc_mark_value(__fpga_ldv(__fpga_ld32(obj + 8) + len * 16)) # L:E_STACK L:VALUE
      else
        c = __fpga_ld32(obj + 12) # L:E_CXT
        if c > 0 && (c == __fpga_image(1)) == false && __fpga_ld32(c + 16) > 0 # L:IMG_root_c L:CTX_CIBASE
          # the owning frame's container is kept alive through the env (what the detach in a teardown will carry)
          base = __fpga_ld32(c + 16) # L:CTX_CIBASE
          ci = __fpga_ld32(c + 12) # L:CTX_CI
          while true
            if __fpga_ld32(ci + 24) == obj # L:CI_U
              sv = __fpga_ci_svar(c, ci)
              if sv == 0 && (ci == base) == false
                sv = __fpga_svar_frame_container(c, ci)
                __fpga_st32(__fpga_ld32(c + 24) + __fpga_shr(ci - base, 6) * 4, sv) if sv > 0 && __fpga_ld32(c + 24) > 0 # L:CTX_SVARS
              end
              __fpga_gc_mark(sv)
              children += 1
              break
            end
            break if ci == base
            ci -= 64 # L:CI_SIZE
          end
        end
      end
      children += len
    elsif tt == 17 || tt == 22 # L:TT_ARRAY L:TT_STRUCT
      len = __fpga_ld32(obj + 8) # L:A_LEN
      __fpga_gc_mark_values(__fpga_ld32(obj + 16), len) # L:A_PTR
      children += len
    elsif tt == 21 # L:TT_FIBER
      c = __fpga_ld32(obj + 8) # L:FB_CXT
      if c > 0 && (__fpga_ld32(c + 28) == 5) == false # L:CTX_STATUS L:FIBER_TERMINATED
        __fpga_mark_context(c)
        ci = __fpga_ld32(c + 12) # L:CTX_CI
        children += __fpga_shr(ci - __fpga_ld32(c + 16), 6) + 1 if __fpga_ld32(c + 16) > 0 # L:CTX_CIBASE mark closure (CI_SIZE の 64 は 6 bit)
      end
    elsif tt == 12 # L:TT_HASH
      children += __fpga_gc_mark_iv(obj)
      children += __fpga_gc_mark_hash(obj)
    elsif tt == 19 # L:TT_RANGE
      children += __fpga_gc_mark_range(obj)
    elsif tt == 24 # L:TT_BREAK
      __fpga_gc_mark_value(__fpga_ldv(obj + 16)) # L:BRK_VAL
      children += 1
    elsif tt == 14 # L:TT_EXCEPTION
      children += __fpga_gc_mark_iv(obj)
      if __fpga_ld32(obj + 8) > 0 # L:EX_MESG
        __fpga_gc_mark(__fpga_ld32(obj + 8))
        children += 1
      end
      if __fpga_ld32(obj + 12) > 0 # L:EX_BACKTRACE
        __fpga_gc_mark(__fpga_ld32(obj + 12))
        children += 1
      end
    elsif tt == 28 # L:TT_BACKTRACE
      children += __fpga_ld32(obj + 8) # L:BT_LEN
    elsif tt == 30 # L:TT_SVAR
      slots = __fpga_ld32(obj + 8) # L:SV_SLOTS (NULL only in the window svar_new leaves)
      if slots > 0
        __fpga_gc_mark_values(slots, 2) # L:MRB_SVAR_MAX
        children += 2 # L:MRB_SVAR_MAX
      end
    end
    children
  end

  # C: include/mruby/internal.h mrb_ci_nregs
  def __fpga_ci_nregs(ci)
    n = __fpga_ld32(ci + 28) # L:CI_ARGC 窓に広げた本当の引数の数 (D12)
    n += 1 if __fpga_and(__fpga_ld8(ci + 0), 16) > 0 # L:CI_N L:CI_KW_BIT
    nregs = n + 2 # ci_bidx + 1
    pr = __fpga_ld32(ci + 8) # L:CI_PROC
    if pr > 0 && __fpga_and(__fpga_ld32(pr + 12), 3) == 0 # L:P_FLAGS L:PROC_IREP
      ir = __fpga_ld32(pr + 8) # L:P_BODY
      if ir > 0
        rn = __fpga_u16(ir + 2) # L:I_NREGS
        nregs = rn if rn > nregs
      end
    end
    nregs
  end

  # C: src/gc.c mark_context_stack
  def __fpga_mark_context_stack(c)
    stbase = __fpga_ld32(c + 4) # L:CTX_STBASE
    return if stbase == 0
    stend = __fpga_ld32(c + 8) # L:CTX_STEND
    ci = __fpga_ld32(c + 12) # L:CTX_CI
    e = 0
    if ci > 0
      stack = __fpga_ld32(ci + 16) # L:CI_STACK
      e = __fpga_shr(stack - stbase, 4) if stack > 0 # VALUE の 16 バイトは 4 bit
      e += __fpga_ci_nregs(ci)
    end
    e = __fpga_shr(stend - stbase, 4) if stbase + e * 16 > stend # L:VALUE
    i = 0
    while i < e
      __fpga_gc_mark_value(__fpga_ldv(stbase + i * 16)) # L:VALUE
      i += 1
    end
    __fpga_fill(stbase + e * 16, 0, stend - (stbase + e * 16)) # L:VALUE SET_NIL_VALUE を stend まで (D81)
  end

  # C: src/gc.c mark_context
  def __fpga_mark_context(c)
    while true
      return if __fpga_ld32(c + 28) == 5 # L:CTX_STATUS MRB_FIBER_TERMINATED
      __fpga_mark_context_stack(c)
      cibase = __fpga_ld32(c + 16) # L:CTX_CIBASE
      if cibase > 0
        ci = cibase
        top = __fpga_ld32(c + 12) # L:CTX_CI
        while ci <= top
          __fpga_gc_mark(__fpga_ld32(ci + 8)) # L:CI_PROC
          __fpga_gc_mark(__fpga_ld32(ci + 24)) # L:CI_U ci->u.target_class
          ci += 64 # L:CI_SIZE
        end
        svars = __fpga_ld32(c + 24) # L:CTX_SVARS the frames' special variables, kept beside them
        if svars > 0
          i = 0
          while i <= __fpga_shr(top - cibase, 6) # L:CI_SIZE (64 は 6 bit)
            __fpga_gc_mark(__fpga_ld32(svars + i * 4))
            i += 1
          end
        end
      end
      __fpga_gc_mark(__fpga_ld32(c + 32)) # L:CTX_FIB
      c = __fpga_ld32(c + 0) # L:CTX_PREV
      return if c == 0
    end
  end

  # 4 つの queue の task の stack (生きている所の上は nil で埋める)、ci の proc と target_class、self、result、raise、name。
  # task の Fiber.current の物 (c->fib) と、slice が止まった fiber (parked、その resumer は fiber の mark が辿る)
  # C: mrbgems/mruby-task/src/task.c mrb_task_mark_all
  def __fpga_task_mark_all
    mt = __fpga_image(1104) # L:IMG_task_main_task
    if mt > 0
      __fpga_gc_mark_value(__fpga_ldv(mt + 40)) # L:TK_SELF
      __fpga_gc_mark_value(__fpga_ldv(mt + 56)) # L:TK_RESULT
      __fpga_gc_mark_value(__fpga_ldv(mt + 16)) # L:TK_NAME
    end
    return if __fpga_image(1097) == 0 && __fpga_image(1098) == 0 && __fpga_image(1099) == 0 && __fpga_image(1100) == 0 # L:IMG_task_q_dormant L:IMG_task_q_ready L:IMG_task_q_waiting L:IMG_task_q_suspended
    qi = 0
    while qi < 4
      t = __fpga_image(1097 + qi) # L:IMG_task_q_dormant
      while t > 0
        c = t + 72 # L:TK_C
        stbase = __fpga_ld32(c + 4) # L:CTX_STBASE
        if stbase > 0
          ci = __fpga_ld32(c + 12) # L:CTX_CI
          e = 0
          if ci > 0
            stack = __fpga_ld32(ci + 16) # L:CI_STACK
            e = __fpga_shr(stack - stbase, 4) if stack > 0 # VALUE の 16 バイトは 4 bit
            e += __fpga_ci_nregs(ci)
          end
          stend = __fpga_ld32(c + 8) # L:CTX_STEND
          e = __fpga_shr(stend - stbase, 4) if stbase + e * 16 > stend # L:VALUE
          i = 0
          while i < e
            __fpga_gc_mark_value(__fpga_ldv(stbase + i * 16)) # L:VALUE
            i += 1
          end
          __fpga_fill(stbase + e * 16, 0, stend - (stbase + e * 16)) # L:VALUE SET_NIL_VALUE を stend まで (D81)
        end
        cibase = __fpga_ld32(c + 16) # L:CTX_CIBASE
        top = __fpga_ld32(c + 12) # L:CTX_CI
        if cibase > 0 && top > 0
          ci = cibase
          while ci <= top
            __fpga_gc_mark(__fpga_ld32(ci + 8)) if __fpga_ld32(ci + 8) > 0 # L:CI_PROC L:CI_PROC
            sv = __fpga_ci_svar(c, ci) # the frame's special variables
            __fpga_gc_mark(sv) if sv > 0
            __fpga_gc_mark(__fpga_ld32(ci + 24)) if __fpga_ld32(ci + 24) > 0 # L:CI_U L:CI_U ci->u.target_class
            ci += 64 # L:CI_SIZE
          end
        end
        __fpga_gc_mark(__fpga_ld32(c + 32)) # L:CTX_FIB
        parked = __fpga_ld32(t + 108) # L:TK_PARKED
        __fpga_gc_mark(__fpga_ld32(parked + 32)) if parked > 0 # L:CTX_FIB
        __fpga_gc_mark_value(__fpga_ldv(t + 40)) # L:TK_SELF
        __fpga_gc_mark_value(__fpga_ldv(t + 56)) # L:TK_RESULT
        __fpga_gc_mark(__fpga_ld32(t + 112)) if __fpga_ld32(t + 112) > 0 # L:TK_RAISE L:TK_RAISE
        __fpga_gc_mark_value(__fpga_ldv(t + 16)) # L:TK_NAME
        t = __fpga_ld32(t + 0) # L:TK_NEXT
      end
      qi += 1
    end
  end

  # --- khash.h (gcroot と giv の表の型。key と値は 4 バイト、KHASH_INITIAL_SIZE 16 (D26) なので小さい表 (n_buckets 0) には入らない)。
  # h: {data (u32), n_buckets (u32), size (u32)}。data = [keys][vals][flags (2bit ずつ: 空き 2、消した 1)]
  # C: include/mruby/khash.h KHASH_DEFINE
  def __fpga_kh_alloc(h, n)
    p = __fpga_malloc(n * 8 + __fpga_shr(n, 2))
    __fpga_st32(h + 0, p)
    __fpga_st32(h + 4, n)
    __fpga_st32(h + 8, 0)
    __fpga_fill(p + n * 8, 170, __fpga_shr(n, 2)) # kh__clear_flags (0xaa)
  end

  # C: include/mruby/khash.h kh_init_data
  def __fpga_kh_init_data(h, size)
    size = 8 if size < 8 # KHASH_MIN_SIZE
    size -= 1
    size = __fpga_or(size, __fpga_shr(size, 1))
    size = __fpga_or(size, __fpga_shr(size, 2))
    size = __fpga_or(size, __fpga_shr(size, 4))
    size = __fpga_or(size, __fpga_shr(size, 8))
    size = __fpga_or(size, __fpga_shr(size, 16))
    size += 1 # khash_power2
    __fpga_kh_alloc(h, size)
  end

  # C: include/mruby/khash.h kh_init_size
  def __fpga_kh_init_size(size)
    h = __fpga_calloc(1, 12)
    __fpga_kh_init_data(h, size)
    h
  end

  # C: include/mruby/khash.h kh_init
  def __fpga_kh_init
    __fpga_kh_init_size(16) # KHASH_INITIAL_SIZE (D26)
  end

  # key の hash (gcroot_hash_func と giv_hash_func: mrb_int_hash_func に key >> 4)
  # C: src/gc.c gcroot_hash_func
  def __fpga_kh_hash(key)
    x = __fpga_shr(key, 4)
    __fpga_and(__fpga_xor(__fpga_xor(x, __fpga_shl(x, 2)), __fpga_shr(x, 2)), 4294967295)
  end

  # 位置 i の flags の bit (empty 2、del 1) が立っているか
  #: %a{place:microcode} (Integer flags, Integer i, Integer bit) -> bool
  # C: include/mruby/khash.h __ac_isempty
  def __fpga_kh_flag(flags, i, bit)
    __fpga_and(__fpga_ld8(flags + __fpga_shr(i, 2)), __fpga_shl(bit, __fpga_and(i, 3) * 2)) > 0
  end

  # 無ければ n_buckets (kh_end)
  # C: include/mruby/khash.h kh_get
  def __fpga_kh_get(h, key)
    n = __fpga_ld32(h + 4)
    data = __fpga_ld32(h + 0)
    flags = data + n * 8
    k = __fpga_and(__fpga_kh_hash(key), n - 1)
    step = 0
    probes = n
    while __fpga_kh_flag(flags, k, 2) == false && probes > 0
      probes -= 1
      return k if __fpga_kh_flag(flags, k, 1) == false && __fpga_ld32(data + k * 4) == key
      step += 1
      k = __fpga_and(k + step, n - 1)
    end
    n
  end

  # n 個の新しい表へ、古い表の生きている行を移す (kh__alloc が h を新しい空の表にする。移す間は確保しない)
  # C: include/mruby/khash.h KHASH_DEFINE
  def __fpga_kh_rebuild(h, new_n)
    n = __fpga_ld32(h + 4)
    old = __fpga_ld32(h + 0)
    __fpga_kh_alloc(h, new_n)
    data = __fpga_ld32(h + 0)
    oflags = old + n * 8
    size = 0
    i = 0
    while i < n
      unless __fpga_kh_flag(oflags, i, 3)
        key = __fpga_ld32(old + i * 4)
        k = __fpga_and(__fpga_kh_hash(key), new_n - 1)
        step = 0
        while __fpga_kh_flag(data + new_n * 8, k, 2) == false
          step += 1
          k = __fpga_and(k + step, new_n - 1)
        end
        __fpga_kh_insert(data, new_n, k, key)
        __fpga_st32(data + new_n * 4 + k * 4, __fpga_ld32(old + n * 4 + i * 4))
        size += 1
      end
      i += 1
    end
    __fpga_st32(h + 8, size)
    __fpga_free(old)
  end

  # C: include/mruby/khash.h KHASH_DEFINE
  def __fpga_kh_insert(data, n, k, key)
    __fpga_st32(data + k * 4, key)
    fp = data + n * 8 + __fpga_shr(k, 2)
    __fpga_st8(fp, __fpga_and(__fpga_ld8(fp), __fpga_xor(__fpga_shl(3, __fpga_and(k, 3) * 2), 255)))
  end

  # C: include/mruby/khash.h kh_resize
  def __fpga_kh_resize(h, new_n)
    new_n = 8 if new_n < 8 # KHASH_MIN_SIZE
    new_n -= 1
    new_n = __fpga_or(new_n, __fpga_shr(new_n, 1))
    new_n = __fpga_or(new_n, __fpga_shr(new_n, 2))
    new_n = __fpga_or(new_n, __fpga_shr(new_n, 4))
    new_n = __fpga_or(new_n, __fpga_shr(new_n, 8))
    new_n = __fpga_or(new_n, __fpga_shr(new_n, 16))
    new_n += 1
    __fpga_kh_rebuild(h, new_n)
  end

  # 位置 k に戻り (ret << 32 | k): ret は 0 (既にある)、1 (空きに入れた)、2 (消した所に入れた)。C の int *ret の代わり
  # C: include/mruby/khash.h kh_put
  def __fpga_kh_put(h, key)
    n = __fpga_ld32(h + 4)
    __fpga_kh_resize(h, n * 2) if __fpga_ld32(h + 8) >= n - __fpga_shr(n, 3) # KH_UPPER_BOUND
    while true
      n = __fpga_ld32(h + 4)
      data = __fpga_ld32(h + 0)
      flags = data + n * 8
      step = 0
      probes = n
      k = __fpga_and(__fpga_kh_hash(key), n - 1)
      del_k = n
      while __fpga_kh_flag(flags, k, 2) == false && probes > 0
        probes -= 1
        if __fpga_kh_flag(flags, k, 1) == false
          return k if __fpga_ld32(data + k * 4) == key
        elsif del_k == n
          del_k = k
        end
        step += 1
        k = __fpga_and(k + step, n - 1)
      end
      if (del_k == n) == false
        __fpga_kh_insert(data, n, del_k, key)
        __fpga_st32(h + 8, __fpga_ld32(h + 8) + 1)
        return 2 * 4294967296 + del_k
      elsif __fpga_kh_flag(flags, k, 2) == false
        __fpga_kh_resize(h, n)
      else
        __fpga_kh_insert(data, n, k, key)
        __fpga_st32(h + 8, __fpga_ld32(h + 8) + 1)
        return 4294967296 + k
      end
    end
  end

  # C: include/mruby/khash.h kh_del
  def __fpga_kh_del(h, x)
    n = __fpga_ld32(h + 4)
    fp = __fpga_ld32(h + 0) + n * 8 + __fpga_shr(x, 2)
    __fpga_st8(fp, __fpga_or(__fpga_ld8(fp), __fpga_shl(1, __fpga_and(x, 3) * 2)))
    __fpga_st32(h + 8, __fpga_ld32(h + 8) - 1)
  end

  # 位置 k の値の語の番地 (kh_value)
  # C: include/mruby/khash.h kh_val
  def __fpga_kh_val_at(h, k)
    __fpga_ld32(h + 0) + __fpga_ld32(h + 4) * 4 + k * 4
  end

  # C: src/gc.c mark_gc_roots
  def __fpga_mark_gc_roots
    h = __fpga_image(20) # L:IMG_gc_root
    return if h == 0
    n = __fpga_ld32(h + 4)
    data = __fpga_ld32(h + 0)
    k = 0
    while k < n
      __fpga_gc_mark(__fpga_ld32(data + k * 4)) if __fpga_kh_flag(data + n * 8, k, 3) == false
      k += 1
    end
  end

  # C: src/gc.c mrb_gc_register
  def __fpga_gc_register(obj)
    return unless __fpga_tag(obj) == 7 # L:TAG_OBJ mrb_immediate_p
    ai = __fpga_gc_arena_save
    __fpga_gc_protect_value(obj)
    h = __fpga_image(20) # L:IMG_gc_root
    if h == 0
      h = __fpga_kh_init
      __fpga_st32(20 * 4, h) # L:IMG_gc_root L:WORD
    end
    r = __fpga_kh_put(h, __fpga_addr(obj))
    vp = __fpga_kh_val_at(h, __fpga_and(r, 4294967295))
    if __fpga_shr(r, 32) > 0
      __fpga_st32(vp, 1)
    else
      __fpga_st32(vp, __fpga_ld32(vp) + 1)
    end
    __fpga_gc_arena_restore(ai)
  end

  # C: src/gc.c mrb_gc_unregister
  def __fpga_gc_unregister(obj)
    return unless __fpga_tag(obj) == 7 # L:TAG_OBJ mrb_immediate_p
    h = __fpga_image(20) # L:IMG_gc_root
    return if h == 0
    k = __fpga_kh_get(h, __fpga_addr(obj))
    return if k == __fpga_ld32(h + 4)
    vp = __fpga_kh_val_at(h, k)
    __fpga_st32(vp, __fpga_ld32(vp) - 1)
    __fpga_kh_del(h, k) if __fpga_ld32(vp) == 0
  end

  # C: src/gc.c is_minor_gc
  def __fpga_minor_gc_p
    __fpga_image(1062) > 0 && __fpga_image(1063) == 0 # L:IMG_gc_generational L:IMG_gc_full
  end

  # C: src/gc.c root_scan_phase
  def __fpga_root_scan_phase
    unless __fpga_minor_gc_p
      __fpga_st32(1049 * 4, 0) # L:IMG_gc_gray_stack_top L:WORD
      __fpga_st32(1050 * 4, 0) # L:IMG_gc_gray_overflow L:WORD
      __fpga_st32(1150 * 4, 0) # L:IMG_gc_gray_rescan L:WORD
    end
    __fpga_gc_mark_gv
    __fpga_mark_gc_roots
    i = 0
    e = __fpga_image(1074) # L:IMG_gc_arena_idx
    while i < e
      __fpga_gc_mark(__fpga_ld32(__fpga_image(1072) + i * 4)) # L:IMG_gc_arena
      i += 1
    end
    i = 5 # L:IMG_object_class mrb->object_class から kernel_module まで (組み込みのクラス)
    while i <= 19 # L:IMG_kernel_module
      __fpga_gc_mark(__fpga_image(i))
      i += 1
    end
    __fpga_gc_mark(__fpga_image(1078)) # L:IMG_eException_class
    __fpga_gc_mark(__fpga_image(1079)) # L:IMG_eStandardError_class
    __fpga_gc_mark(__fpga_image(4)) # L:IMG_top_self
    __fpga_gc_mark(__fpga_image(3)) # L:IMG_exc
    __fpga_mark_context(__fpga_image(0)) # L:IMG_c
    __fpga_mark_context(__fpga_image(1)) if (__fpga_image(1) == __fpga_image(0)) == false # L:IMG_root_c
    __fpga_task_mark_all
  end

  # C: src/gc.c gray_pending
  def __fpga_gray_pending
    __fpga_image(1050) > 0 || __fpga_image(1150) > 0 # L:IMG_gc_gray_overflow L:IMG_gc_gray_rescan
  end

  # 灰色の物を積み直す。stack が埋まったらその page を覚え、次はそこから続ける
  # C: src/gc.c gc_gray_rescan
  def __fpga_gc_gray_rescan
    page = __fpga_image(1150) # L:IMG_gc_gray_rescan
    if page == 0
      return if __fpga_image(1050) == 0 # L:IMG_gc_gray_overflow
      __fpga_st32(1050 * 4, 0) # L:IMG_gc_gray_overflow L:WORD
      page = __fpga_image(21) # L:IMG_gc_heaps
    end
    while page > 0
      k = 0
      while k < 128 # L:MRB_HEAP_PAGE_SIZE
        p = page + 16 + k * 64 # L:HP_OBJECTS L:SLOT
        if __fpga_gc_color(p) == 0 && (__fpga_and(__fpga_ld32(p + 4), 255) == 4) == false # L:H_FLAGS L:TT_FREE
          if __fpga_image(1049) >= 256 # L:IMG_gc_gray_stack_top L:MRB_GRAY_STACK_SIZE
            __fpga_st32(1150 * 4, page) # L:IMG_gc_gray_rescan L:WORD
            return
          end
          __fpga_st32((25 + __fpga_image(1049)) * 4, p) # L:IMG_gc_gray_stack L:IMG_gc_gray_stack_top L:WORD
          __fpga_st32(1049 * 4, __fpga_image(1049) + 1) # L:IMG_gc_gray_stack_top L:WORD
        end
        k += 1
      end
      page = __fpga_ld32(page + 4) # L:HP_NEXT
    end
    __fpga_st32(1150 * 4, 0) # L:IMG_gc_gray_rescan L:WORD
  end

  # C: src/gc.c gc_mark_gray_list
  def __fpga_gc_mark_gray_list
    while true
      while __fpga_image(1049) > 0 # L:IMG_gc_gray_stack_top
        top = __fpga_image(1049) - 1 # L:IMG_gc_gray_stack_top
        __fpga_st32(1049 * 4, top) # L:IMG_gc_gray_stack_top L:WORD
        __fpga_gc_mark_children(__fpga_image(25 + top)) # L:IMG_gc_gray_stack
      end
      return unless __fpga_gray_pending
      __fpga_gc_gray_rescan
    end
  end

  # C: src/gc.c incremental_marking_phase
  def __fpga_incremental_marking_phase(limit)
    tried = 0
    while tried < limit
      if __fpga_image(1049) > 0 # L:IMG_gc_gray_stack_top
        top = __fpga_image(1049) - 1 # L:IMG_gc_gray_stack_top
        __fpga_st32(1049 * 4, top) # L:IMG_gc_gray_stack_top L:WORD
        tried += __fpga_gc_mark_children(__fpga_image(25 + top)) # L:IMG_gc_gray_stack
      elsif __fpga_gray_pending
        __fpga_gc_gray_rescan
        break if __fpga_image(1049) == 0 # L:IMG_gc_gray_stack_top
      else
        break
      end
    end
    tried
  end

  # 前もって作った例外 (nomem_err ほか) を、黒にして iv と backtrace を捨てる (mesg は残す)
  # C: src/gc.c clear_error_object
  def __fpga_clear_error_object(obj)
    return if obj == 0
    return unless __fpga_is_white(obj)
    __fpga_gc_paint(obj, 4) # L:GC_BLACK paint_black
    __fpga_gc_mark(__fpga_ld32(obj + 0)) # L:H_CLASS
    __fpga_gc_free_iv(obj)
    __fpga_st32(obj + 60, 0) # L:IV err->iv = NULL
    __fpga_gc_mark(__fpga_ld32(obj + 8)) # L:EX_MESG
    __fpga_st32(obj + 12, 0) # L:EX_BACKTRACE
  end

  # C: src/gc.c final_marking_phase
  def __fpga_final_marking_phase
    i = 0
    e = __fpga_image(1074) # L:IMG_gc_arena_idx
    while i < e
      __fpga_gc_mark(__fpga_ld32(__fpga_image(1072) + i * 4)) # L:IMG_gc_arena
      i += 1
    end
    __fpga_gc_mark_gv
    __fpga_mark_gc_roots
    __fpga_mark_context(__fpga_image(0)) # L:IMG_c
    __fpga_mark_context(__fpga_image(1)) if (__fpga_image(0) == __fpga_image(1)) == false # L:IMG_c L:IMG_root_c
    __fpga_task_mark_all
    __fpga_gc_mark(__fpga_image(3)) # L:IMG_exc
    __fpga_gc_mark_gray_list # 使っている例外の iv を、下で捨てる前に辿る
    __fpga_clear_error_object(__fpga_image(1080)) # L:IMG_nomem_err
    __fpga_clear_error_object(__fpga_image(1081)) # L:IMG_stack_err
    __fpga_gc_mark_gray_list
  end

  # C: src/gc.c prepare_incremental_sweep
  def __fpga_prepare_incremental_sweep
    __fpga_st32(1056 * 4, 2) # L:IMG_gc_state L:MRB_GC_STATE_SWEEP L:WORD
    __fpga_st32(23 * 4, 0) # L:IMG_gc_sweeps L:WORD
    __fpga_st32(1052 * 4, __fpga_image(1051)) # L:IMG_gc_live_after_mark L:IMG_gc_live L:WORD
  end

  # Proc の本体が Binding の局所変数の置き場の irep (MRB_ISEQ_NO_FREE、mruby_binding.rb) ならその番地、ほかは 0。
  # 参照の数を数えて返すのはこの irep だけ (D130)
  # C: none (D130)
  def __fpga_lvspace_irep(p)
    return 0 if __fpga_and(__fpga_ld32(p + 12), 8195) > 0 # L:P_FLAGS PROC_IREP でない (下の 2bit) か L:PROC_ALIAS (8192)
    irep = __fpga_ld32(p + 8) # L:P_BODY
    irep > 0 && __fpga_and(__fpga_ld32(irep + 48), 256) > 0 ? irep : 0 # L:I_REFCNT (語の下から 2 つ目の byte が I_FLAGS、MRB_ISEQ_NO_FREE)
  end

  # C: src/state.c mrb_irep_incref (D130)
  def __fpga_irep_incref(irep)
    __fpga_st32(irep + 48, __fpga_ld32(irep + 48) + 65536) # L:I_REFCNT
  end

  # C: src/state.c mrb_irep_decref (D130)
  def __fpga_irep_decref(irep)
    w = __fpga_ld32(irep + 48) - 65536 # L:I_REFCNT
    __fpga_st32(irep + 48, w) # L:I_REFCNT
    return if w >= 65536
    __fpga_const_cache_clear # mrb_const_cache_forget_irep (その irep の行だけでなく全部)
    __fpga_free(__fpga_ld32(irep + 52)) # L:I_LV mrb_irep_free
    __fpga_free(irep)
  end

  # 生きている枠の中身を解放する。tt を FREE にする
  # C: src/gc.c obj_free
  def __fpga_obj_free(obj)
    __fpga_gc_free_giv(obj) if __fpga_image(1110) > 0 && __fpga_gc_giv_p(obj) # L:IMG_giv
    f = __fpga_ld32(obj + 4) # L:H_FLAGS
    tt = __fpga_and(f, 255)
    if tt == 17 || tt == 22 # L:TT_ARRAY L:TT_STRUCT 多い型から見る
      __fpga_free(__fpga_ld32(obj + 16)) unless __fpga_ld32(obj + 16) == obj + 32 # L:A_PTR L:A_EMBED_AT
    elsif tt == 18 # L:TT_STRING
      __fpga_free(__fpga_ld32(obj + 16)) unless __fpga_ld32(obj + 16) == obj + 24 # L:S_PTR L:S_EMBED_AT mrb_gc_free_str
    elsif tt == 20 # L:TT_ENV
      __fpga_free(__fpga_ld32(obj + 8)) if __fpga_ld32(obj + 12) == 0 # L:E_STACK L:E_CXT !MRB_ENV_ONSTACK_P
    elsif tt == 16 # L:TT_PROC
      irep = __fpga_lvspace_irep(obj)
      __fpga_irep_decref(irep) if irep > 0
    elsif tt == 8 || tt == 14 # L:TT_OBJECT L:TT_EXCEPTION
      __fpga_gc_free_iv(obj)
    elsif tt == 9 || tt == 10 || tt == 11 # L:TT_CLASS L:TT_MODULE L:TT_SCLASS
      __fpga_gc_free_mt(obj)
      __fpga_gc_free_iv(obj)
      __fpga_mcache_clear # mrb_mc_clear_by_class (D90)
      __fpga_const_cache_clear # C には無い。表と一緒に消えた定数の値を、行が指したままにしない
    elsif tt == 15 # L:TT_ICLASS
      __fpga_gc_free_mt(obj) if __fpga_and(f, 1073741824) > 0 # L:CLASS_IS_ORIGIN
      __fpga_mcache_clear # mrb_mc_clear_by_class (D90)
    elsif tt == 12 # L:TT_HASH
      __fpga_gc_free_iv(obj)
      __fpga_h_free_table(obj)
    elsif tt == 19 # L:TT_RANGE
      __fpga_free(__fpga_ld32(obj + 8)) # L:RG_EDGES mrb_gc_free_range
    elsif tt == 13 # L:TT_CDATA
      t = __fpga_ld32(obj + 8) # L:D_TYPE
      __fpga_data_dfree(t, __fpga_ld32(obj + 12)) if t > 0 # L:D_DATA d->type && d->type->dfree
      __fpga_gc_free_iv(obj)
    elsif tt == 28 # L:TT_BACKTRACE
      __fpga_free(__fpga_ld32(obj + 12)) # L:BT_LOCATIONS (irep は参照の数を数えない、D130)
    elsif tt == 30 # L:TT_SVAR
      __fpga_free(__fpga_ld32(obj + 8)) # L:SV_SLOTS
    elsif tt == 21 # L:TT_FIBER
      __fpga_fiber_free(obj)
    end
    if __fpga_image(1111) > 0 # L:IMG_gc_stress MRB_GC_STRESS && MRB_DEBUG (D87)
      __fpga_fill(obj, 255, 64) # L:SLOT memset(obj, -1, sizeof(RVALUE))
      __fpga_gc_paint(obj, 3) # L:GC_WHITES paint_white
      f = __fpga_ld32(obj + 4) # L:H_FLAGS
      tt = 255
    end
    __fpga_st32(obj + 4, f - tt + 4) # L:H_FLAGS L:TT_FREE obj->tt = MRB_TT_FREE
  end

  # C: src/gc.c incremental_sweep_phase
  def __fpga_incremental_sweep_phase(limit)
    prev = __fpga_image(23) # L:IMG_gc_sweeps
    page = prev > 0 ? __fpga_ld32(prev + 4) : __fpga_image(21) # L:HP_NEXT L:IMG_gc_heaps
    tried = 0
    white = __fpga_shl(__fpga_image(1059), 8) # L:IMG_gc_current_white_part L:H_COLOR_SHIFT
    other = __fpga_xor(white, 768) # other_white_part (768 は GC_WHITES << 8)
    minor = __fpga_minor_gc_p
    generational = __fpga_image(1062) > 0 # L:IMG_gc_generational
    while page > 0 && tried < limit
      freed = 0
      dead_slot = true
      head = __fpga_ld32(page + 0) # L:HP_FREELIST ページの間は局所変数に持ち、終わりに書く (解放の間に確保は無い)
      p = page + 16 # L:HP_OBJECTS
      e = p + 128 * 64 # L:MRB_HEAP_PAGE_SIZE L:SLOT
      if minor && __fpga_and(__fpga_ld32(page + 12), 1) > 0 # L:HP_FLAGS L:HP_OLD skip a slot which doesn't contain any young object
        dead_slot = false
        e = p
      end
      while p < e
        f = __fpga_ld32(p + 4) # L:H_FLAGS
        unless __fpga_and(f, 255) == 4 # L:TT_FREE
          if __fpga_and(f, other) > 0 # is_dead
            __fpga_obj_free(p)
            __fpga_st32(p + 8, head) # L:FREE_NEXT p->as.free.next = page->freelist
            head = p
            freed += 1
          else
            __fpga_st32(p + 4, __fpga_or(__fpga_and(f, -1793), white)) unless generational # L:H_FLAGS paint_partial_white next gc target
            dead_slot = false
          end
        end
        p += 64 # L:SLOT
      end
      __fpga_st32(page + 0, head) # L:HP_FREELIST
      if dead_slot && __fpga_and(__fpga_ld32(page + 12), 2) == 0 # L:HP_FLAGS L:HP_REGION
        nxt = __fpga_ld32(page + 4) # L:HP_NEXT
        __fpga_st32(prev + 4, nxt) if prev > 0 # L:HP_NEXT
        __fpga_st32(21 * 4, __fpga_ld32(page + 4)) if __fpga_image(21) == page # L:IMG_gc_heaps L:HP_NEXT L:WORD
        __fpga_st32(1150 * 4, nxt) if __fpga_image(1150) == page # L:IMG_gc_gray_rescan L:WORD
        __fpga_free(page)
        page = nxt
      else
        old = __fpga_and(__fpga_ld32(page + 12), -2) # L:HP_FLAGS page->old = FALSE (bit 0 を消す)
        old = __fpga_or(old, 1) if minor && head == 0 # L:HP_OLD page->old = TRUE
        __fpga_st32(page + 12, old) # L:HP_FLAGS
        prev = page
        page = __fpga_ld32(page + 4) # L:HP_NEXT
      end
      tried += 128 # L:MRB_HEAP_PAGE_SIZE
      __fpga_st32(1051 * 4, __fpga_image(1051) - freed) # L:IMG_gc_live L:WORD
      __fpga_st32(1052 * 4, __fpga_image(1052) - freed) # L:IMG_gc_live_after_mark L:WORD
    end
    __fpga_st32(23 * 4, prev) # L:IMG_gc_sweeps L:WORD
    __fpga_st32(22 * 4, 0) # L:IMG_gc_free_heaps L:WORD free_heaps を作り直す
    pg = __fpga_image(21) # L:IMG_gc_heaps
    while pg > 0
      if __fpga_ld32(pg + 0) > 0 # L:HP_FREELIST
        __fpga_st32(pg + 8, __fpga_image(22)) # L:HP_FREE_NEXT L:IMG_gc_free_heaps
        __fpga_st32(22 * 4, pg) # L:IMG_gc_free_heaps L:WORD
      end
      pg = __fpga_ld32(pg + 4) # L:HP_NEXT
    end
    tried
  end

  # C: src/gc.c incremental_gc
  def __fpga_incremental_gc_phase(limit)
    state = __fpga_image(1056) # L:IMG_gc_state
    if state == 0 # L:MRB_GC_STATE_ROOT
      __fpga_root_scan_phase
      __fpga_st32(1056 * 4, 1) # L:IMG_gc_state L:MRB_GC_STATE_MARK L:WORD
      __fpga_st32(1059 * 4, __fpga_xor(__fpga_image(1059), 3)) # L:IMG_gc_current_white_part L:GC_WHITES L:WORD flip_white_part
      return 0
    elsif state == 1 # L:MRB_GC_STATE_MARK
      if __fpga_image(1049) > 0 || __fpga_gray_pending # L:IMG_gc_gray_stack_top
        return __fpga_incremental_marking_phase(limit)
      end
      __fpga_final_marking_phase
      __fpga_prepare_incremental_sweep
      return 0
    end
    tried = __fpga_incremental_sweep_phase(limit)
    __fpga_st32(1056 * 4, 0) if tried == 0 # L:IMG_gc_state L:MRB_GC_STATE_ROOT L:WORD
    tried
  end

  # run_to_root なら 1 周を終えるまで。そうでなければ limit まで
  # C: src/gc.c run_incremental
  def __fpga_run_incremental(limit, run_to_root)
    result = 0
    if run_to_root
      while true
        result += __fpga_incremental_gc_phase(limit)
        break if __fpga_image(1056) == 0 # L:IMG_gc_state L:MRB_GC_STATE_ROOT
      end
    else
      while result < limit
        result += __fpga_incremental_gc_phase(limit)
        break if __fpga_image(1056) == 0 # L:IMG_gc_state L:MRB_GC_STATE_ROOT
      end
    end
    result
  end

  # collecting を立てて回す (MRB_TRY / MRB_CATCH は写さない、D92)
  # C: src/gc.c gc_drive
  def __fpga_gc_drive(limit, run_to_root)
    was = __fpga_image(1064) # L:IMG_gc_collecting
    __fpga_st32(1064 * 4, 1) # L:IMG_gc_collecting L:WORD
    result = __fpga_run_incremental(limit, run_to_root)
    __fpga_st32(1064 * 4, was) # L:IMG_gc_collecting L:WORD
    result
  end

  # C: src/gc.c incremental_gc_finish
  def __fpga_incremental_gc_finish
    __fpga_gc_drive(4294967295, true) # SIZE_MAX (32bit)
  end

  # 1 回の GC の一歩 (limit まで)
  # C: src/gc.c incremental_gc_step
  def __fpga_incremental_gc_step
    ratio = __fpga_image(1058) # L:IMG_gc_step_ratio
    limit = 10 * ratio # GC_STEP_SIZE/100 * step_ratio
    limit = 4294967295 if limit > 4294967295
    sl = __fpga_image(1067) # L:IMG_gc_step_limit
    limit = sl if sl > 0 && limit > sl
    result = __fpga_gc_drive(limit, false)
    __fpga_gc_set_debt(__fpga_gc_debt - result)
    result
  end

  # 死んだ物を掃き、生きている物 (古い物も) を全部白に戻す
  # C: src/gc.c clear_all_old
  def __fpga_clear_all_old
    __fpga_incremental_gc_finish if __fpga_image(1063) > 0 # L:IMG_gc_full finish the half baked GC
    __fpga_st32(1062 * 4, 0) # L:IMG_gc_generational L:WORD
    __fpga_prepare_incremental_sweep
    __fpga_incremental_gc_finish
    __fpga_st32(1062 * 4, 1) # L:IMG_gc_generational L:WORD
    __fpga_st32(1049 * 4, 0) # L:IMG_gc_gray_stack_top L:WORD The gray objects have already been painted as white
    __fpga_st32(1050 * 4, 0) # L:IMG_gc_gray_overflow L:WORD
    __fpga_st32(1150 * 4, 0) # L:IMG_gc_gray_rescan L:WORD
  end

  # 1 周の終わりの勘定 (credit)。C は incremental_gc_run と mrb_full_gc に同じ 4 行を書き、firmware は 1 つの def にまとめた
  # C: src/gc.c incremental_gc_run
  def __fpga_gc_credit
    lam = __fpga_image(1052) # L:IMG_gc_live_after_mark
    credit = lam / 100 * __fpga_image(1057) - lam # L:IMG_gc_interval_ratio
    credit = 1024 if credit < 1024 # L:GC_STEP_SIZE
    __fpga_gc_set_debt(0 - credit)
  end

  # C: src/gc.c incremental_gc_run
  def __fpga_incremental_gc_run
    work = __fpga_minor_gc_p ? __fpga_incremental_gc_finish : __fpga_incremental_gc_step
    if __fpga_image(1056) == 0 # L:IMG_gc_state L:MRB_GC_STATE_ROOT
      __fpga_st32(1068 * 4, 0) # L:IMG_gc_malloc_increase L:WORD
      __fpga_gc_credit
      if __fpga_image(1062) > 0 # L:IMG_gc_generational
        if __fpga_image(1063) > 0 # L:IMG_gc_full is_major_gc
          threshold = __fpga_image(1052) / 100 * 120 # L:IMG_gc_live_after_mark L:MAJOR_GC_INC_RATIO
          __fpga_st32(1063 * 4, 0) # L:IMG_gc_full L:WORD
          if threshold < 10000 # MAJOR_GC_TOOMANY
            __fpga_st32(1055 * 4, threshold) # L:IMG_gc_oldgen_threshold L:WORD
          else # too many objects allocated during incremental GC, instead of increasing threshold, invoke full GC
            __fpga_full_gc
          end
        elsif __fpga_image(1051) > __fpga_image(1055) # L:IMG_gc_live L:IMG_gc_oldgen_threshold
          __fpga_clear_all_old
          __fpga_st32(1063 * 4, 1) # L:IMG_gc_full L:WORD
        end
      end
    end
    work
  end

  # C: src/gc.c mrb_incremental_gc
  def __fpga_incremental_gc
    return if __fpga_image(1061) > 0 || __fpga_image(1060) > 0 || __fpga_image(1065) == 0 # L:IMG_gc_disabled L:IMG_gc_iterating L:IMG_gc_auto_step
    __fpga_incremental_gc_run
  end

  # C: src/gc.c mrb_full_gc
  def __fpga_full_gc
    return if __fpga_image(0) == 0 # L:IMG_c
    return if __fpga_image(1061) > 0 || __fpga_image(1060) > 0 # L:IMG_gc_disabled L:IMG_gc_iterating
    if __fpga_image(1062) > 0 # L:IMG_gc_generational clear all the old objects back to young
      __fpga_clear_all_old
      __fpga_st32(1063 * 4, 1) # L:IMG_gc_full L:WORD
    elsif __fpga_image(1056) > 0 # L:IMG_gc_state L:MRB_GC_STATE_ROOT finish half baked GC cycle
      __fpga_incremental_gc_finish
    end
    __fpga_incremental_gc_finish
    __fpga_st32(1068 * 4, 0) # L:IMG_gc_malloc_increase L:WORD
    __fpga_gc_credit
    if __fpga_image(1062) > 0 # L:IMG_gc_generational
      __fpga_st32(1055 * 4, __fpga_image(1052) / 100 * 120) # L:IMG_gc_oldgen_threshold L:IMG_gc_live_after_mark L:MAJOR_GC_INC_RATIO L:WORD
      __fpga_st32(1063 * 4, 0) # L:IMG_gc_full L:WORD
    end
  end

  # C: src/gc.c mrb_garbage_collect
  def __fpga_garbage_collect
    __fpga_full_gc
  end

  # 黒い obj が白い value を指したら value を灰色に
  # C: src/gc.c mrb_field_write_barrier
  def __fpga_field_write_barrier(obj, value)
    return if value == 0
    return unless __fpga_gc_color(obj) == 4 # L:GC_BLACK is_black
    return unless __fpga_is_white(value)
    return if __fpga_gc_color(value) == 7 # L:GC_RED is_red
    if __fpga_image(1062) > 0 || __fpga_image(1056) == 1 # L:IMG_gc_generational L:IMG_gc_state L:MRB_GC_STATE_MARK
      __fpga_add_gray_list(value)
    else
      __fpga_gc_paint(obj, __fpga_image(1059)) # L:IMG_gc_current_white_part paint_partial_white for never write barriers
    end
  end

  #: %a{place:microcode} (Integer obj, untyped v) -> void
  # C: include/mruby.h mrb_field_write_barrier_value
  def __fpga_field_write_barrier_value(obj, v)
    __fpga_field_write_barrier(obj, __fpga_addr(v)) if __fpga_tag(v) == 7 # L:TAG_OBJ
  end

  # C: src/gc.c mrb_write_barrier
  def __fpga_write_barrier(obj)
    return unless __fpga_gc_color(obj) == 4 # L:GC_BLACK is_black
    __fpga_gc_paint(obj, 0) # paint_gray
    if __fpga_image(1049) < 256 # L:IMG_gc_gray_stack_top L:MRB_GRAY_STACK_SIZE
      __fpga_st32((25 + __fpga_image(1049)) * 4, obj) # L:IMG_gc_gray_stack L:IMG_gc_gray_stack_top L:WORD
      __fpga_st32(1049 * 4, __fpga_image(1049) + 1) # L:IMG_gc_gray_stack_top L:WORD
    else
      __fpga_st32(1050 * 4, 1) # L:IMG_gc_gray_overflow L:WORD
    end
  end

  # --- iv の枠が無い型 (String、Array ほか) の instance variable の側の表 (variable.c の giv)。
  # mrb->giv は khash (key は物の番地、値は iv の表)。印は見出しの MRB_FL_HAS_GIV (Proc は gc.giv_proc)
  # C: src/variable.c giv_obj_p
  def __fpga_giv_obj_p(v)
    return false unless __fpga_tag(v) == 7 # L:TAG_OBJ
    t = __fpga_tt(__fpga_addr(v))
    t == 18 || t == 17 || t == 22 || t == 21 || t == 23 || t == 16 # L:TT_STRING L:TT_ARRAY L:TT_STRUCT L:TT_FIBER L:TT_ISTRUCT L:TT_PROC
  end

  #: %a{place:microcode} (Integer obj) -> bool
  # C: include/mruby/internal.h mrb_gc_giv_p
  def __fpga_gc_giv_p(obj)
    return false if __fpga_image(1110) == 0 # L:IMG_giv
    t = __fpga_tt(obj)
    return __fpga_image(1109) > 0 if t == 16 # L:IMG_gc_giv_proc L:TT_PROC
    return __fpga_and(__fpga_ld32(obj + 4), 2147483648) > 0 if t == 18 || t == 17 || t == 22 || t == 21 || t == 23 # L:H_FLAGS L:MRB_FL_HAS_GIV L:TT_STRING L:TT_ARRAY L:TT_STRUCT L:TT_FIBER L:TT_ISTRUCT
    false
  end

  # iv の表を写す (空なら 0)
  # C: src/variable.c iv_copy
  def __fpga_iv_tbl_copy(t)
    return 0 if t == 0 || __fpga_ld32(t + 0) == 0 # L:MT_COUNT
    t2 = __fpga_tbl_new(__fpga_ld32(t + 4)) # L:MT_CAPA
    capa = __fpga_ld32(t + 4)
    rows = __fpga_ld32(t + 8) # L:MT_ROWS
    k = 0
    while k < capa
      sym = __fpga_ld32(rows + k * 24) # L:IV_ENTRY
      __fpga_tbl_set(t2, sym, __fpga_ldv(rows + k * 24 + 8)) if sym < 4294967295 # L:IV_VAL L:MT_EMPTY
      k += 1
    end
    t2
  end

  # key に表を持たせる。表を作る間に GC が走り、mark は entry を引き、sweep は消えた物の entry を消すので、先に空 (0) の entry を出す
  # C: src/variable.c giv_store
  def __fpga_giv_store(key, src)
    h = __fpga_image(1110) # L:IMG_giv
    k = __fpga_and(__fpga_kh_put(h, key), 4294967295)
    __fpga_st32(__fpga_kh_val_at(h, k), 0)
    if __fpga_tt(key) == 16 # L:TT_PROC
      __fpga_st32(1109 * 4, 1) # L:IMG_gc_giv_proc L:WORD
    else
      __fpga_st32(key + 4, __fpga_or(__fpga_ld32(key + 4), 2147483648)) # L:H_FLAGS L:MRB_FL_HAS_GIV
    end
    t = src == 0 ? __fpga_tbl_new(8) : __fpga_iv_tbl_copy(src)
    k = __fpga_kh_get(h, key)
    __fpga_st32(__fpga_kh_val_at(h, k), t)
    t
  end

  # 表の番地 (無ければ 0)。create なら作る
  # C: src/variable.c giv_tbl
  def __fpga_giv_tbl(v, create)
    h = __fpga_image(1110) # L:IMG_giv
    key = __fpga_addr(v)
    return 0 if create == false && __fpga_gc_giv_p(key) == false
    if h == 0
      return 0 if create == false
      h = __fpga_kh_init
      __fpga_st32(1110 * 4, h) # L:IMG_giv L:WORD
    end
    k = __fpga_kh_get(h, key)
    if (k == __fpga_ld32(h + 4)) == false
      t = __fpga_ld32(__fpga_kh_val_at(h, k))
      return t if t > 0 || create == false
    elsif create == false
      return 0
    end
    __fpga_giv_store(key, 0)
  end

  # C: src/variable.c mrb_gc_mark_giv
  def __fpga_gc_mark_giv(obj)
    t = __fpga_giv_tbl(__fpga_obj(obj), false)
    return 0 if t == 0
    __fpga_gc_mark_tbl(t)
  end

  # C: src/variable.c mrb_gc_free_giv
  def __fpga_gc_free_giv(obj)
    h = __fpga_image(1110) # L:IMG_giv
    k = __fpga_kh_get(h, obj)
    return if k == __fpga_ld32(h + 4)
    t = __fpga_ld32(__fpga_kh_val_at(h, k))
    __fpga_iv_free(t) if t > 0
    __fpga_kh_del(h, k)
    __fpga_st32(obj + 4, __fpga_and(__fpga_ld32(obj + 4), 2147483647)) unless __fpga_tt(obj) == 16 # L:H_FLAGS L:TT_PROC obj->flags &= ~MRB_FL_HAS_GIV
  end

  # C の関数ポインタ (mrb_each_object_callback) の呼び出し。firmware は Proc を作らないので、写した callback を名前で分ける (D93)
  # C: none (D93)
  def __fpga_gc_callback(callback, obj, data)
    return __fpga_eq_defined_walk(obj, data) if callback == :__fpga_eq_defined_walk
    __fpga_halt
  end

  # 生きている物を heap page の順に辿り、callback (firmware の helper の名前) を呼ぶ。止めるのは callback が 1 (MRB_EACH_OBJ_BREAK) を返した時
  # C: src/gc.c gc_each_objects
  def __fpga_gc_each_objects(callback, data)
    page = __fpga_image(21) # L:IMG_gc_heaps
    while page > 0
      k = 0
      while k < 128 # L:MRB_HEAP_PAGE_SIZE
        p = page + 16 + k * 64 # L:HP_OBJECTS L:SLOT
        return if __fpga_gc_callback(callback, p, data) == 1 # MRB_EACH_OBJ_BREAK
        k += 1
      end
      page = __fpga_ld32(page + 4) # L:HP_NEXT
    end
  end

  # 死んだ物 (is_dead、FREE を含む) を除いて辿る
  # C: src/gc.c mrb_gc_each_live_object
  def __fpga_gc_each_live_object(callback, data)
    page = __fpga_image(21) # L:IMG_gc_heaps
    while page > 0
      k = 0
      while k < 128 # L:MRB_HEAP_PAGE_SIZE
        p = page + 16 + k * 64 # L:HP_OBJECTS L:SLOT
        unless __fpga_is_dead(p)
          return if __fpga_gc_callback(callback, p, data) == 1 # MRB_EACH_OBJ_BREAK
        end
        k += 1
      end
      page = __fpga_ld32(page + 4) # L:HP_NEXT
    end
  end
end
