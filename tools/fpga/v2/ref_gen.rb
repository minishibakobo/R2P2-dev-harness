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
      when Prim::TBL_FIND then set_int(a, gen_tbl_find(x, y))
      when Prim::MT_GET then set_int(a, gen_mt_get(x, y))
      when Prim::CREF_CLASS then set_int(a, gen_cref_class(x))
      when Prim::PROC_ENV then set_int(a, gen_proc_env(x))
      when Prim::CI_ENV then set_int(a, gen_ci_env(x))
      when Prim::EST_CALC_INDEX then set_int(a, gen_est_calc_index(x))
      when Prim::EST_ADD_FREE_BLOCK then (gen_est_add_free_block(x, y); set_nil(a))
      when Prim::EST_REMOVE_FREE_BLOCK then (gen_est_remove_free_block(x, y); set_nil(a))
      when Prim::EST_SPLIT_BLOCK then set_int(a, gen_est_split_block(x, y))
      when Prim::EST_MERGE_BLOCK then (gen_est_merge_block(x, y); set_nil(a))
      when Prim::EST_ALLOC_SIZE then set_int(a, gen_est_alloc_size(x))
      when Prim::EST_BLOCK_SIZE then set_int(a, gen_est_block_size(x))
      when Prim::EST_FB then set_int(a, gen_est_fb(x, y))
      when Prim::EST_SET_FB then (gen_est_set_fb(x, y, z); set_nil(a))
      else return false
      end
      true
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

    # __fpga_est_calc_index
    #: (Integer) -> Integer
    def gen_est_calc_index(alloc_size)
      return 80 - 1 if gen_shr(alloc_size, 9 + 3 + 5) > 0 # L:SIZE_FREE_BLOCKS L:ESTALLOC_FLI_BIT_WIDTH L:ESTALLOC_SLI_BIT_WIDTH L:ESTALLOC_IGNORE_LSBS
      fli = 32 - gen_clz(gen_shr(alloc_size, 3 + 5)) # 16 - nlz16(...) L:ESTALLOC_SLI_BIT_WIDTH L:ESTALLOC_IGNORE_LSBS
      shift = fli == 0 ? 5 : 5 - 1 + fli # L:ESTALLOC_IGNORE_LSBS
      sli = gen_and(gen_shr(alloc_size, shift), 7) # (1 << ESTALLOC_SLI_BIT_WIDTH) - 1
      fli * 8 + sli # fli << ESTALLOC_SLI_BIT_WIDTH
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

    # __fpga_est_merge_block
    #: (Integer, Integer) -> void
    def gen_est_merge_block(target, nxt)
      gen_st32(target, gen_and(gen_ld32(target) + gen_est_block_size(nxt), 4294967295)) # size は ESTALLOC_MEMSIZE_T (uint32)
    end

    # __fpga_est_alloc_size
    #: (Integer) -> Integer
    def gen_est_alloc_size(size)
      a = gen_and(size + 8, 4294967295) # L:USED_BLOCK_SIZE (ESTALLOC_MEMSIZE_T)
      a = gen_and(a + gen_and(0 - a, 7), 4294967295) # L:ALIGNMENT_MASK
      a < 32 ? 32 : a # L:ESTALLOC_MIN_MEMORY_BLOCK_SIZE
    end

    # __fpga_est_block_size
    #: (Integer) -> Integer
    def gen_est_block_size(p)
      gen_and(gen_ld32(p), -8) # ~ALIGNMENT_MASK
    end

    # __fpga_est_fb
    #: (Integer, Integer) -> Integer
    def gen_est_fb(pool, index)
      gen_ld32(pool + 52 + index * 4) # L:MP_FREE_BLOCKS
    end

    # __fpga_est_set_fb
    #: (Integer, Integer, Integer) -> void
    def gen_est_set_fb(pool, index, v)
      gen_st32(pool + 52 + index * 4, v) # L:MP_FREE_BLOCKS
    end

    # __fpga_proc_target_class
    #: (Integer) -> Integer
    def gen_proc_target_class(p)
      e = gen_proc_env(p)
      e > 0 ? gen_ld32(e + 0) : gen_ld32(p + 20) # L:H_CLASS L:P_TCLASS
    end

    # __fpga_est_st16
    #: (Integer, Integer) -> void
    def gen_est_st16(a, v)
      w8(a, gen_shr(v, 8))
      w8(a + 1, v)
    end

    # __fpga_est_ld16
    #: (Integer) -> Integer
    def gen_est_ld16(a)
      gen_shr(gen_ld32(a), 16) # 語の境界にある欄の上の半分
    end
  end
end
