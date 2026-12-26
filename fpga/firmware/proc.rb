# firmware: Proc と env (mruby の src/proc.c と src/vm.c の L_MAKE_LAMBDA、計画 S4-1)。
# 罠を起こしたフレームの mrb_callinfo は記憶にあり (__fpga_ci がその番地)、firmware が直に読み書きする (計画 S2b)
class Object
  # OP_LAMBDA / OP_BLOCK / OP_METHOD: Irep[b] の Proc を作って R[a] へ (c は OP_L_*: bit 0 STRICT、bit 1 CAPTURE)
  # C: src/vm.c OP_LAMBDA
  def __fpga_op_LAMBDA(a, b, c)
    __fpga_make_lambda(a, b, 3) # OP_L_LAMBDA = OP_L_STRICT | OP_L_CAPTURE
  end

  # C: src/vm.c OP_BLOCK
  def __fpga_op_BLOCK(a, b, c)
    __fpga_make_lambda(a, b, 2) # OP_L_BLOCK = OP_L_CAPTURE
  end

  # C: src/vm.c OP_METHOD
  def __fpga_op_METHOD(a, b, c)
    __fpga_make_lambda(a, b, 1) # OP_L_METHOD = OP_L_STRICT
  end

  # C: src/vm.c L_MAKE_LAMBDA
  def __fpga_make_lambda(a, b, c)
    ci = __fpga_ci
    nirep = __fpga_ld32(__fpga_ld32(__fpga_irep + 28) + b * 4) # L:I_REPS
    p = if __fpga_and(c, 2) == 2
          __fpga_closure_new(ci, nirep)
        else
          __fpga_method_proc_new(ci, nirep)
        end
    __fpga_st32(p + 12, __fpga_or(__fpga_ld32(p + 12), 256)) if __fpga_and(c, 1) == 1 # L:P_FLAGS L:PROC_STRICT
    __fpga_setreg(a, __fpga_obj(p))
  end

  # mrb_proc_new の ci の側: upper は ci->proc、入れ物は ci の cref (無ければ ci の target class)
  # C: src/proc.c mrb_proc_new
  def __fpga_ci_proc_new(ci, irep, flags)
    tc = __fpga_cref_class(ci)
    tc = __fpga_ci_tclass(ci) if tc == 0
    p = __fpga_proc_new(irep, tc, flags)
    __fpga_st32(p + 24, __fpga_ld32(ci + 8)) # L:P_UPPER L:CI_PROC
    p
  end

  # 定数の入れ物: upper の鎖の一番近い cref (MRB_PROC_CREF、クラスを与えられた MRB_PROC_GIVEN は飛ばす)。C の関数なら 0
  #: %a{place:microcode} (Integer ci) -> Integer
  # C: src/proc.c mrb_vm_cref_class
  def __fpga_cref_class(ci)
    p = __fpga_ld32(ci + 8) # L:CI_PROC
    while p > 0
      f = __fpga_ld32(p + 12) # L:P_FLAGS
      return 0 if __fpga_and(f, 3) > 0 # MRB_PROC_CFUNC_P
      break if __fpga_and(f, 49152) == 16384 # L:PROC_CREF があり MRB_PROC_GIVEN (32768) が無い
      p = __fpga_ld32(p + 24) # L:P_UPPER
    end
    return 0 if p == 0
    __fpga_proc_target_class(p)
  end

  # def / alias / undef の入れ物: クラスを与えられたフレームならその target class、ほかは cref (与えられた env ならその入れ物)
  # C: src/proc.c mrb_vm_definee_class
  def __fpga_definee_class(ci)
    return __fpga_ci_tclass(ci) if __fpga_and(__fpga_ld8(ci + 2), 16) > 0 # L:CI_VIS L:CI_GIVEN_CLASS_BIT
    p = __fpga_ld32(ci + 8) # L:CI_PROC
    while p > 0 && __fpga_and(__fpga_ld32(p + 12), 3) == 0 # L:P_FLAGS MRB_PROC_CFUNC_P
      return __fpga_proc_target_class(p) if __fpga_and(__fpga_ld32(p + 12), 16384) > 0 # L:P_FLAGS L:PROC_CREF
      return __fpga_ld32(__fpga_proc_env(p) + 0) if __fpga_given_class_env_p(p) # L:H_CLASS MRB_PROC_ENV(p)->c
      p = __fpga_ld32(p + 24) # L:P_UPPER
    end
    0
  end

  # C: src/proc.c given_class_env_p
  def __fpga_given_class_env_p(p)
    e = __fpga_proc_env(p)
    e > 0 && __fpga_and(__fpga_ld32(e + 4), 67108864) > 0 # L:H_FLAGS MRB_ENV_GIVEN_CLASS_P (flags の bit 14 は語の bit 26)
  end

  # C: src/vm.c check_target_class
  def __fpga_check_target_class
    ci = __fpga_ci
    t = __fpga_definee_class(ci)
    t = __fpga_ci_tclass(ci) if t == 0
    __fpga_raise(TypeError, "no class/module to add method") if t == 0
    t
  end

  # C: src/proc.c mrb_closure_new
  def __fpga_closure_new(ci, irep)
    p = __fpga_ci_proc_new(ci, irep, 0)
    __fpga_closure_setup(ci, p)
    p
  end

  # メソッドの本体の Proc: 入れ物は cref (mrb_proc_new)。クラスを与えられた scope なら、そのクラスと MRB_PROC_GIVEN
  # C: src/proc.c mrb_method_proc_new
  def __fpga_method_proc_new(ci, irep)
    p = __fpga_ci_proc_new(ci, irep, 18432) # MRB_PROC_SCOPE | MRB_PROC_CREF
    given = __fpga_definee_class(ci)
    if given > 0 && (given == __fpga_ld32(p + 20)) == false # L:P_TCLASS
      __fpga_st32(p + 20, given) # L:P_TCLASS
      __fpga_st32(p + 12, __fpga_or(__fpga_ld32(p + 12), 32768)) # L:P_FLAGS MRB_PROC_GIVEN
    end
    p
  end

  # ci に env が無ければ作って ci->u.env に置き、Proc に付ける
  # C: src/proc.c closure_setup
  def __fpga_closure_setup(ci, p)
    e = __fpga_ci_env(ci)
    up = __fpga_ld32(p + 24) # L:P_UPPER
    if e == 0 && up > 0
      tc = __fpga_ci_tclass(ci)
      e = __fpga_env_new(ci, __fpga_u16(__fpga_ld32(up + 8) + 0), __fpga_ld32(ci + 16), tc) # up->body.irep->nlocals L:P_BODY L:I_NLOCALS L:CI_STACK
      __fpga_st32(ci + 24, e) # ci->u.env L:CI_U
    end
    if e > 0
      __fpga_st32(p + 16, e) # L:P_ENV
      __fpga_st32(p + 12, __fpga_or(__fpga_ld32(p + 12), 1024)) # L:P_FLAGS L:PROC_ENVSET
      __fpga_field_write_barrier(p, e)
    end
  end

  # REnv を作る: 入れ物は見出しのクラスの欄、長さと blk の位置は見出しの flags、stack は窓の先頭、cxt は今の mrb_context
  # C: src/proc.c mrb_env_new
  def __fpga_env_new(ci, nstacks, stack, tc)
    __fpga_svars_reserve(__fpga_image(0)) # L:IMG_c
    e = __fpga_slot(tc, 20) # L:TT_ENV
    n = __fpga_and(__fpga_ld8(ci + 0), 15) # L:CI_N
    kw = __fpga_and(__fpga_shr(__fpga_ld8(ci + 0), 4), 1)
    bidx = 1 + (n == 15 ? 1 : n) + kw
    vis = __fpga_and(__fpga_ld8(ci + 2), 15) # MRB_ENV_COPY_FLAGS_FROM_CI L:CI_VIS
    flags = nstacks + bidx * 256 + vis * 65536 # MRB_ENV_SET_LEN / MRB_ENV_SET_BIDX / flags の 16〜19bit
    pr = __fpga_ld32(ci + 8) # L:CI_PROC
    if tc > 0 && pr > 0 && __fpga_and(__fpga_ld32(pr + 12), 3) == 0 # L:P_FLAGS MRB_PROC_CFUNC_P
      given = __fpga_and(__fpga_ld8(ci + 2), 16) > 0 || (__fpga_and(__fpga_ld32(pr + 12), 16384) == 0 && __fpga_given_class_env_p(pr)) # L:P_FLAGS L:CI_VIS L:CI_GIVEN_CLASS_BIT L:PROC_CREF
      flags += 16384 if given # MRB_ENV_SET_GIVEN_CLASS (flags の bit 14)
    end
    __fpga_st32(e + 4, __fpga_or(__fpga_and(__fpga_ld32(e + 4), 1792), __fpga_shl(flags, 12) + 20)) # L:H_FLAGS L:H_FLAGS_SHIFT L:TT_ENV (gc の色は残す)
    __fpga_st32(e + 8, stack) # L:E_STACK
    __fpga_st32(e + 12, __fpga_image(0)) # L:E_CXT mrb_state.c
    __fpga_st32(e + 16, __fpga_ld32(ci + 4)) # L:E_MID L:CI_MID
    e
  end

  # ブロックを self と定義の入れ物 c で呼ぶ (MRB_CI_SET_VISIBILITY_BREAK と MRB_CI_SET_GIVEN_CLASS)
  # C: src/vm.c yield_with_attr
  def __fpga_yield_with_class(b, args, self_, c)
    p = __fpga_addr(b)
    e = __fpga_proc_env(p)
    mid = e > 0 ? __fpga_mkval(4, __fpga_ld32(e + 16)) : nil # L:TAG_SYM L:E_MID
    __fpga_invoke(self_, p, args, nil, mid, __fpga_obj(c), nil, true) # c はクラスの番地
  end

  #: %a{place:microcode} (Integer p) -> Integer
  # C: include/mruby/proc.h MRB_PROC_ENV
  def __fpga_proc_env(p)
    __fpga_and(__fpga_ld32(p + 12), 1024) > 0 ? __fpga_ld32(p + 16) : 0 # L:P_FLAGS L:PROC_ENVSET L:P_ENV
  end

  # C: src/proc.c mrb_proc_eql
  def __fpga_proc_eql(a, b)
    return false unless __fpga_tag(a) == 7 && __fpga_tt(__fpga_addr(a)) == 16 # L:TAG_OBJ L:TT_PROC
    return false unless __fpga_tag(b) == 7 && __fpga_tt(__fpga_addr(b)) == 16 # L:TAG_OBJ L:TT_PROC
    p1 = __fpga_addr(a)
    p2 = __fpga_addr(b)
    p1 = __fpga_ld32(p1 + 24) while p1 > 0 && __fpga_and(__fpga_ld32(p1 + 12), 8192) > 0 # L:P_UPPER L:P_FLAGS L:PROC_ALIAS
    p2 = __fpga_ld32(p2 + 24) while p2 > 0 && __fpga_and(__fpga_ld32(p2 + 12), 8192) > 0 # L:P_UPPER L:P_FLAGS L:PROC_ALIAS
    return false if p1 == 0 || p2 == 0
    c1 = __fpga_and(__fpga_ld32(p1 + 12), 3) > 0 # L:P_FLAGS MRB_PROC_CFUNC_P (primitive と attr)
    c2 = __fpga_and(__fpga_ld32(p2 + 12), 3) > 0 # L:P_FLAGS
    return false unless c1 == c2
    return false unless __fpga_ld32(p1 + 8) == __fpga_ld32(p2 + 8) # L:P_BODY
    return true if c1
    __fpga_proc_env(p1) == __fpga_proc_env(p2)
  end

  # 引数の数 (irep の最初の OP_ENTER の aspec から。C の関数の Proc は caspec が無いので -1)。p は Proc の番地
  # C: src/proc.c mrb_proc_arity
  def __fpga_proc_arity(p)
    p = __fpga_ld32(p + 24) while p > 0 && __fpga_and(__fpga_ld32(p + 12), 8192) > 0 # L:P_UPPER L:P_FLAGS L:PROC_ALIAS
    return 0 if p == 0
    return 0 if __fpga_and(__fpga_ld32(p + 12), 3) == 2 # L:P_FLAGS L:PROC_IVGET attr_reader は MRB_PROC_NOARG
    return -1 unless __fpga_and(__fpga_ld32(p + 12), 3) == 0 # L:P_FLAGS L:PROC_IREP MRB_PROC_CFUNC_P (primitive と attr)
    irep = __fpga_ld32(p + 8) # L:P_BODY
    return 0 if irep == 0
    pc = __fpga_ld32(irep + 8) # L:I_ISEQ
    return 0 unless __fpga_ld8(pc) == 57 # L:OP_ENTER
    aspec = __fpga_or(__fpga_or(__fpga_shl(__fpga_ld8(pc + 1), 16), __fpga_shl(__fpga_ld8(pc + 2), 8)), __fpga_ld8(pc + 3)) # PEEK_W
    ma = __fpga_and(__fpga_shr(aspec, 18), 31) # MRB_ASPEC_REQ
    op = __fpga_and(__fpga_shr(aspec, 13), 31) # MRB_ASPEC_OPT
    ra = __fpga_and(__fpga_shr(aspec, 12), 1) # MRB_ASPEC_REST
    pa = __fpga_and(__fpga_shr(aspec, 7), 31) # MRB_ASPEC_POST
    key = __fpga_and(__fpga_shr(aspec, 2), 31) # MRB_ASPEC_KEY
    kw = key > 0 || __fpga_and(__fpga_shr(aspec, 1), 1) > 0 ? 1 : 0 # MRB_ASPEC_KDICT
    min = ma + pa
    min += 1 if key > 0 && __fpga_irep_keyreq_p(irep, aspec)
    return 0 - (min + 1) if ra > 0
    return 0 - (min + 1) if __fpga_and(__fpga_ld32(p + 12), 256) > 0 && (ma + op + pa + kw == min) == false # L:P_FLAGS L:PROC_STRICT
    min
  end

  # the instruction at pc, past an OP_EXT1/2/3 prefix: [pc か 0 (NULL), ext]
  # C: src/proc.c insn_ext
  def __fpga_insn_ext(pc, en)
    ext = 0
    if pc < en && (__fpga_ld8(pc) == 115 || __fpga_ld8(pc) == 116 || __fpga_ld8(pc) == 117) # L:OP_EXT1 L:OP_EXT2 L:OP_EXT3
      ext = __fpga_ld8(pc)
      pc += 1
    end
    [pc < en ? pc : 0, ext]
  end

  # the size of the operands of a BB instruction under the prefix ext
  # C: src/proc.c bb_size
  def __fpga_bb_size(ext)
    return 3 if ext == 115 || ext == 116 # L:OP_EXT1 L:OP_EXT2
    return 4 if ext == 117 # L:OP_EXT3
    2
  end

  # Whether any keyword parameter of the irep is required (OP_ENTER の後ろの命令を読む)
  # C: src/proc.c irep_keyreq_p
  def __fpga_irep_keyreq_p(irep, aspec)
    iseq = __fpga_ld32(irep + 8) # L:I_ISEQ
    pc = iseq + 4 # past OP_ENTER W
    en = iseq + __fpga_ld32(irep + 4) # L:I_ILEN
    op = __fpga_and(__fpga_shr(aspec, 13), 31) # MRB_ASPEC_OPT
    if op > 0
      pc += op * 3
      return false if pc + 3 > en || (__fpga_ld8(pc) == 38) == false # L:OP_JMP
      pc += 3 + __fpga_s16(pc + 1) # PEEK_S
    end
    i = 0
    while i < __fpga_and(__fpga_shr(aspec, 2), 31) # MRB_ASPEC_KEY
      return false if pc < iseq
      r = __fpga_insn_ext(pc, en)
      pc = __fpga_aref(r, 0)
      ext = __fpga_aref(r, 1)
      return false if pc == 0
      return true if __fpga_ld8(pc) == 60 # L:OP_KARG
      return false if (__fpga_ld8(pc) == 58) == false # L:OP_KEY_P
      pc += 1 + __fpga_bb_size(ext)
      # OP_JMPIF a S, to the keyword's OP_KARG
      r = __fpga_insn_ext(pc, en)
      pc = __fpga_aref(r, 0)
      ext = __fpga_aref(r, 1)
      return false if pc == 0 || (__fpga_ld8(pc) == 39) == false # L:OP_JMPIF
      pc += (ext == 115 || ext == 117) ? 3 : 2 # L:OP_EXT1 L:OP_EXT3
      return false if pc + 2 > en
      pc += 2 + __fpga_s16(pc) # PEEK_S
      return false if pc < iseq
      r = __fpga_insn_ext(pc, en)
      pc = __fpga_aref(r, 0)
      ext = __fpga_aref(r, 1)
      return false if pc == 0 || (__fpga_ld8(pc) == 60) == false # L:OP_KARG
      pc += 1 + __fpga_bb_size(ext)
      i += 1
    end
    false
  end

  # ci->u が REnv なら それ、でなければ 0
  #: %a{place:microcode} (Integer ci) -> Integer
  # C: src/vm.c mrb_vm_ci_env
  def __fpga_ci_env(ci)
    u = __fpga_ld32(ci + 24) # L:CI_U
    return 0 if u == 0
    __fpga_and(__fpga_ld32(u + 4), 255) == 20 ? u : 0 # L:H_FLAGS L:TT_ENV
  end

# スタックを指している env を閉じる: 中身を確保して写す (長さ 0 なら中身無し)。noraise の道 (確保できない時) は写し元どおり
# C: src/vm.c mrb_env_unshare
def __fpga_env_unshare(e, noraise)
  len = __fpga_and(__fpga_shr(__fpga_ld32(e + 4), 12), 255) # L:H_FLAGS L:H_FLAGS_SHIFT MRB_ENV_LEN
  if len == 0
    __fpga_st32(e + 8, 0) # L:E_STACK
    __fpga_st32(e + 12, 0) # L:E_CXT MRB_ENV_CLOSE
    __fpga_env_clear_svar(e)
    return true
  end
  live = __fpga_image(1051) # L:IMG_gc_live
  p = __fpga_malloc_simple(len * 16) # L:VALUE
  if (live == __fpga_image(1051)) == false && __fpga_object_dead_p(e) # L:IMG_gc_live
    __fpga_free(p)
    return true
  elsif p > 0
    __fpga_copy(p, __fpga_ld32(e + 8), len * 16) # L:E_STACK L:VALUE stack_copy
    __fpga_st32(e + 8, p) # L:E_STACK
    __fpga_st32(e + 12, 0) # L:E_CXT MRB_ENV_CLOSE
    __fpga_env_clear_svar(e)
    __fpga_write_barrier(e)
    return true
  end
  __fpga_st32(e + 8, 0) # L:E_STACK
  __fpga_st32(e + 12, 0) # L:E_CXT
  __fpga_env_clear_svar(e)
  __fpga_st32(e + 4, __fpga_and(__fpga_ld32(e + 4), __fpga_xor(__fpga_shl(16383, 12), -1))) # L:H_FLAGS MRB_ENV_SET_LEN(e, 0) と MRB_ENV_SET_BIDX(e, 0)
  __fpga_raise_nomemory unless noraise
  false
end

# C: include/mruby/internal.h MRB_ENV_CLEAR_SVAR
def __fpga_env_clear_svar(e)
  __fpga_st32(e + 4, __fpga_and(__fpga_ld32(e + 4), __fpga_xor(134217728, -1))) # L:H_FLAGS L:ENV_SVAR
end

# mrb_env_unshare の、svar の slot の分も 1 度に確保して入れる形 (sv は入れ物か転送の env の番地、0 でない)
# C: src/vm.c env_unshare_with_svar
def __fpga_env_unshare_with_svar(e, sv, noraise)
  len = __fpga_and(__fpga_shr(__fpga_ld32(e + 4), 12), 255) # L:H_FLAGS L:H_FLAGS_SHIFT MRB_ENV_LEN
  live = __fpga_image(1051) # L:IMG_gc_live
  p = __fpga_malloc_simple((len + 1) * 16) # L:VALUE MRB_ENV_SVAR_STACK_SIZE
  if (live == __fpga_image(1051)) == false && __fpga_object_dead_p(e) # L:IMG_gc_live
    __fpga_free(p)
    return true
  elsif p > 0
    __fpga_copy(p, __fpga_ld32(e + 8), len * 16) # L:E_STACK L:VALUE stack_copy
    __fpga_st32(e + 8, p) # L:E_STACK
    __fpga_st32(e + 12, 0) # L:E_CXT MRB_ENV_CLOSE
    __fpga_st32(e + 4, __fpga_or(__fpga_ld32(e + 4), 134217728)) # L:H_FLAGS L:ENV_SVAR MRB_ENV_SET_SVAR
    __fpga_stv(p + len * 16, __fpga_obj(sv)) # L:VALUE MRB_ENV_SVAR_SLOT
    __fpga_write_barrier(e)
    return true
  end
  __fpga_st32(e + 8, 0) # L:E_STACK
  __fpga_st32(e + 12, 0) # L:E_CXT
  __fpga_env_clear_svar(e)
  __fpga_st32(e + 4, __fpga_and(__fpga_ld32(e + 4), __fpga_xor(__fpga_shl(16383, 12), -1))) # L:H_FLAGS MRB_ENV_SET_LEN(e, 0) と MRB_ENV_SET_BIDX(e, 0)
  __fpga_raise_nomemory unless noraise
  false
end

# C: src/vm.c mrb_env_detach
def __fpga_env_detach(e, sv, noraise)
  return __fpga_env_unshare(e, noraise) if sv == 0
  __fpga_env_unshare_with_svar(e, sv, noraise)
end

  # 巻き戻しの前に、捨てる ci (上から ci の 1 つ上まで、ret なら ci 自身も) の env を閉じてから、巻き戻しの primitive を呼び直す。
  # 回路の cipop は確保しない (計画 S6 §3.4 R5)。回路は閉じる env があると primitive をこの罠にする
  # C: src/vm.c cipop
  def __fpga_unwind_close(ci, x, ret)
    k = __fpga_ld32(__fpga_image(0) + 12) # L:IMG_c L:CTX_CI
    last = ret ? ci : ci + 64 # L:CI_SIZE
    while k >= last
      e = __fpga_ci_env(k)
      if e > 0 && __fpga_ld32(e + 12) > 0 # L:E_CXT MRB_ENV_ONSTACK_P
        # the container escapes with the locals; a scopeless frame hands on its owner's (svar_owner_adopt)
        c = __fpga_image(0) # L:IMG_c
        sv = __fpga_ci_svar(c, k)
        sv = __fpga_svar_owner_adopt(k) if sv == 0 && __fpga_svar_scopeless_frame_p(k)
        __fpga_env_detach(e, sv, false)
      end
      k -= 64 # L:CI_SIZE
    end
    return __fpga_unwind_ret(ci, x) if ret
    __fpga_unwind(ci, x)
  end

  # 値を 2 つ以上に分けて受ける lambda か (Symbol#to_proc と Method#to_proc の物は除く)
  # C: src/proc.c mrb_proc_takes_values_p
  def __fpga_proc_takes_values_p(p)
    f = __fpga_ld32(p + 12) # L:P_FLAGS
    return false if __fpga_and(f, 256) == 0 || __fpga_and(f, 3) > 0 || p < __fpga_image(1085) # L:PROC_STRICT L:IMG_heap_start MRB_PROC_CFUNC_P MRB_PROC_ALIAS_P
    irep = __fpga_ld32(p + 8) # L:P_BODY
    return false if irep == 0
    iseq = __fpga_ld32(irep + 8) # L:I_ISEQ
    return false unless __fpga_ld8(iseq) == 57 # L:OP_ENTER
    aspec = __fpga_shr(__fpga_u32(iseq + 1), 8) # PEEK_W
    req = __fpga_and(__fpga_shr(aspec, 18), 31) + __fpga_and(__fpga_shr(aspec, 7), 31) # MRB_ASPEC_REQ MRB_ASPEC_POST
    rest = __fpga_and(__fpga_shr(aspec, 12), 1) # MRB_ASPEC_REST
    return false if req + __fpga_and(__fpga_shr(aspec, 13), 31) < 2 && (req == 1 && rest > 0) == false # MRB_ASPEC_OPT
    e = __fpga_proc_env(p)
    return true if e == 0 || (__fpga_ld32(e + 16) == __fpga_addr(:to_proc)) == false || __fpga_ld32(e + 8) == 0 # L:E_MID L:E_STACK
    (__fpga_tag(__fpga_ldv(__fpga_ld32(e + 8))) == 4) == false # L:E_STACK L:TAG_SYM
  end

  # ci の target class (env があれば env の見出しのクラス)
  #: %a{place:microcode} (Integer ci) -> Integer
  # C: src/vm.c mrb_vm_ci_target_class
  def __fpga_ci_tclass(ci)
    e = __fpga_ci_env(ci)
    e == 0 ? __fpga_ld32(ci + 24) : __fpga_ld32(e) # L:CI_U L:H_CLASS
  end
end

class Object
  # 初期化済み (body がある) なら何もしない。e (env / target_class) は両方の欄を写す
  # C: src/proc.c mrb_proc_copy
  def __fpga_proc_copy(a, b)
    return if __fpga_ld32(a + 8) > 0 # L:P_BODY
    __fpga_st32(a + 12, __fpga_ld32(b + 12)) # L:P_FLAGS
    __fpga_st32(a + 8, __fpga_ld32(b + 8)) # L:P_BODY
    __fpga_st32(a + 24, __fpga_ld32(b + 24)) # L:P_UPPER
    __fpga_st32(a + 16, __fpga_ld32(b + 16)) # L:P_ENV
    __fpga_st32(a + 20, __fpga_ld32(b + 20)) # L:P_TCLASS
    irep = __fpga_lvspace_irep(a)
    __fpga_irep_incref(irep) if irep > 0
  end
end

class Proc
  # C: src/proc.c proc_eql
  def ==(other)
    __fpga_proc_eql(self, other)
  end

  alias eql? == # proc.c は == と eql? に同じ関数 proc_eql を置く

  # irep の番地 ^ (env >> 2) ^ MRB_TT_PROC
  # C: src/proc.c proc_arity
  def arity
    __fpga_proc_arity(__fpga_addr(self))
  end

  # C: src/proc.c proc_hash
  def hash
    p = __fpga_addr(self)
    __fpga_xor(__fpga_xor(__fpga_ld32(p + 8), __fpga_shr(__fpga_proc_env(p), 2)), 16) # L:P_BODY L:TT_PROC
  end

  # 写した Proc はいつも orphan (元のメソッドから break / return できない)
  # C: src/proc.c mrb_proc_init_copy
  def initialize_copy(proc)
    __fpga_raise(ArgumentError, "not a proc") unless __fpga_tag(proc) == 7 && __fpga_tt(__fpga_addr(proc)) == 16 # L:TAG_OBJ L:TT_PROC check_proc
    __fpga_proc_copy(__fpga_addr(self), __fpga_addr(proc))
    __fpga_st32(__fpga_addr(self) + 12, __fpga_or(__fpga_ld32(__fpga_addr(self) + 12), 512)) # L:P_FLAGS L:PROC_ORPHAN
    self
  end

  # Proc.new { } (proc.c の mrb_proc_s_new): ブロックの Proc を写し、initialize を送る。呼んだ所の env を持つ strict でない Proc は ORPHAN
  # C: src/proc.c mrb_proc_s_new
  def self.new(&blk)
    __fpga_raise(ArgumentError, "no block given") if __fpga_tag(blk) == 0 # L:TAG_NIL mrb_get_args の &!
    p = __fpga_slot(__fpga_addr(self), 16) # L:TT_PROC
    __fpga_proc_copy(p, __fpga_addr(blk))
    proc = __fpga_obj(p)
    __fpga_sendv(proc, :initialize, [], proc, true)
    ci = __fpga_ld32(__fpga_image(0) + 12) # L:IMG_c L:CTX_CI
    if __fpga_and(__fpga_ld32(p + 12), 256) == 0 && ci > __fpga_cibase && __fpga_proc_env(p) == __fpga_ld32(ci - 64 + 24) # L:P_FLAGS L:PROC_STRICT L:CI_SIZE L:CI_U
      __fpga_st32(p + 12, __fpga_or(__fpga_ld32(p + 12), 512)) # L:P_FLAGS L:PROC_ORPHAN
    end
    proc
  end
end

# mruby-proc-ext (src/proc.c) の C
class Object
  # irep の pc の [file の名前 (String), 行] か、場所が分からなければ nil (mrb_debug_get_position の FALSE)
  # C: src/debug.c mrb_debug_get_position
  def __fpga_debug_file_line(irep, pc)
    debug = __fpga_ld32(irep + 44) # L:I_DEBUG
    return nil unless pc >= 0 && pc < __fpga_ld32(irep + 4) && debug > 0 # L:I_ILEN
    f = __fpga_debug_get_file(debug, pc)
    line = __fpga_debug_get_line(f, pc)
    return nil unless line > 0
    [__fpga_sym_str(__fpga_ld32(f + 4)), line] # L:DF_FILENAME
  end

  # C の関数 (firmware の Proc も、D41) は nil。alias の Proc は元の Proc の irep
  # C: mrbgems/mruby-proc-ext/src/proc.c mrb_proc_source_location
  def __fpga_proc_source_location(p)
    return nil if __fpga_bt_cfunc_p(p) # MRB_PROC_CFUNC_P
    p = __fpga_ld32(p + 24) if __fpga_and(__fpga_ld32(p + 12), 8192) > 0 # L:P_FLAGS L:PROC_ALIAS L:P_UPPER
    __fpga_debug_file_line(__fpga_ld32(p + 8), 0) # L:P_BODY mrb_assoc_new(filename, line)
  end
end

class Proc
  # C: mrbgems/mruby-proc-ext/src/proc.c proc_lambda_p
  def lambda?
    __fpga_and(__fpga_ld32(__fpga_addr(self) + 12), 256) > 0 # L:P_FLAGS L:PROC_STRICT
  end

  # C: mrbgems/mruby-proc-ext/src/proc.c proc_source_location
  def source_location
    __fpga_proc_source_location(__fpga_addr(self))
  end

  # "#<Proc:0x... file:line (lambda)>"
  # C: mrbgems/mruby-proc-ext/src/proc.c proc_inspect
  def inspect
    p = __fpga_addr(self)
    str = "#<Proc:"
    __fpga_str_cat_str(str, __fpga_ptr_to_str(p))
    unless __fpga_bt_cfunc_p(p) # MRB_PROC_CFUNC_P
      __fpga_str_cat_str(str, " ")
      loc = __fpga_debug_file_line(__fpga_ld32(p + 8), 0) # L:P_BODY
      if __fpga_tag(loc) == 0 # L:TAG_NIL
        __fpga_str_cat_str(str, "-:-")
      else
        __fpga_str_cat_str(str, __fpga_aref(loc, 0))
        __fpga_str_cat_str(str, ":")
        __fpga_str_cat_str(str, __fpga_int_to_cstr(__fpga_aref(loc, 1), 10)) # mrb_str_concat(mrb, str, mrb_fixnum_value(line))
      end
    end
    __fpga_str_cat_str(str, " (lambda)") if __fpga_and(__fpga_ld32(p + 12), 256) > 0 # L:P_FLAGS L:PROC_STRICT
    __fpga_str_cat_str(str, ">")
    str
  end

  alias to_s inspect # proc-ext は inspect と to_s に同じ関数 proc_inspect を置く

  # C: mrbgems/mruby-proc-ext/src/proc.c mrb_proc_parameters
  def parameters
    __fpga_proc_parameters(__fpga_addr(self))
  end
end

class Object
  # [種類, 名前]。名前の無い引数は [種類]
  # C: mrbgems/mruby-proc-ext/src/proc.c param_push
  def __fpga_param_push(params, type, lv, nlv, idx)
    a = [type]
    sym = lv > 0 && idx < nlv ? __fpga_ld32(lv + idx * 4) : 4294967295 # L:NULL_SYM
    __fpga_ary_push(a, __fpga_mkval(4, sym)) if (sym == 4294967295) == false # L:TAG_SYM L:NULL_SYM
    __fpga_ary_push(params, a)
  end

  # 引数の種類と名前の並び。種類は OP_ENTER の aspec から、名前は irep の lv から。C の関数 (像の Proc、D41) は
  # firmware の def の引数を caspec の代わりにし、名前は無い (D186)
  # C: mrbgems/mruby-proc-ext/src/proc.c mrb_proc_parameters (D186)
  def __fpga_proc_parameters(pr)
    while __fpga_and(__fpga_ld32(pr + 12), 8192) > 0 # L:P_FLAGS L:PROC_ALIAS
      pr = __fpga_ld32(pr + 24) # L:P_UPPER
      return [] if pr == 0
    end
    return [] if __fpga_and(__fpga_ld32(pr + 12), 3) > 0 # L:P_FLAGS primitive と attr
    cfunc = __fpga_bt_cfunc_p(pr) # MRB_PROC_CFUNC_P
    irep = __fpga_ld32(pr + 8) # L:P_BODY
    return [] if irep == 0
    lv = cfunc ? 0 : __fpga_ld32(irep + 52) # L:I_LV
    iseq = __fpga_ld32(irep + 8) # L:I_ISEQ
    return [] if (lv == 0 && cfunc == false) || (__fpga_ld8(iseq) == 57) == false # L:OP_ENTER
    aspec = __fpga_shr(__fpga_u32(iseq + 1), 8) # PEEK_W(irep->iseq+1) (3 バイト)
    nlv = __fpga_u16(irep + 0) - 1 # L:I_NLOCALS
    req = cfunc == false && __fpga_and(__fpga_ld32(pr + 12), 256) > 0 ? :req : :opt # L:P_FLAGS L:PROC_STRICT
    ma = __fpga_and(__fpga_shr(aspec, 18), 31) # MRB_ASPEC_REQ
    oa = __fpga_and(__fpga_shr(aspec, 13), 31) # MRB_ASPEC_OPT
    ra = __fpga_and(__fpga_shr(aspec, 12), 1) # MRB_ASPEC_REST
    pa = __fpga_and(__fpga_shr(aspec, 7), 31) # MRB_ASPEC_POST
    ka = __fpga_and(__fpga_shr(aspec, 2), 31) # MRB_ASPEC_KEY
    kd = __fpga_and(__fpga_shr(aspec, 1), 1) # MRB_ASPEC_KDICT
    ba = __fpga_and(aspec, 1) # MRB_ASPEC_BLOCK
    if cfunc # firmware の **kw は C の関数の aspec に無い (D186)
      ka = 0
      kd = 0
    end
    params = []
    # OP_ENTER が埋める register の順: 位置の引数、キーワードか ** がある時のキーワードの辞書、ブロック、
    # 名前のあるブロックの写しとキーワード
    i = 0
    j = 0
    while j < ma
      __fpga_param_push(params, req, lv, nlv, i)
      i += 1
      j += 1
    end
    j = 0
    while j < oa
      __fpga_param_push(params, :opt, lv, nlv, i)
      i += 1
      j += 1
    end
    if ra > 0
      __fpga_param_push(params, :rest, lv, nlv, i)
      i += 1
    end
    j = 0
    while j < pa
      __fpga_param_push(params, req, lv, nlv, i)
      i += 1
      j += 1
    end
    kidx = -1
    if ka > 0 || kd > 0
      kidx = i
      i += 1
    end
    bidx = i
    i += 1
    i += 1 if ba > 0
    j = 0
    while j < ka
      __fpga_param_push(params, :key, lv, nlv, i)
      i += 1
      j += 1
    end
    if kd > 0
      # **nil は辞書の名前を、変数に付けられない "**nil" にする
      sym = kidx < nlv ? __fpga_ld32(lv + kidx * 4) : 4294967295 # L:NULL_SYM
      tab = __fpga_image(1076) # L:IMG_symtbl
      name = (sym == 4294967295) == false && __fpga_ld32(tab + sym * 8 + 4) == 5 # L:NULL_SYM mrb_sym_name_len
      n = name ? __fpga_ld32(tab + sym * 8) : 0
      name = name && __fpga_ld8(n) == 42 && __fpga_ld8(n + 1) == 42 && __fpga_ld8(n + 2) == 110 && __fpga_ld8(n + 3) == 105 && __fpga_ld8(n + 4) == 108 # memcmp(name, "**nil", 5)
      if name
        __fpga_param_push(params, :nokey, 0, 0, 0)
      else
        __fpga_param_push(params, :keyrest, lv, nlv, kidx)
      end
    end
    __fpga_param_push(params, :block, lv, nlv, bidx + 1) if ba > 0
    __fpga_param_push(params, :noblock, 0, 0, 0) if __fpga_and(__fpga_shr(aspec, 23), 1) > 0 # MRB_ASPEC_NOBLOCK
    params
  end
end

module Kernel
  # C: mrbgems/mruby-proc-ext/src/proc.c kernel_proc
  def self.proc(&blk)
    __fpga_raise(ArgumentError, "no block given") if __fpga_tag(blk) == 0 # L:TAG_NIL mrb_get_args の &!
    blk
  end

  # C: mrbgems/mruby-proc-ext/src/proc.c kernel_proc
  def proc(&blk)
    __fpga_raise(ArgumentError, "no block given") if __fpga_tag(blk) == 0 # L:TAG_NIL mrb_get_args の &!
    blk
  end
end
