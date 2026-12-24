# task と fiber の context の stack (値) と ci の並びを伸ばす (vm.c の stack_extend と cipush の realloc)。C は伸ばした後に C の局所変数の
# ci を読み直す。firmware も、Ruby のフレームか名前で送った def を積み得る呼び出しの後は、ci と stack の番地を context から読み直す (D140)
class Object
  # firmware の helper の再帰 (C は C のスタックで再帰する) の一段ごとに呼び、今の context に余りを戻す。ci と stack の番地を持たない所で呼ぶ
  # C: none (D140)
  def __fpga_stack_reserve
    c = __fpga_image(0) # L:IMG_c
    ci = __fpga_ld32(c + 12) # L:CTX_CI
    need = __fpga_shr(__fpga_ld32(ci + 16) - __fpga_ld32(c + 4), 4) + 512 # L:CI_STACK L:CTX_STBASE L:STACK_RESERVE (VALUE の 16 バイトは 4 bit)
    frames = __fpga_shr(ci - __fpga_ld32(c + 16), 6) + 48 # L:CTX_CIBASE L:CI_RESERVE (CI_SIZE の 64 は 6 bit)
    __fpga_op_stack_extend(c, need, frames)
  end

  # 回路の罠: 今の context c の stack に need 個の値、ci の並びに frames 個が要る。新しい所へ写してから、回路のレジスタを __fpga_ctx_move で移す。
  # 写した後のこのフレームのレジスタは古い stack の物なので、移した後に読む局所変数は、写す前に置いた物だけ。
  # 今でない context (作ったばかりの fiber、作り直す前の止まった task) は、番地を欄に置くだけ
  # C: src/vm.c stack_extend_alloc (D140)
  def __fpga_op_stack_extend(c, need, frames)
    oldbase = __fpga_ld32(c + 4) # L:CTX_STBASE
    oldci = __fpga_ld32(c + 16) # L:CTX_CIBASE
    oldsize = __fpga_shr(__fpga_ld32(c + 8) - oldbase, 4) # L:CTX_STEND (VALUE の 16 バイトは 4 bit)
    oldn = __fpga_shr(__fpga_ld32(c + 20) - oldci, 6) # L:CTX_CIEND (CI_SIZE の 64 は 6 bit)
    return nil if need <= oldsize && frames <= oldn
    size = oldsize
    if need > size
      size += __fpga_shr(size, 1) # 1.5x growth
      size = oldsize + 128 if size < oldsize + 128 # L:MRB_STACK_GROWTH
      size = need if size < need
    end
    n = oldn
    n = n * 2 > frames ? n * 2 : frames if frames > n
    disabled = __fpga_image(1061) # L:IMG_gc_disabled mrb_realloc_with_gc_disabled
    __fpga_st32(1061 * 4, 1) # L:IMG_gc_disabled L:WORD
    newbase = size > oldsize ? __fpga_malloc_simple(size * 16) : oldbase # L:VALUE
    newci = n > oldn ? __fpga_malloc_simple(n * 64) : oldci # L:CI_SIZE
    oldsv = n > oldn ? __fpga_ld32(c + 24) : 0 # L:CTX_SVARS
    newsv = oldsv > 0 ? __fpga_malloc_simple(n * 4) : 0
    __fpga_st32(1061 * 4, disabled) # L:IMG_gc_disabled L:WORD
    if newbase == 0 || newci == 0 || (oldsv > 0 && newsv == 0)
      __fpga_free(newbase) unless newbase == oldbase
      __fpga_free(newci) unless newci == oldci
      __fpga_free(newsv)
      __fpga_raise_nomemory
    end
    if newsv > 0
      __fpga_copy(newsv, oldsv, oldn * 4)
      __fpga_fill(newsv + oldn * 4, 0, (n - oldn) * 4)
      __fpga_st32(c + 24, newsv) # L:CTX_SVARS
      __fpga_free(oldsv)
    end
    __fpga_fill(newbase + oldsize * 16, 0, (size - oldsize) * 16) if size > oldsize # L:VALUE stack_clear
    stend = newbase + size * 16 # L:VALUE
    ciend = newci + n * 64 # L:CI_SIZE
    running = frames > 0 && c == __fpga_image(0) # L:IMG_c 今の context (回路の罠)。作ったばかりの fiber は ci を増やさない (0)、止まった task は今の context でない
    top = newci + (__fpga_ld32(c + 12) - oldci) # L:CTX_CI
    ci = newci
    st = 0
    e = 0
    __fpga_copy(newci, oldci, top - newci + 64) if n > oldn # L:CI_SIZE
    if size > oldsize
      __fpga_copy(newbase, oldbase, oldsize * 16) # L:VALUE
      while ci <= top # envadjust。今のフレームの ci も書き換えるので、__fpga_ctx_move までフレームを積まない (primitive だけを使う)
        st = newbase + (__fpga_ld32(ci + 16) - oldbase) # L:CI_STACK
        e = __fpga_ld32(ci + 24) # L:CI_U
        __fpga_st32(e + 8, st) if e > 0 && __fpga_and(__fpga_ld32(e + 4), 255) == 20 && __fpga_ld32(e + 12) == c # L:E_STACK L:H_FLAGS L:TT_ENV L:E_CXT MRB_ENV_ONSTACK_P
        __fpga_st32(ci + 16, st) # L:CI_STACK
        ci += 64 # L:CI_SIZE
      end
    end
    if running
      __fpga_ctx_move(newbase, stend, newci, ciend)
    else
      __fpga_st32(c + 4, newbase) # L:CTX_STBASE
      __fpga_st32(c + 8, stend) # L:CTX_STEND
      __fpga_st32(c + 12, top) # L:CTX_CI
      __fpga_st32(c + 16, newci) # L:CTX_CIBASE
      __fpga_st32(c + 20, ciend) # L:CTX_CIEND
    end
    __fpga_free(oldbase) if size > oldsize && oldbase >= __fpga_image(1085) # L:IMG_heap_start root の始めの領域は像の中 (D81)
    __fpga_free(oldci) if n > oldn && oldci >= __fpga_image(1085) # L:IMG_heap_start
    __fpga_op_stack_err if size > 262016 # L:MRB_STACK_MAX
    nil
  end
end
