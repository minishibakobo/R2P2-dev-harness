# firmware: 特別な変数 ($~ ほか) の持ち主の解き方 (vm.c の svar の所)。mrb_context の svars (ci ごとの入れ物)、
# 閉じた env の locals の後ろの slot、RSvar (MRB_TT_SVAR) の物。firmware のフレーム (像の中の Proc) は C の関数のフレーム
# (MRB_PROC_CFUNC_P) として扱う (D41、D80)。svar_owner_from の出力 (*cip、*ocp、*envp) は像の語 svar_owner に (D171)
class Object
  # C: src/vm.c svar_own_scope_p
  def __fpga_svar_own_scope_p(p)
    f = __fpga_ld32(p + 12) # L:P_FLAGS
    __fpga_and(f, 2048) > 0 && (__fpga_and(f, 1024) == 0 || __fpga_and(f, 16384) > 0) # L:PROC_SCOPE L:PROC_ENVSET L:PROC_CREF MRB_PROC_LVAR_BOUNDARY_P
  end

  # C: src/vm.c svar_scope_env
  def __fpga_svar_scope_env(p)
    e = __fpga_proc_env(p)
    return 0 if e == 0
    while true
      up = __fpga_ld32(p + 24) # L:P_UPPER
      return e if up == 0 || __fpga_bt_cfunc_p(up) || __fpga_svar_own_scope_p(up)
      upenv = __fpga_proc_env(up)
      return e if upenv == 0
      p = up
      e = upenv
    end
  end

  #: %a{place:microcode} (Integer ci) -> bool
  # C: src/vm.c svar_scopeless_frame_p
  def __fpga_svar_scopeless_frame_p(ci)
    p = __fpga_ld32(ci + 8) # L:CI_PROC
    p > 0 && __fpga_bt_cfunc_p(p) == false && __fpga_and(__fpga_ld32(p + 12), 2048) == 0 && __fpga_and(__fpga_ld32(p + 12), 1024) == 0 # L:P_FLAGS L:PROC_SCOPE L:P_FLAGS L:PROC_ENVSET
  end

  # 閉じた env の svar の slot の番地 (0 は無し)
  # C: src/vm.c env_svar_slot
  def __fpga_env_svar_slot(e)
    return 0 if __fpga_ld32(e + 12) > 0 # L:E_CXT MRB_ENV_ONSTACK_P
    f = __fpga_ld32(e + 4) # L:H_FLAGS
    return 0 if __fpga_and(f, 134217728) == 0 # L:ENV_SVAR
    __fpga_ld32(e + 8) + __fpga_and(__fpga_shr(f, 12), 255) * 16 # L:E_STACK L:H_FLAGS_SHIFT L:VALUE MRB_ENV_SVAR_SLOT(stack, len)
  end

  # C: src/vm.c svar_slot_ensure
  def __fpga_svar_slot_ensure(e)
    slot = __fpga_env_svar_slot(e)
    return slot if slot > 0
    len = __fpga_and(__fpga_shr(__fpga_ld32(e + 4), 12), 255) # L:H_FLAGS L:H_FLAGS_SHIFT MRB_ENV_LEN
    stack = __fpga_realloc(__fpga_ld32(e + 8), (len + 1) * 16) # L:E_STACK L:VALUE MRB_ENV_SVAR_STACK_SIZE
    __fpga_st32(e + 8, stack) # L:E_STACK
    __fpga_stv(stack + len * 16, nil) # L:VALUE
    __fpga_st32(e + 4, __fpga_or(__fpga_ld32(e + 4), 134217728)) # L:H_FLAGS L:ENV_SVAR MRB_ENV_SET_SVAR
    stack + len * 16 # L:VALUE
  end

  # 持ち主: 像の語 svar_owner の 3 語に (ci、その context、env)
  # C: src/vm.c svar_owner_from (D171)
  def __fpga_svar_owner_from(c, top)
    wc = c
    ci = top
    __fpga_st32(1124 * 4, 0) # L:IMG_svar_owner L:WORD *cip = NULL
    __fpga_st32(1125 * 4, c) # L:WORD *ocp = c
    __fpga_st32(1126 * 4, 0) # L:WORD *envp = NULL
    while ci > __fpga_ld32(wc + 16) # L:CTX_CIBASE
      p = __fpga_ld32(ci + 8) # L:CI_PROC
      if p > 0 && __fpga_bt_cfunc_p(p) == false
        if __fpga_svar_own_scope_p(p)
          __fpga_st32(1124 * 4, ci) # L:IMG_svar_owner L:WORD
          __fpga_st32(1125 * 4, wc) # L:WORD
          return
        end
        e = __fpga_svar_scope_env(p)
        if e == 0 # a scopeless frame: reads and writes pass through to the scope below
          ci -= 64 # L:CI_SIZE
          next
        end
        while true
          base = __fpga_ld32(c + 16) # L:CTX_CIBASE
          rp = __fpga_ld32(base + 8) # L:CI_PROC
          if rp > 0 && __fpga_bt_cfunc_p(rp) == false && __fpga_and(__fpga_ld32(rp + 12), 2048) == 0 && __fpga_svar_scope_env(rp) == e # L:P_FLAGS L:PROC_SCOPE
            __fpga_st32(1124 * 4, base) # L:IMG_svar_owner L:WORD
            __fpga_st32(1125 * 4, c) # L:WORD
            return
          end
          break if __fpga_ld32(e + 12) > 0 # L:E_CXT MRB_ENV_ONSTACK_P
          return if __fpga_ld32(e + 8) == 0 # L:E_STACK
          slot = __fpga_env_svar_slot(e)
          if slot == 0
            __fpga_st32(1126 * 4, e) # L:WORD
            return
          end
          fwd = __fpga_ldv(slot)
          unless __fpga_tag(fwd) == 7 && __fpga_tt(__fpga_addr(fwd)) == 20 # L:TAG_OBJ L:TT_ENV
            __fpga_st32(1126 * 4, e) # L:WORD
            return
          end
          e = __fpga_addr(fwd) # a scopeless frame's env, forwarded on teardown to the env of the scope below the load
        end
        oc = __fpga_ld32(e + 12) # L:E_CXT
        s = oc == wc ? ci - 64 : __fpga_ld32(oc + 12) # L:CI_SIZE L:CTX_CI
        obase = __fpga_ld32(oc + 16) # L:CTX_CIBASE
        until __fpga_ci_env(s) == e
          return if s == obase
          s -= 64 # L:CI_SIZE
        end
        if s > obase && __fpga_svar_scopeless_frame_p(s)
          wc = oc
          ci = s - 64 # L:CI_SIZE
          next
        end
        __fpga_st32(1124 * 4, s) # L:IMG_svar_owner L:WORD
        __fpga_st32(1125 * 4, oc) # L:WORD
        return
      end
      ci -= 64 # L:CI_SIZE
    end
    __fpga_st32(1124 * 4, __fpga_ld32(wc + 16)) # L:IMG_svar_owner L:WORD L:CTX_CIBASE
    __fpga_st32(1125 * 4, wc) # L:WORD
  end

  # C: src/vm.c svar_owner
  def __fpga_svar_owner
    c = __fpga_image(0) # L:IMG_c
    __fpga_svar_owner_from(c, __fpga_ld32(c + 12)) # L:CTX_CI
  end

  # C: src/vm.c svar_new
  def __fpga_svar_new
    sv = __fpga_slot(0, 30) # L:TT_SVAR MRB_OBJ_ALLOC(mrb, MRB_TT_SVAR, NULL)
    slots = __fpga_malloc(2 * 16) # L:MRB_SVAR_MAX L:VALUE
    __fpga_stv(slots, nil)
    __fpga_stv(slots + 16, nil) # L:VALUE
    __fpga_st32(sv + 8, slots) # L:SV_SLOTS
    sv
  end

  # 解いた持ち主 (像の語 svar_owner) の入れ物。無ければ 0
  # C: src/vm.c svar_owner_container
  def __fpga_svar_owner_container
    ci = __fpga_image(1124) # L:IMG_svar_owner
    return __fpga_ci_svar(__fpga_image(1125), ci) if ci > 0
    e = __fpga_image(1126)
    if e > 0
      slot = __fpga_env_svar_slot(e)
      if slot > 0
        v = __fpga_ldv(slot)
        return __fpga_addr(v) if __fpga_tag(v) == 7 && __fpga_tt(__fpga_addr(v)) == 30 # L:TAG_OBJ L:TT_SVAR
      end
    end
    0
  end

  #: %a{place:microcode} (Integer c, Integer ci) -> Integer
  # C: include/mruby/internal.h mrb_ci_svar
  def __fpga_ci_svar(c, ci)
    svars = __fpga_ld32(c + 24) # L:CTX_SVARS
    return 0 if svars == 0
    __fpga_ld32(svars + __fpga_shr(ci - __fpga_ld32(c + 16), 6) * 4) # L:CTX_CIBASE L:CI_SIZE (64 は 6 bit)
  end

  # C: src/vm.c mrb_ci_svar_set
  def __fpga_ci_svar_set(c, ci, sv)
    svars = __fpga_ld32(c + 24) # L:CTX_SVARS
    if svars == 0
      return if sv == 0
      __fpga_st32(1123 * 4, 1) # L:IMG_svar_used L:WORD mrb->svar_used = TRUE
      svars = __fpga_calloc(__fpga_shr(__fpga_ld32(c + 20) - __fpga_ld32(c + 16), 6), 4) # L:CTX_CIEND L:CTX_CIBASE
      __fpga_st32(c + 24, svars) # L:CTX_SVARS
    end
    __fpga_st32(svars + __fpga_shr(ci - __fpga_ld32(c + 16), 6) * 4, sv) # L:CTX_CIBASE
  end

  # C: src/vm.c mrb_svars_reserve
  def __fpga_svars_reserve(c)
    return if __fpga_image(1123) == 0 || __fpga_ld32(c + 24) > 0 # L:IMG_svar_used L:CTX_SVARS
    __fpga_st32(c + 24, __fpga_calloc(__fpga_shr(__fpga_ld32(c + 20) - __fpga_ld32(c + 16), 6), 4)) # L:CTX_SVARS L:CTX_CIEND L:CTX_CIBASE
  end

  # 今の持ち主の入れ物 (無ければ作る)。top は解き始める ci (C は mrb->c->ci。cipop の svar_owner_adopt は降ろす ci)
  # C: src/vm.c svar_owner_force
  def __fpga_svar_owner_force(top)
    c = __fpga_image(0) # L:IMG_c
    __fpga_svar_owner_from(c, top)
    sv = __fpga_svar_owner_container
    return sv if sv > 0
    sv = __fpga_svar_new
    __fpga_svar_owner_from(c, top) # the allocation may have run a collection: resolve again
    moved = __fpga_svar_owner_container
    return moved if moved > 0
    ci = __fpga_image(1124) # L:IMG_svar_owner
    if ci > 0
      __fpga_ci_svar_set(__fpga_image(1125), ci, sv) # a task context or the running one: no barrier (no Fiber, D132)
      return sv
    end
    e = __fpga_image(1126)
    if e > 0
      slot = __fpga_svar_slot_ensure(e)
      __fpga_stv(slot, __fpga_obj(sv))
      __fpga_write_barrier(e)
      return sv
    end
    0
  end

  # フレームの env が逃げる時に持っていく物 (入れ物か、持ち主の env への転送)。GC の印の途中でも呼ぶので確保しない
  # C: src/vm.c mrb_svar_frame_container
  def __fpga_svar_frame_container(c, ci)
    own = __fpga_ci_svar(c, ci)
    return own if own > 0 || __fpga_svar_scopeless_frame_p(ci) == false
    __fpga_svar_owner_from(c, ci)
    oci = __fpga_image(1124) # L:IMG_svar_owner
    oc = __fpga_image(1125)
    oe = __fpga_image(1126)
    return 0 if oc == c && oci == __fpga_ld32(c + 16) # L:CTX_CIBASE
    sv = __fpga_svar_owner_container
    return sv if sv > 0
    fwd = oci > 0 ? __fpga_ci_env(oci) : oe
    return 0 if fwd == 0 || fwd == __fpga_ci_env(ci)
    fwd
  end

  # C: src/vm.c mrb_vm_svar_get
  def __fpga_vm_svar_get(key)
    __fpga_svar_owner
    sv = __fpga_svar_owner_container
    return nil if sv == 0
    __fpga_ldv(__fpga_ld32(sv + 8) + key * 16) # L:SV_SLOTS L:VALUE
  end

  # C: src/vm.c mrb_vm_svar_set
  def __fpga_vm_svar_set(key, v)
    if __fpga_tag(v) == 0 # L:TAG_NIL
      __fpga_svar_owner
      sv = __fpga_svar_owner_container
      return if sv == 0
    else
      c = __fpga_image(0) # L:IMG_c
      sv = __fpga_svar_owner_force(__fpga_ld32(c + 12)) # L:CTX_CI
      return if sv == 0
    end
    __fpga_stv(__fpga_ld32(sv + 8) + key * 16, v) # L:SV_SLOTS L:VALUE
    __fpga_write_barrier(sv) if __fpga_tag(v) == 7 # L:TAG_OBJ mrb_immediate_p
  end

  # cipop の svar_owner_adopt。確保の失敗を MRB_TRY で捕まえて pop の後に上げる所は写さない (D172)
  # C: src/vm.c svar_owner_adopt (D172)
  def __fpga_svar_owner_adopt(top)
    __fpga_svar_owner_force(top)
  end
end
