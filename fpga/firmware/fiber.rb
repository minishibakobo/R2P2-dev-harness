# mruby-fiber (src/fiber.c) の C。切り替えは C の VM の道 (fiber_switch の vmexec が偽) を写す (計画の 18.):
# firmware が mrb->c を置いて __fpga_ctx_switch を呼ぶと、回路は mrb->c の context の一番上の ci (前に切り替えた firmware の
# フレーム、同じ primitive の SEND で待つ) へ値を返して続ける。呼んだフレームは元の context の一番上で待つ。
# C の関数の中からの resume (C の vmexec の道) はまだ写していない (D182)

class Object
  # C: mrbgems/mruby-fiber/src/fiber.c init_fiber (D182)
  def __fpga_init_fiber(f, p)
    __fpga_raise(RuntimeError, "cannot initialize twice") if __fpga_ld32(f + 8) > 0 # L:FB_CXT
    __fpga_raise(FiberError, "tried to create Fiber from C defined method") if __fpga_bt_cfunc_p(p) # MRB_PROC_CFUNC_P
    c = __fpga_malloc(44) # L:FIBER_CTX_SIZE
    __fpga_fill(c, 0, 44) # L:FIBER_CTX_SIZE mrb_context_zero
    __fpga_st32(c + 36, __fpga_fiber_root(__fpga_image(0))) # L:FIBER_CTX_ROOT L:IMG_c 根は作った時の context の根 (D183)
    slen = 64 # L:FIBER_STACK_INIT_SIZE
    nregs = __fpga_u16(__fpga_ld32(p + 8) + 2) # L:P_BODY L:I_NREGS
    slen += nregs if nregs > slen
    slen += 512 # L:STACK_RESERVE (D140)
    cnum = 4 + 48 # L:FIBER_CI_INIT_SIZE L:CI_RESERVE (D140)
    stbase = __fpga_malloc_simple(slen * 16) # L:VALUE
    cibase = __fpga_malloc_simple(cnum * 64) # L:CI_SIZE
    if stbase == 0 || cibase == 0
      __fpga_free(stbase)
      __fpga_free(cibase)
      __fpga_free(c)
      __fpga_exc_raise(__fpga_obj(__fpga_image(1080))) # L:IMG_nomem_err
    end
    __fpga_st32(f + 8, c) # L:FB_CXT
    __fpga_st32(c + 4, stbase) # L:CTX_STBASE
    __fpga_st32(c + 8, stbase + slen * 16) # L:CTX_STEND L:VALUE
    __fpga_fill(stbase + 16, 0, (slen - 1) * 16) # L:VALUE SET_NIL_VALUE を stbase + 1 から stend まで
    __fpga_stv(stbase, __fpga_ldv(__fpga_ld32(__fpga_ld32(__fpga_image(0) + 12) + 16))) # L:IMG_c L:CTX_CI L:CI_STACK copy receiver from a block (mrb->c->ci->stack[0])
    __fpga_st32(c + 16, cibase) # L:CTX_CIBASE
    __fpga_st32(c + 20, cibase + cnum * 64) # L:CTX_CIEND L:CI_SIZE
    __fpga_fill(cibase, 0, 64) # L:CI_SIZE ci_zero
    __fpga_st32(cibase + 24, __fpga_proc_target_class(p)) # L:CI_U mrb_vm_ci_target_class_set(ci, MRB_PROC_TARGET_CLASS(p))
    __fpga_st32(cibase + 8, p) # L:CI_PROC mrb_vm_ci_proc_set
    __fpga_st32(cibase + 20, __fpga_ld32(__fpga_ld32(p + 8) + 8)) # L:CI_PC L:P_BODY L:I_ISEQ
    __fpga_st32(cibase + 16, stbase) # L:CI_STACK
    __fpga_copy(cibase + 64, cibase, 64) # L:CI_SIZE ci[1] = ci[0]
    __fpga_st32(c + 12, cibase + 64) # L:CTX_CI L:CI_SIZE push dummy callinfo
    __fpga_st32(c + 32, f) # L:CTX_FIB
    __fpga_st32(c + 28, 0) # L:CTX_STATUS L:FIBER_CREATED
    __fpga_obj(f)
  end

  # fiber の根の context: C の root_c の代わり。firmware はプログラムを main の task の context で走らせる (host の -r は root の
  # context で走らせる) ので、fiber から見た根は作った時の task の context (D183)。fiber でない context はそれ自身
  # C: none (D183)
  def __fpga_fiber_root(c)
    __fpga_fiber_ctx_p(c) ? __fpga_ld32(c + 36) : c # L:FIBER_CTX_ROOT
  end

  # CI_LEVEL: context の ci の数と base_level
  # C: src/vm.c CI_LEVEL
  def __fpga_ci_level(c)
    __fpga_shr(__fpga_ld32(c + 12) - __fpga_ld32(c + 16), 6) + (__fpga_fiber_ctx_p(c) ? __fpga_ld32(c + 40) : 0) # L:CTX_CI L:CTX_CIBASE L:FIBER_CTX_BASE_LEVEL (CI_SIZE の 64 は 6 bit)
  end

  # C: src/vm.c mrb_vm_context_nest
  def __fpga_fiber_context_nest(old_c, c)
    level = __fpga_ci_level(old_c)
    __fpga_op_stack_err if level >= 512 # L:MRB_CALL_LEVEL_MAX
    __fpga_st32(c + 40, level) # L:FIBER_CTX_BASE_LEVEL
  end

  # C: mrbgems/mruby-fiber/src/fiber.c fiber_check
  def __fpga_fiber_check(fib)
    c = __fpga_ld32(__fpga_addr(fib) + 8) # L:FB_CXT
    __fpga_raise(FiberError, "uninitialized Fiber") if c == 0
    c
  end

  # C: mrbgems/mruby-fiber/src/fiber.c fiber_result
  def __fpga_fiber_result(a)
    return nil if __fpga_alen(a) == 0
    return __fpga_aref(a, 0) if __fpga_alen(a) == 1
    __fpga_ary_subseq(a, 0, __fpga_alen(a)) # mrb_ary_new_from_values
  end

  # __fpga_run のフレーム (プログラムの頭、C では C の mrb_load が VM を呼ぶ所) とその下は、host では VM の外なので見ない (D183)
  # C: mrbgems/mruby-fiber/src/fiber.c fiber_check_cfunc
  def __fpga_fiber_check_cfunc(c)
    ci = __fpga_ld32(c + 12) # L:CTX_CI
    base = __fpga_ld32(c + 16) # L:CTX_CIBASE
    while ci >= base
      break if __fpga_ld8(ci + 3) == 5 # L:CI_CONT L:CONT_RUN
      __fpga_raise(FiberError, "can't cross C function boundary") if __fpga_ld8(ci + 1) > 0 && __fpga_vm_inline_caller_p(ci) == false # L:CI_CCI
      ci -= 64 # L:CI_SIZE
    end
  end

  # ci を呼んだ firmware の def が、C では VM の中で呼ぶ物 (send_method と eval_under: send、__send__、public_send、instance_eval、
  # instance_exec、class_eval、module_eval、class_exec、module_exec、Method#call、UnboundMethod#bind_call) か。firmware は Ruby を firmware のフレームから呼ぶので
  # ci に cci が付くが、C ではそこに C の関数の境目が無い (D184)。下の __fpga_ の helper のフレームは飛ばす
  # C: none (D184)
  def __fpga_vm_inline_caller_p(ci)
    __fpga_vm_inline_caller(ci) > 0
  end

  # その def のフレーム (無ければ 0)
  # C: none (D184)
  def __fpga_vm_inline_caller(ci)
    base = __fpga_ld32(__fpga_image(0) + 16) # L:IMG_c L:CTX_CIBASE
    k = ci - 64 # L:CI_SIZE
    k -= 64 while k > base && __fpga_bt_hidden_p(__fpga_ld32(k + 4)) # L:CI_SIZE L:CI_MID __fpga_ の helper
    return 0 if k < base || __fpga_bt_cfunc_p(__fpga_ld32(k + 8)) == false # L:CI_PROC firmware の def でない
    pr = __fpga_ld32(k + 8) # L:CI_PROC
    return k if pr == __fpga_and(__fpga_search(__fpga_addr(Method), __fpga_addr(:call)), -4) || pr == __fpga_and(__fpga_search(__fpga_addr(UnboundMethod), __fpga_addr(:bind_call)), -4) # L:VIS_MASK (~3) mcall の mrb_exec_irep
    mid = __fpga_ld32(k + 4) # L:CI_MID
    return k if mid == __fpga_addr(:send) || mid == __fpga_addr(:__send__) || mid == __fpga_addr(:public_send) ||
      mid == __fpga_addr(:instance_eval) || mid == __fpga_addr(:instance_exec) || mid == __fpga_addr(:class_eval) ||
      mid == __fpga_addr(:module_eval) || mid == __fpga_addr(:class_exec) || mid == __fpga_addr(:module_exec)
    0
  end

  # C: mrbgems/mruby-fiber/src/fiber.c fiber_check_cfunc_recursive
  def __fpga_fiber_check_cfunc_recursive(c)
    while true
      __fpga_fiber_check_cfunc(c)
      break if c == __fpga_fiber_root(c) || __fpga_ld32(c + 0) == 0 # L:CTX_PREV mrb->root_c (D183)
      c = __fpga_ld32(c + 0) # L:CTX_PREV
    end
  end

  # C: mrbgems/mruby-fiber/src/fiber.c fiber_switch_context
  def __fpga_fiber_switch_context(c)
    __fpga_st32(c + 28, 1) # L:CTX_STATUS L:FIBER_RUNNING
    __fpga_st32(0 * 4, c) # L:IMG_c L:WORD mrb->c = c
  end

  # 借りた物 (Fiber.current が root か task の context に作った物)
  # C: include/mruby/object.h MRB_FL_FIBER_BORROWED
  def __fpga_fiber_borrowed_p(f)
    __fpga_and(__fpga_ld32(f + 4), 4096) > 0 # L:H_FLAGS L:FIBER_BORROWED
  end

  # 切り替えて、相手の context の一番上の ci へ値を返す。戻り値は、この context へ切り替わって来た時の値
  # C: mrbgems/mruby-fiber/src/fiber.c fiber_switch
  def __fpga_fiber_switch(fib, a, resume)
    c = __fpga_fiber_check(fib)
    old_c = __fpga_image(0) # L:IMG_c
    __fpga_raise(FiberError, "attempt to resume the current fiber") if resume && c == old_c # fiber_error
    status = __fpga_ld32(c + 28) # L:CTX_STATUS
    if status == 0 # L:FIBER_CREATED
      __fpga_raise(FiberError, "attempt to switch to a fiber of another task") if __fpga_fiber_borrowed_p(__fpga_addr(fib))
    elsif status == 4 # L:FIBER_TRANSFERRED
      __fpga_raise(FiberError, "resuming transferred fiber") if resume
    elsif status == 1 || status == 2 # L:FIBER_RUNNING L:FIBER_RESUMED
      __fpga_raise(FiberError, "double resume")
    elsif status == 5 # L:FIBER_TERMINATED
      __fpga_raise(FiberError, "resuming dead fiber")
    end
    __fpga_fiber_check_cfunc(c)
    if resume
      __fpga_fiber_context_nest(old_c, c)
      __fpga_st32(old_c + 28, 2) # L:CTX_STATUS L:FIBER_RESUMED
      __fpga_st32(c + 0, old_c) # L:CTX_PREV
    else
      __fpga_st32(old_c + 28, 4) # L:CTX_STATUS L:FIBER_TRANSFERRED a transfer runs beside the running fiber, not on top of it
      __fpga_st32(c + 0, 0) # L:CTX_PREV
    end
    __fpga_fiber_switch_context(c)
    if status == 0 # L:FIBER_CREATED
      len = __fpga_alen(a)
      __fpga_op_stack_extend(c, len + 2 + __fpga_u16(__fpga_ld32(__fpga_ld32(__fpga_ld32(c + 16) + 8) + 8) + 2) + 512, 0) # L:CTX_CIBASE L:CI_PROC L:P_BODY L:I_NREGS L:STACK_RESERVE 引数を窓に広げる所 (D12)
      base = __fpga_ld32(c + 16) # L:CTX_CIBASE
      __fpga_st32(c + 12, base) # L:CTX_CI 回路が cibase の ci を頭から走らせる (C の VM の道は dummy の ci から cipop して同じ所へ)
      stbase = __fpga_ld32(c + 4) # L:CTX_STBASE
      k = 0
      while k < len # 15 個以上も窓に広げて置く (回路は n = 15 の配列を窓に広げて持つ、D12)
        __fpga_stv(stbase + 16 + k * 16, __fpga_aref(a, k)) # L:VALUE
        k += 1
      end
      __fpga_st8(base + 0, len < 15 ? len : 15) # L:CI_N c->cibase->n
      __fpga_st32(base + 28, len) # L:CI_ARGC
      e = __fpga_proc_env(__fpga_ld32(base + 8)) # L:CI_PROC MRB_PROC_ENV
      value = e > 0 && __fpga_ld32(e + 8) > 0 ? __fpga_ldv(__fpga_ld32(e + 8)) : __fpga_obj(__fpga_image(4)) # L:E_STACK L:IMG_top_self
      __fpga_stv(stbase, value)
      return __fpga_ctx_switch(nil, 1)
    end
    __fpga_ctx_switch(__fpga_fiber_result(a), 0) # MARK_CONTEXT_MODIFY
  end

  # cibase を越えた例外: vm.c の L_RAISE の fiber の道 (fiber_terminate して prev で上げ直す)。stack と ci の解放は GC (D182)
  # C: src/vm.c fiber_terminate (D182)
  def __fpga_fiber_raise_out(c, exc)
    __fpga_st32(c + 28, 5) # L:CTX_STATUS L:FIBER_TERMINATED
    prev = __fpga_ld32(c + 0) # L:CTX_PREV
    if prev == 0
      prev = __fpga_ld32(c + 36) # L:FIBER_CTX_ROOT mrb->root_c (D183)
    else
      __fpga_st32(c + 0, 0) # L:CTX_PREV
    end
    __fpga_st32(0 * 4, prev) # L:IMG_c L:WORD
    __fpga_st32(prev + 28, 1) # L:CTX_STATUS L:FIBER_RUNNING
    __fpga_st32(3 * 4, 0) # L:IMG_exc L:WORD 回路が prev で上げ直す
    __fpga_ctx_switch(exc, 2)
  end

  # fiber の context (RFiber を持ち、借りた物でない)
  # C: src/vm.c mrb_vm_exec (D182)
  def __fpga_fiber_ctx_p(c)
    f = __fpga_ld32(c + 32) # L:CTX_FIB
    f > 0 && __fpga_fiber_borrowed_p(f) == false
  end

  # MRB_TT_FIBER の物の dfree: 借りた物は context との繋がりを外す。fiber の context は env を閉じてから stack と ci を返す
  # C: src/gc.c obj_free
  def __fpga_fiber_free(f)
    c = __fpga_ld32(f + 8) # L:FB_CXT
    if __fpga_fiber_borrowed_p(f)
      __fpga_st32(c + 32, 0) if c > 0 && __fpga_ld32(c + 32) == f # L:CTX_FIB
    elsif c > 0
      __fpga_env_detach_all(c) unless __fpga_ld32(c + 28) == 5 # L:CTX_STATUS L:FIBER_TERMINATED
      __fpga_free(__fpga_ld32(c + 4)) # L:CTX_STBASE mrb_free_context
      __fpga_free(__fpga_ld32(c + 16)) # L:CTX_CIBASE
      __fpga_free(__fpga_ld32(c + 24)) # L:CTX_SVARS
      __fpga_free(c)
    end
  end

  # C: mrbgems/mruby-fiber/src/fiber.c fiber_current
  def __fpga_fiber_current(cls)
    c = __fpga_image(0) # L:IMG_c
    if __fpga_ld32(c + 32) == 0 # L:CTX_FIB
      f = __fpga_slot(__fpga_addr(cls), 21) # L:TT_FIBER MRB_OBJ_ALLOC(mrb, MRB_TT_FIBER, mrb_class_ptr(self))
      __fpga_st32(f + 4, __fpga_or(__fpga_ld32(f + 4), 4096)) # L:H_FLAGS L:FIBER_BORROWED
      __fpga_st32(f + 8, c) # L:FB_CXT
      __fpga_st32(c + 32, f) # L:CTX_FIB
    end
    __fpga_obj(__fpga_ld32(c + 32)) # L:CTX_FIB
  end

  # C: mrbgems/mruby-fiber/src/fiber.c fiber_storage_of
  def __fpga_fiber_storage_of(fib)
    storage = __fpga_iv_get(fib, __fpga_addr(:__storage__))
    __fpga_hash_p(storage) ? storage : nil
  end

  # C: mrbgems/mruby-fiber/src/fiber.c fiber_storage_check
  def __fpga_fiber_storage_check(storage)
    return storage if __fpga_tag(storage) == 0 # L:TAG_NIL
    __fpga_raise(TypeError, "storage must be a hash") unless __fpga_hash_p(storage)
    h = __fpga_addr(storage)
    n = __fpga_h_size(h)
    e = __fpga_h_ea(h)
    en = e + __fpga_h_ea_capa(h) * 32 # L:HASH_ENTRY mrb_hash_keys
    while n > 0 && (e = __fpga_entry_skip_deleted_bounded(e, en)) < en
      k = __fpga_ldv(e + 0) # L:HE_KEY
      __fpga_raisef(TypeError, "wrong argument type %T (expected Symbol)", [k]) unless __fpga_tag(k) == 4 # L:TAG_SYM
      e += 32 # L:HASH_ENTRY
      n -= 1
    end
    __fpga_hash_dup(storage)
  end

  # C: mrbgems/mruby-fiber/src/fiber.c fiber_storage_key
  def __fpga_fiber_storage_key(key)
    return key if __fpga_tag(key) == 4 # L:TAG_SYM
    return __fpga_mkval(4, __fpga_intern_str(key)) if __fpga_tag(key) == 7 && __fpga_tt(__fpga_addr(key)) == 18 # L:TAG_SYM L:TAG_OBJ L:TT_STRING
    __fpga_raisef(TypeError, "%!v is not a symbol nor a string", [key])
  end

  # C: mrbgems/mruby-fiber/src/fiber.c fiber_storage_access_check
  def __fpga_fiber_storage_access_check(fib)
    f = __fpga_ld32(__fpga_image(0) + 32) # L:IMG_c L:CTX_FIB
    unless f > 0 && f == __fpga_addr(fib)
      __fpga_raise(ArgumentError, "Fiber storage can only be accessed from the Fiber it belongs to")
    end
  end
end

class Fiber
  # C: mrbgems/mruby-fiber/src/fiber.c fiber_init
  def initialize(storage: __fpga_undef, &blk)
    __fpga_raise(ArgumentError, "no block given") if __fpga_tag(blk) == 0 # L:TAG_NIL mrb_get_args の &!
    if __fpga_tag(storage) == 6 || __fpga_tag(storage) == 2 # L:TAG_UNDEF L:TAG_TRUE a copy of the storage of the fiber that makes it, as in CRuby
      f = __fpga_ld32(__fpga_image(0) + 32) # L:IMG_c L:CTX_FIB
      storage = f > 0 ? __fpga_fiber_storage_of(__fpga_obj(f)) : nil
      storage = __fpga_hash_dup(storage) unless __fpga_tag(storage) == 0 # L:TAG_NIL
    else
      storage = __fpga_fiber_storage_check(storage)
    end
    fib = __fpga_init_fiber(__fpga_addr(self), __fpga_addr(blk))
    __fpga_iv_set(fib, __fpga_addr(:__storage__), storage) unless __fpga_tag(storage) == 0 # L:TAG_NIL
    fib
  end

  # C の関数の中 (ci->cci > 0) からの resume は C の vmexec の道で、まだ写していない (D182)
  # C: mrbgems/mruby-fiber/src/fiber.c fiber_resume
  def resume(*args)
    if __fpga_ld8(__fpga_ld32(__fpga_image(0) + 12) + 1) > 0 # L:IMG_c L:CTX_CI L:CI_CCI mrb->c->ci->cci > 0
      __fpga_raise(NotImplementedError, "Fiber#resume from a C function is not on this board") # vmexec (D182)
    end
    __fpga_fiber_switch(self, args, true)
  end

  # C: mrbgems/mruby-fiber/src/fiber.c fiber_transfer
  def transfer(*args)
    c = __fpga_fiber_check(self)
    __fpga_fiber_check_cfunc_recursive(__fpga_image(0)) # L:IMG_c
    __fpga_raise(FiberError, "attempt to transfer to a resuming fiber") if __fpga_ld32(c + 28) == 2 # L:CTX_STATUS L:FIBER_RESUMED
    if c == __fpga_fiber_root(__fpga_image(0)) # L:IMG_c mrb->root_c (D183)
      __fpga_st32(__fpga_image(0) + 28, 4) # L:IMG_c L:CTX_STATUS L:FIBER_TRANSFERRED
      __fpga_fiber_switch_context(c)
      return __fpga_ctx_switch(__fpga_fiber_result(args), 0) # MARK_CONTEXT_MODIFY
    end
    return __fpga_fiber_result(args) if c == __fpga_image(0) # L:IMG_c
    __fpga_fiber_switch(self, args, false)
  end

  # C: mrbgems/mruby-fiber/src/fiber.c mrb_fiber_alive_p
  def alive?
    (__fpga_ld32(__fpga_fiber_check(self) + 28) == 5) == false # L:CTX_STATUS L:FIBER_TERMINATED
  end

  # C: mrbgems/mruby-fiber/src/fiber.c fiber_eq
  def ==(other)
    return false unless __fpga_tag(other) == 7 && __fpga_tt(__fpga_addr(other)) == 21 # L:TAG_OBJ L:TT_FIBER mrb_fiber_p
    __fpga_addr(self) == __fpga_addr(other)
  end

  # "#<Fiber:0x... file:line (状態)>"
  # C: mrbgems/mruby-fiber/src/fiber.c fiber_to_s
  def to_s
    c = __fpga_fiber_check(self)
    status = __fpga_ld32(c + 28) # L:CTX_STATUS
    s = "#<"
    cname = __fpga_class_path(__fpga_real(__fpga_addr(__fpga_class_of(self)))) # mrb_class_path(mrb_class_real(mrb_class(self)))
    if __fpga_tag(cname) == 0 # L:TAG_NIL
      __fpga_str_cat_str(s, "Fiber:")
    else
      __fpga_str_cat_str(s, cname)
      __fpga_str_cat_str(s, ":")
    end
    __fpga_str_cat_str(s, __fpga_ptr_to_str(__fpga_addr(self)))
    unless status == 5 # L:FIBER_TERMINATED
      p = __fpga_ld32(__fpga_ld32(c + 16) + 8) # L:CTX_CIBASE L:CI_PROC
      unless __fpga_bt_cfunc_p(p) || __fpga_and(__fpga_ld32(p + 24), 8192) > 0 # L:P_FLAGS L:PROC_ALIAS
        loc = __fpga_debug_file_line(__fpga_ld32(p + 8), 0) # L:P_BODY mrb_debug_get_position
        unless __fpga_tag(loc) == 0 # L:TAG_NIL
          __fpga_str_cat_str(s, " ")
          __fpga_str_cat_str(s, __fpga_aref(loc, 0))
          __fpga_str_cat_str(s, ":")
          __fpga_str_cat_str(s, __fpga_int_to_cstr(__fpga_aref(loc, 1), 10))
        end
      end
    end
    st = status == 0 ? "created" : (status == 1 ? "resumed" : (status == 2 ? "suspended by resuming" : (status == 3 || status == 4 ? "suspended" : (status == 5 ? "terminated" : "UNKNOWN STATUS (BUG)")))) # L:FIBER_CREATED L:FIBER_RUNNING L:FIBER_RESUMED L:FIBER_SUSPENDED L:FIBER_TRANSFERRED L:FIBER_TERMINATED
    __fpga_str_cat_str(s, " (")
    __fpga_str_cat_str(s, st)
    __fpga_str_cat_str(s, ")>")
    s
  end

  alias inspect to_s # fiber.c は mrb_define_alias_id(mrb, c, MRB_SYM(inspect), MRB_SYM(to_s))

  # C: mrbgems/mruby-fiber/src/fiber.c mrb_fiber_yield
  def self.yield(*args)
    c = __fpga_image(0) # L:IMG_c
    prev = __fpga_ld32(c + 0) # L:CTX_PREV
    __fpga_raise(FiberError, "attempt to yield on a not resumed fiber") if prev == 0
    __fpga_raise(FiberError, "can't yield from root fiber") if c == __fpga_fiber_root(c) # mrb->root_c (D183)
    __fpga_raise(FiberError, "attempt to yield on a not resumed fiber") if __fpga_ld32(prev + 28) == 4 # L:CTX_STATUS L:FIBER_TRANSFERRED
    __fpga_fiber_check_cfunc(c)
    __fpga_st32(c + 28, 3) # L:CTX_STATUS L:FIBER_SUSPENDED
    __fpga_fiber_switch_context(prev)
    __fpga_st32(c + 0, 0) # L:CTX_PREV
    __fpga_ctx_switch(__fpga_fiber_result(args), 0) # MARK_CONTEXT_MODIFY
  end

  # C: mrbgems/mruby-fiber/src/fiber.c fiber_current
  def self.current
    __fpga_fiber_current(self)
  end

  # C: mrbgems/mruby-fiber/src/fiber.c fiber_s_aref
  def self.[](key)
    k = __fpga_fiber_storage_key(key)
    f = __fpga_ld32(__fpga_image(0) + 32) # L:IMG_c L:CTX_FIB
    return nil if f == 0
    storage = __fpga_fiber_storage_of(__fpga_obj(f))
    return storage if __fpga_tag(storage) == 0 # L:TAG_NIL
    __fpga_hash_get(storage, k)
  end

  # C: mrbgems/mruby-fiber/src/fiber.c fiber_s_aset
  def self.[]=(key, val)
    k = __fpga_fiber_storage_key(key)
    fib = __fpga_fiber_current(self) # fiber_current
    storage = __fpga_fiber_storage_of(fib)
    if __fpga_tag(val) == 0 # L:TAG_NIL
      __fpga_hash_delete_key(storage, k) unless __fpga_tag(storage) == 0 # L:TAG_NIL
      return val
    end
    if __fpga_tag(storage) == 0 # L:TAG_NIL
      storage = __fpga_hash_new
      __fpga_iv_set(fib, __fpga_addr(:__storage__), storage)
    end
    __fpga_hash_set(storage, k, val)
    val
  end

  # C: mrbgems/mruby-fiber/src/fiber.c fiber_storage
  def storage
    __fpga_fiber_storage_access_check(self)
    storage = __fpga_fiber_storage_of(self)
    __fpga_tag(storage) == 0 ? storage : __fpga_hash_dup(storage) # L:TAG_NIL
  end

  # C: mrbgems/mruby-fiber/src/fiber.c fiber_storage_set
  def storage=(storage)
    __fpga_fiber_storage_access_check(self)
    __fpga_iv_set(self, __fpga_addr(:__storage__), __fpga_fiber_storage_check(storage))
    storage
  end
end
