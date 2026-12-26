# tools/fpga/v2/ugen.rb の生成物 (rake fpga:v2:ugen)。手で変えない。元は fpga/firmware の同じ名前の def で、コアの手順も同じ物から作る
module FpgaV2
  class Ref
    # 生成した primitive か (そうなら走らせる)
    #: (Integer, Integer, Integer) -> bool
    def gen_call(k, a, n)
      x = n > 0 ? rval(a + 1) : 0
      y = n > 1 ? rval(a + 2) : 0
      z = n > 2 ? rval(a + 3) : 0
      v = n > 3 ? rval(a + 4) : 0
      case k
      when Prim::U16 then set_int(a, gen_u16(x))
      when Prim::IREP_SYM then set_int(a, gen_irep_sym(x, y))
      when Prim::TT then set_int(a, gen_tt(x))
      when Prim::IV_P then set_bool(a, gen_iv_p(x, rtag(a + 1)))
      when Prim::TBL_FIND then set_int(a, gen_tbl_find(x, y))
      when Prim::MT_GET then set_int(a, gen_mt_get(x, y))
      when Prim::CLASS_ORIGIN then set_int(a, gen_class_origin(x))
      when Prim::EST_BLOCK_SIZE then set_int(a, gen_est_block_size(x))
      when Prim::EST_ADD_FREE_BLOCK then (gen_est_add_free_block(x, y); set_nil(a))
      when Prim::EST_REMOVE_FREE_BLOCK then (gen_est_remove_free_block(x, y); set_nil(a))
      when Prim::EST_MERGE_BLOCK then (gen_est_merge_block(x, y); set_nil(a))
      when Prim::EST_MALLOC then set_int(a, gen_est_malloc(x, y))
      when Prim::GC_PROTECT then (gen_gc_protect(x); set_nil(a))
      when Prim::GC_ARENA_SAVE then set_int(a, gen_gc_arena_save())
      when Prim::GC_COLOR then set_int(a, gen_gc_color(x))
      when Prim::KH_FLAG then set_bool(a, gen_kh_flag(x, y, z))
      when Prim::FIELD_WRITE_BARRIER_VALUE then (gen_field_write_barrier_value(x, y, rtag(a + 2)); set_nil(a))
      when Prim::GC_GIV_P then set_bool(a, gen_gc_giv_p(x))
      when Prim::H_FLAGS then set_int(a, gen_h_flags(x))
      when Prim::AR_EA_CAPA then set_int(a, gen_ar_ea_capa(x))
      when Prim::H_IDENTITY_P then set_bool(a, gen_h_identity_p(x))
      when Prim::H_HT_P then set_bool(a, gen_h_ht_p(x))
      when Prim::H_SIZE then set_int(a, gen_h_size(x))
      when Prim::ENTRY_SKIP_DELETED_BOUNDED then set_int(a, gen_entry_skip_deleted_bounded(x, y))
      when Prim::INT_ADD_OVERFLOW then set_bool(a, gen_int_add_overflow(x, y))
      when Prim::FROZEN_P then set_bool(a, gen_frozen_p(x))
      when Prim::CREF_CLASS then set_int(a, gen_cref_class(x))
      when Prim::PROC_ENV then set_int(a, gen_proc_env(x))
      when Prim::CI_ENV then set_int(a, gen_ci_env(x))
      when Prim::CI_TCLASS then set_int(a, gen_ci_tclass(x))
      when Prim::STR_BINARY_P then set_bool(a, gen_str_binary_p(x))
      when Prim::ALEN then set_int(a, gen_alen(x))
      when Prim::SVAR_SCOPELESS_FRAME_P then set_bool(a, gen_svar_scopeless_frame_p(x))
      when Prim::CI_SVAR then set_int(a, gen_ci_svar(x, y))
      else return false
      end
      true
    end

    # __fpga_u16
    #: (Integer) -> Integer
    def gen_u16(p)
      r8(p) * 256 + r8(p + 1)
    end

    # __fpga_irep_sym
    #: (Integer, Integer) -> Integer
    def gen_irep_sym(ir, k)
      gen_ld32(gen_ld32(ir + 12) + k * 4) # L:I_SYMS
    end

    # __fpga_tt
    #: (Integer) -> Integer
    def gen_tt(addr)
      gen_and(gen_ld32(addr + 4), 255) # L:H_FLAGS
    end

    # __fpga_iv_p
    #: (Integer, Integer) -> bool
    def gen_iv_p(v, v_tag)
      return false unless v_tag == 7 # L:TAG_OBJ
      t = gen_tt(gen_addr(v))
      t >= 8 && t <= 14 # L:TT_OBJECT L:TT_EXCEPTION
    end

    # __fpga_tbl_find
    #: (Integer, Integer) -> Integer
    def gen_tbl_find(t, sym)
      return 0 if t == 0
      capa = gen_ld32(t + 4)
      rows = gen_ld32(t + 8)
      i = gen_and(sym, capa - 1)
      n = 0
      while n < capa
        e = gen_ld32(rows + i * 24)
        return 0 if e == 4294967295
        return rows + i * 24 if e == sym
        i = gen_and(i + 1, capa - 1)
        n += 1
      end
      0
    end

    # __fpga_mt_get
    #: (Integer, Integer) -> Integer
    def gen_mt_get(t, sym)
      return -1 if t == 0
      capa = gen_ld32(t + 4)
      rows = gen_ld32(t + 8)
      i = gen_and(sym, capa - 1)
      n = 0
      while n < capa
        e = gen_ld32(rows + i * 8)
        return -1 if e == 4294967295
        return gen_ld32(rows + i * 8 + 4) if e == sym
        i = gen_and(i + 1, capa - 1)
        n += 1
      end
      -1
    end

    # __fpga_class_origin
    #: (Integer) -> Integer
    def gen_class_origin(c)
      if gen_and(gen_ld32(c + 4), 2147483648) > 0 # L:H_FLAGS L:CLASS_IS_PREPENDED
        c = gen_ld32(c + 8) # L:C_SUPER
        while gen_and(gen_ld32(c + 4), 1073741824) == 0 # L:H_FLAGS L:CLASS_IS_ORIGIN
          c = gen_ld32(c + 8) # L:C_SUPER
        end
      end
      c
    end

    # __fpga_est_block_size
    #: (Integer) -> Integer
    def gen_est_block_size(p)
      gen_and(gen_ld32(p), -8) # ~ALIGNMENT_MASK
    end

    # __fpga_est_add_free_block
    #: (Integer, Integer) -> void
    def gen_est_add_free_block(pool, target)
      gen_st32(target, gen_and(gen_ld32(target), -2)) # SET_FREE_BLOCK
      size = gen_est_block_size(target)
      gen_st32(target + size - 4, target) # top_adrs (sizeof(FREE_BLOCK *))
      index = gen_est_calc_index(size)
      fli = gen_shr(index, 3) # L:ESTALLOC_SLI_BIT_WIDTH
      sli = gen_and(index, 7)
      gen_est_st16(pool + 36, gen_or(gen_est_ld16(pool + 36), gen_shr(32768, fli))) # L:MP_FLI_BITMAP L:MSB_BIT1_FLI
      w8(pool + 38 + fli, gen_or(r8(pool + 38 + fli), gen_shr(128, sli))) # L:MP_SLI_BITMAP L:MSB_BIT1_SLI
      gen_st32(target + 8, 0) # L:FB_PREV_FREE
      nxt = gen_est_fb(pool, index)
      gen_st32(target + 4, nxt) # L:FB_NEXT_FREE
      gen_st32(nxt + 8, target) if nxt > 0 # L:FB_PREV_FREE
      gen_est_set_fb(pool, index, target)
    end

    # __fpga_est_remove_free_block
    #: (Integer, Integer) -> void
    def gen_est_remove_free_block(pool, target)
      prev = gen_ld32(target + 8) # L:FB_PREV_FREE
      nxt = gen_ld32(target + 4) # L:FB_NEXT_FREE
      if prev == 0
        index = gen_est_calc_index(gen_est_block_size(target))
        gen_est_set_fb(pool, index, nxt)
        if nxt == 0
          fli = gen_shr(index, 3) # L:ESTALLOC_SLI_BIT_WIDTH
          sli = gen_and(index, 7)
          bits = gen_and(r8(pool + 38 + fli), gen_xor(gen_shr(128, sli), 255)) # L:MP_SLI_BITMAP L:MSB_BIT1_SLI
          w8(pool + 38 + fli, bits) # L:MP_SLI_BITMAP
          if bits == 0
            gen_est_st16(pool + 36, gen_and(gen_est_ld16(pool + 36), gen_xor(gen_shr(32768, fli), 65535))) # L:MP_FLI_BITMAP L:MSB_BIT1_FLI
          end
        end
      else
        gen_st32(prev + 4, nxt) # L:FB_NEXT_FREE
      end
      gen_st32(nxt + 8, prev) if nxt > 0 # L:FB_PREV_FREE
    end

    # __fpga_est_merge_block
    #: (Integer, Integer) -> void
    def gen_est_merge_block(target, nxt)
      gen_st32(target, gen_and(gen_ld32(target) + gen_est_block_size(nxt), 4294967295)) # size は ESTALLOC_MEMSIZE_T (uint32)
    end

    # __fpga_est_malloc
    #: (Integer, Integer) -> Integer
    def gen_est_malloc(pool, size)
      alloc_size = gen_est_alloc_size(size)
      pool_end = pool + gen_ld32(pool + 32) # L:MP_SIZE BPOOL_END
      return 0 if pool_end - alloc_size < pool + 376 # L:POOL_HEADER_SIZE request size is too large
      index = gen_est_calc_index(alloc_size)
      fli = 0
      sli = 0
      target = gen_est_fb(pool, index)
      step = 0 # 0 まだ、1 FOUND_TARGET_BLOCK、2 FOUND_FLI_SLI、3 SPLIT_BLOCK
      if target > 0 && gen_est_block_size(target) >= alloc_size
        fli = gen_shr(index, 3) # L:ESTALLOC_SLI_BIT_WIDTH
        sli = gen_and(index, 7)
        step = 1
      end
      if step == 0
        index += 1
        target = gen_est_fb(pool, index)
        fli = gen_shr(index, 3) # L:ESTALLOC_SLI_BIT_WIDTH
        sli = gen_and(index, 7)
        step = 1 if target > 0
      end
      if step == 0
        masked = gen_and(r8(pool + 38 + fli), gen_shr(128, sli) - 1) # L:MP_SLI_BITMAP L:MSB_BIT1_SLI
        if masked > 0
          sli = gen_est_nlz8(masked)
          step = 2
        end
      end
      if step == 0
        masked = gen_and(gen_est_ld16(pool + 36), gen_shr(32768, fli) - 1) # L:MP_FLI_BITMAP L:MSB_BIT1_FLI
        if masked > 0
          fli = gen_est_nlz16(masked)
          sli = gen_est_nlz8(r8(pool + 38 + fli)) # L:MP_SLI_BITMAP
          step = 2
        end
      end
      if step == 0
        index -= 1
        target = gen_est_fb(pool, index)
        while target > 0
          if gen_est_block_size(target) >= alloc_size
            gen_est_remove_free_block(pool, target)
            step = 3
            break
          end
          target = gen_ld32(target + 4) # L:FB_NEXT_FREE
        end
        return 0 if step == 0
      end
      if step == 2 # FOUND_FLI_SLI
        index = fli * 8 + sli # (fli << ESTALLOC_SLI_BIT_WIDTH) + sli
        target = gen_est_fb(pool, index)
        return 0 if target == 0
        step = 1
      end
      if step == 1 # FOUND_TARGET_BLOCK
        return 0 if target + alloc_size > pool_end # Check pool boundary
        nxt = gen_ld32(target + 4) # L:FB_NEXT_FREE
        gen_est_set_fb(pool, index, nxt)
        if nxt == 0
          bits = gen_and(r8(pool + 38 + fli), gen_xor(gen_shr(128, sli), 255)) # L:MP_SLI_BITMAP L:MSB_BIT1_SLI
          w8(pool + 38 + fli, bits) # L:MP_SLI_BITMAP
          if bits == 0
            gen_est_st16(pool + 36, gen_and(gen_est_ld16(pool + 36), gen_xor(gen_shr(32768, fli), 65535))) # L:MP_FLI_BITMAP L:MSB_BIT1_FLI
          end
        else
          gen_st32(nxt + 8, 0) # L:FB_PREV_FREE
        end
      end
      # SPLIT_BLOCK
      release = gen_est_split_block(target, alloc_size)
      if release > 0
        gen_st32(release, gen_or(gen_ld32(release), 2)) # SET_PREV_USED
        gen_est_add_free_block(pool, release)
      else
        nxt = target + gen_est_block_size(target) # PHYS_NEXT
        gen_st32(nxt, gen_or(gen_ld32(nxt), 2)) # SET_PREV_USED
      end
      gen_st32(target, gen_or(gen_ld32(target), 1)) # SET_USED_BLOCK
      gen_fill(target + 8, 170, alloc_size - 8) if gen_image(1111) > 0 # L:USED_BLOCK_SIZE L:IMG_gc_stress ESTALLOC_DEBUG の 0xaa (D87)
      target + 8 # L:USED_BLOCK_SIZE
    end

    # __fpga_gc_protect
    #: (Integer) -> void
    def gen_gc_protect(p)
      idx = gen_image(1074) # L:IMG_gc_arena_idx
      gen_st32(gen_image(1072) + idx * 4, p) # L:IMG_gc_arena L:WORD
      gen_st32(1074 * 4, idx + 1) # L:IMG_gc_arena_idx L:WORD
    end

    # __fpga_gc_arena_save
    #: () -> Integer
    def gen_gc_arena_save
      gen_image(1074) # L:IMG_gc_arena_idx
    end

    # __fpga_gc_color
    #: (Integer) -> Integer
    def gen_gc_color(o)
      gen_and(gen_shr(gen_ld32(o + 4), 8), 7) # L:H_FLAGS L:H_COLOR_SHIFT L:GC_COLOR_MASK
    end

    # __fpga_kh_flag
    #: (Integer, Integer, Integer) -> bool
    def gen_kh_flag(flags, i, bit)
      gen_and(r8(flags + gen_shr(i, 2)), gen_shl(bit, gen_and(i, 3) * 2)) > 0
    end

    # __fpga_field_write_barrier_value
    #: (Integer, Integer, Integer) -> void
    def gen_field_write_barrier_value(obj, v, v_tag)
      gen_field_write_barrier(obj, gen_addr(v)) if v_tag == 7 # L:TAG_OBJ
    end

    # __fpga_gc_giv_p
    #: (Integer) -> bool
    def gen_gc_giv_p(obj)
      return false if gen_image(1110) == 0 # L:IMG_giv
      t = gen_tt(obj)
      return gen_image(1109) > 0 if t == 16 # L:IMG_gc_giv_proc L:TT_PROC
      return gen_and(gen_ld32(obj + 4), 2147483648) > 0 if t == 18 || t == 17 || t == 22 || t == 21 || t == 23 # L:H_FLAGS L:MRB_FL_HAS_GIV L:TT_STRING L:TT_ARRAY L:TT_STRUCT L:TT_FIBER L:TT_ISTRUCT
      false
    end

    # __fpga_h_flags
    #: (Integer) -> Integer
    def gen_h_flags(h)
      gen_shr(gen_ld32(h + 4), 12) # L:H_FLAGS L:H_FLAGS_SHIFT
    end

    # __fpga_ar_ea_capa
    #: (Integer) -> Integer
    def gen_ar_ea_capa(h)
      gen_and(gen_h_flags(h), 31) # L:MRB_HASH_AR_EA_CAPA_MASK
    end

    # __fpga_h_identity_p
    #: (Integer) -> bool
    def gen_h_identity_p(h)
      gen_and(gen_h_flags(h), 8192) > 0 # L:MRB_HASH_COMPARE_BY_IDENTITY
    end

    # __fpga_h_ht_p
    #: (Integer) -> bool
    def gen_h_ht_p(h)
      gen_and(gen_h_flags(h), 4096) > 0 # L:MRB_HASH_HT
    end

    # __fpga_h_size
    #: (Integer) -> Integer
    def gen_h_size(h)
      gen_ld32(h + 8) # L:HS_SIZE
    end

    # __fpga_entry_skip_deleted_bounded
    #: (Integer, Integer) -> Integer
    def gen_entry_skip_deleted_bounded(e, en)
      e += 32 while e < en && gen_entry_deleted_p(e) # L:HASH_ENTRY
      e
    end

    # __fpga_int_add_overflow
    #: (Integer, Integer) -> bool
    def gen_int_add_overflow(a, b)
      (b > 0 && a > 9223372036854775807 - b) || (b < 0 && a < -9223372036854775807 - 1 - b)
    end

    # __fpga_frozen_p
    #: (Integer) -> bool
    def gen_frozen_p(o)
      gen_and(gen_ld32(o + 4), 2048) > 0 # L:H_FLAGS L:H_FROZEN
    end

    # __fpga_cref_class
    #: (Integer) -> Integer
    def gen_cref_class(ci)
      p = gen_ld32(ci + 8) # L:CI_PROC
      while p > 0
        f = gen_ld32(p + 12) # L:P_FLAGS
        return 0 if gen_and(f, 3) > 0 # MRB_PROC_CFUNC_P
        break if gen_and(f, 49152) == 16384 # L:PROC_CREF があり MRB_PROC_GIVEN (32768) が無い
        p = gen_ld32(p + 24) # L:P_UPPER
      end
      return 0 if p == 0
      gen_proc_target_class(p)
    end

    # __fpga_proc_env
    #: (Integer) -> Integer
    def gen_proc_env(p)
      gen_and(gen_ld32(p + 12), 1024) > 0 ? gen_ld32(p + 16) : 0 # L:P_FLAGS L:PROC_ENVSET L:P_ENV
    end

    # __fpga_ci_env
    #: (Integer) -> Integer
    def gen_ci_env(ci)
      u = gen_ld32(ci + 24) # L:CI_U
      return 0 if u == 0
      gen_and(gen_ld32(u + 4), 255) == 20 ? u : 0 # L:H_FLAGS L:TT_ENV
    end

    # __fpga_ci_tclass
    #: (Integer) -> Integer
    def gen_ci_tclass(ci)
      e = gen_ci_env(ci)
      e == 0 ? gen_ld32(ci + 24) : gen_ld32(e) # L:CI_U L:H_CLASS
    end

    # __fpga_str_binary_p
    #: (Integer) -> bool
    def gen_str_binary_p(s)
      gen_and(gen_ld32(gen_addr(s) + 4), 8388608) > 0 # L:H_FLAGS L:STR_BINARY
    end

    # __fpga_alen
    #: (Integer) -> Integer
    def gen_alen(a)
      gen_ld32(gen_addr(a) + 8) # L:A_LEN
    end

    # __fpga_svar_scopeless_frame_p
    #: (Integer) -> bool
    def gen_svar_scopeless_frame_p(ci)
      p = gen_ld32(ci + 8) # L:CI_PROC
      p > 0 && gen_bt_cfunc_p(p) == false && gen_and(gen_ld32(p + 12), 2048) == 0 && gen_and(gen_ld32(p + 12), 1024) == 0 # L:P_FLAGS L:PROC_SCOPE L:P_FLAGS L:PROC_ENVSET
    end

    # __fpga_ci_svar
    #: (Integer, Integer) -> Integer
    def gen_ci_svar(c, ci)
      svars = gen_ld32(c + 24) # L:CTX_SVARS
      return 0 if svars == 0
      gen_ld32(svars + gen_shr(ci - gen_ld32(c + 16), 6) * 4) # L:CTX_CIBASE L:CI_SIZE (64 は 6 bit)
    end

    # __fpga_est_st16
    #: (Integer, Integer) -> void
    def gen_est_st16(a, v)
      w8(a, gen_shr(v, 8))
      w8(a + 1, v)
    end

    # __fpga_est_set_fb
    #: (Integer, Integer, Integer) -> void
    def gen_est_set_fb(pool, index, v)
      gen_st32(pool + 52 + index * 4, v) # L:MP_FREE_BLOCKS
    end

    # __fpga_est_calc_index
    #: (Integer) -> Integer
    def gen_est_calc_index(alloc_size)
      return 80 - 1 if gen_shr(alloc_size, 9 + 3 + 5) > 0 # L:SIZE_FREE_BLOCKS L:ESTALLOC_FLI_BIT_WIDTH L:ESTALLOC_SLI_BIT_WIDTH L:ESTALLOC_IGNORE_LSBS
      fli = 32 - gen_clz(gen_shr(alloc_size, 3 + 5)) # 16 - nlz16(...) L:ESTALLOC_SLI_BIT_WIDTH L:ESTALLOC_IGNORE_LSBS
      shift = fli == 0 ? 5 : 5 - 1 + fli # L:ESTALLOC_IGNORE_LSBS
      sli = gen_and(gen_shr(alloc_size, shift), 7) # (1 << ESTALLOC_SLI_BIT_WIDTH) - 1
      fli * 8 + sli # fli << ESTALLOC_SLI_BIT_WIDTH
    end

    # __fpga_est_fb
    #: (Integer, Integer) -> Integer
    def gen_est_fb(pool, index)
      gen_ld32(pool + 52 + index * 4) # L:MP_FREE_BLOCKS
    end

    # __fpga_est_ld16
    #: (Integer) -> Integer
    def gen_est_ld16(a)
      gen_shr(gen_ld32(a), 16) # 語の境界にある欄の上の半分
    end

    # __fpga_est_alloc_size
    #: (Integer) -> Integer
    def gen_est_alloc_size(size)
      a = gen_and(size + 8, 4294967295) # L:USED_BLOCK_SIZE (ESTALLOC_MEMSIZE_T)
      a = gen_and(a + gen_and(0 - a, 7), 4294967295) # L:ALIGNMENT_MASK
      a < 32 ? 32 : a # L:ESTALLOC_MIN_MEMORY_BLOCK_SIZE
    end

    # __fpga_est_split_block
    #: (Integer, Integer) -> Integer
    def gen_est_split_block(target, size)
      bsize = gen_est_block_size(target)
      return 0 if bsize - size <= 32 # L:ESTALLOC_MIN_MEMORY_BLOCK_SIZE
      split = target + size
      gen_st32(split, bsize - size)
      gen_st32(target, gen_or(size, gen_and(gen_ld32(target), 7))) # L:ALIGNMENT_MASK
      split
    end

    # __fpga_est_nlz8
    #: (Integer) -> Integer
    def gen_est_nlz8(x)
      gen_clz(x) - 24
    end

    # __fpga_est_nlz16
    #: (Integer) -> Integer
    def gen_est_nlz16(x)
      gen_clz(x) - 16
    end

    # __fpga_field_write_barrier
    #: (Integer, Integer) -> void
    def gen_field_write_barrier(obj, value)
      return if value == 0
      return unless gen_gc_color(obj) == 4 # L:GC_BLACK is_black
      return unless gen_is_white(value)
      return if gen_gc_color(value) == 7 # L:GC_RED is_red
      if gen_image(1062) > 0 || gen_image(1056) == 1 # L:IMG_gc_generational L:IMG_gc_state L:MRB_GC_STATE_MARK
        gen_add_gray_list(value)
      else
        gen_gc_paint(obj, gen_image(1059)) # L:IMG_gc_current_white_part paint_partial_white for never write barriers
      end
    end

    # __fpga_entry_deleted_p
    #: (Integer) -> bool
    def gen_entry_deleted_p(e)
      gen_ld32(e + 0) == 6 # L:HE_KEY L:TAG_UNDEF
    end

    # __fpga_proc_target_class
    #: (Integer) -> Integer
    def gen_proc_target_class(p)
      e = gen_proc_env(p)
      e > 0 ? gen_ld32(e + 0) : gen_ld32(p + 20) # L:H_CLASS L:P_TCLASS
    end

    # __fpga_bt_cfunc_p
    #: (Integer) -> bool
    def gen_bt_cfunc_p(pr)
      pr < gen_image(1085) || gen_and(gen_ld32(pr + 12), 3) > 0 # L:IMG_heap_start L:P_FLAGS PROC_IREP でない
    end

    # __fpga_is_white
    #: (Integer) -> bool
    def gen_is_white(o)
      gen_and(gen_gc_color(o), 3) > 0 # L:GC_WHITES
    end

    # __fpga_add_gray_list
    #: (Integer) -> void
    def gen_add_gray_list(obj)
      gen_st32(obj + 4, gen_and(gen_ld32(obj + 4), -1793)) # L:H_FLAGS paint_gray
      top = gen_image(1049) # L:IMG_gc_gray_stack_top
      if top < 256 # L:MRB_GRAY_STACK_SIZE
        gen_st32((25 + top) * 4, obj) # L:IMG_gc_gray_stack L:WORD
        gen_st32(1049 * 4, top + 1) # L:IMG_gc_gray_stack_top L:WORD
      else
        gen_st32(1050 * 4, 1) # L:IMG_gc_gray_overflow L:WORD
      end
    end

    # __fpga_gc_paint
    #: (Integer, Integer) -> void
    def gen_gc_paint(o, color)
      gen_st32(o + 4, gen_or(gen_and(gen_ld32(o + 4), -1793), gen_shl(color, 8))) # L:H_FLAGS L:H_COLOR_SHIFT -1793 は色の 3bit を消す
    end
  end
end
