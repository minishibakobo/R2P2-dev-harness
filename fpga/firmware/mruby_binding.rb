# mruby-binding (src/binding.c) の C: Binding と Kernel#binding、TOPLEVEL_BINDING。中身は C と同じく @ の無い名前の iv
# (proc、recv、env、pc、source_location)。局所変数の置き場 (lvspace) は、変数の名前だけを持つ irep の Proc と、その値を持つ
# 閉じた REnv の組。文字列の eval は板に無い (D30) ので、lvspace の irep の命令は誰も走らせず、iseq は空のまま

class Object
  # C: mrbgems/mruby-binding/src/binding.c binding_extract_pc
  def __fpga_binding_extract_pc(binding)
    pc = __fpga_iv_get(binding, __fpga_addr(:pc))
    __fpga_tag(pc) == 0 ? -1 : pc # L:TAG_NIL
  end

  # C: mrbgems/mruby-binding/src/binding.c mrb_binding_extract_proc
  def __fpga_binding_extract_proc(binding)
    __fpga_addr(__fpga_iv_get(binding, __fpga_addr(:proc)))
  end

  # C: mrbgems/mruby-binding/src/binding.c mrb_binding_extract_env
  def __fpga_binding_extract_env(binding)
    env = __fpga_iv_get(binding, __fpga_addr(:env))
    __fpga_tag(env) == 0 ? 0 : __fpga_addr(env) # L:TAG_NIL
  end

  # C: mrbgems/mruby-binding/src/binding.c binding_irep_new_lvspace
  def __fpga_binding_irep_new_lvspace
    irep = __fpga_calloc(1, 56) # L:IREP mrb_add_irep (lv は NULL)
    __fpga_st8(irep + 48 + 1, 1) # L:I_REFCNT (u16 の下のバイト) irep->refcnt = 1
    __fpga_st8(irep + 50, 1) # L:I_FLAGS L:MRB_ISEQ_NO_FREE
    __fpga_st32(irep + 0, 65537) # L:I_NLOCALS nlocals = 1、nregs = 1
    irep
  end

  # C: mrbgems/mruby-binding/src/binding.c binding_proc_new_lvspace
  def __fpga_binding_proc_new_lvspace(upper, env)
    lvspace = __fpga_slot(__fpga_image(8), 16) # L:IMG_proc_class L:TT_PROC
    __fpga_st32(lvspace + 8, __fpga_binding_irep_new_lvspace) # L:P_BODY
    __fpga_st32(lvspace + 12, upper) # L:P_UPPER
    if env > 0
      __fpga_st32(lvspace + 16, env) # L:P_ENV
      __fpga_st32(lvspace + 24, __fpga_or(__fpga_ld32(lvspace + 24), 1024)) # L:P_FLAGS L:PROC_ENVSET
    end
    lvspace
  end

  # born closed and off the stack, with the special-variable slot past its one local
  # C: mrbgems/mruby-binding/src/binding.c binding_env_new_lvspace
  def __fpga_binding_env_new_lvspace(e)
    env = __fpga_slot(0, 20) # L:TT_ENV
    stacks = __fpga_malloc(2 * 16) # L:VALUE MRB_ENV_SVAR_STACK_SIZE(1)
    f = 0
    recv = nil
    if e > 0
      f = __fpga_ld32(e + 4) # L:H_FLAGS
      __fpga_st32(env + 0, __fpga_ld32(e + 0)) # L:H_CLASS env->c
      __fpga_st32(env + 16, __fpga_ld32(e + 16)) # L:E_MID
      recv = __fpga_ldv(__fpga_ld32(e + 8)) if __fpga_ld32(e + 8) > 0 && __fpga_and(__fpga_shr(f, 12), 255) > 0 # L:E_STACK L:H_FLAGS_SHIFT MRB_ENV_LEN
    end
    __fpga_stv(stacks, recv)
    __fpga_stv(stacks + 16, nil) # L:VALUE MRB_ENV_SVAR_SLOT
    __fpga_st32(env + 8, stacks) # L:E_STACK
    # MRB_ENV_SET_LEN(env, 1)、MRB_ENV_SET_SVAR、MRB_ENV_SET_VISIBILITY (flags の bit 16〜17 は語の bit 28〜29)
    __fpga_st32(env + 4, __fpga_or(__fpga_or(__fpga_ld32(env + 4), 4096 + 134217728), __fpga_and(f, 805306368))) # L:H_FLAGS L:ENV_SVAR
    env
  end

  # C: mrbgems/mruby-binding/src/binding.c binding_check_proc_upper_count
  def __fpga_binding_check_proc_upper_count(proc)
    count = 0
    while proc > 0 && __fpga_bt_cfunc_p(proc) == false
      count += 1
      __fpga_raise(RuntimeError, "too many upper procs for local variables (mruby limitation; maximum is 20)") if count > 20 # BINDING_UPPER_MAX
      break if __fpga_svar_own_scope_p(proc) # MRB_PROC_LVAR_BOUNDARY_P
      proc = __fpga_ld32(proc + 12) # L:P_UPPER
    end
  end

  # C: mrbgems/mruby-binding/src/binding.c mrb_binding_p
  def __fpga_binding_p(obj)
    return false unless __fpga_kind_of(obj, Binding)
    return false unless __fpga_tt(__fpga_addr(obj)) == 8 # L:TT_OBJECT
    __fpga_iv_defined(obj, __fpga_addr(:proc)) && __fpga_iv_defined(obj, __fpga_addr(:recv)) && __fpga_iv_defined(obj, __fpga_addr(:env))
  end

  # C: mrbgems/mruby-binding/src/binding.c binding_type_ensure
  def __fpga_binding_type_ensure(obj)
    __fpga_raise(TypeError, "not a binding") unless __fpga_binding_p(obj)
  end

  # C: mrbgems/mruby-binding/src/binding.c badname_error
  def __fpga_binding_badname_error(id)
    __fpga_raisef(NameError, "wrong local variable name %!n for binding", [__fpga_mkval(4, id)]) # L:TAG_SYM
  end

  # C: mrbgems/mruby-binding/src/binding.c binding_local_variable_name_check
  def __fpga_binding_name_check(id)
    tab = __fpga_image(1076) # L:IMG_symtbl
    name = __fpga_ld32(tab + id * 8) # mrb_sym_name_len
    len = __fpga_ld32(tab + id * 8 + 4)
    __fpga_binding_badname_error(id) if len == 0
    i = 0
    while i < len
      c = __fpga_ld8(name + i)
      ok = c > 127 || c == 95 || (c >= 97 && c <= 122) || (i > 0 && ((c >= 65 && c <= 90) || (c >= 48 && c <= 57))) # !ISASCII、'_'、ISLOWER、ISALNUM
      __fpga_binding_badname_error(id) unless ok
      i += 1
    end
  end

  # 名前の局所変数の値の番地 (0 は無い)
  # C: mrbgems/mruby-binding/src/binding.c binding_local_variable_search
  def __fpga_binding_search(proc, env, id)
    __fpga_binding_name_check(id)
    while proc > 0
      break if __fpga_bt_cfunc_p(proc)
      irep = __fpga_ld32(proc + 8) # L:P_BODY
      lv = irep > 0 ? __fpga_ld32(irep + 52) : 0 # L:I_LV
      if lv > 0
        nlocals = __fpga_u16(irep + 0) # L:I_NLOCALS
        i = 0
        while i + 1 < nlocals
          if __fpga_ld32(lv + i * 4) == id
            return 0 unless env > 0 && __fpga_and(__fpga_shr(__fpga_ld32(env + 4), 12), 255) > i # L:H_FLAGS L:H_FLAGS_SHIFT MRB_ENV_LEN
            return __fpga_ld32(env + 8) + (i + 1) * 16 # L:E_STACK L:VALUE
          end
          i += 1
        end
      end
      break if __fpga_svar_own_scope_p(proc) # MRB_PROC_LVAR_BOUNDARY_P
      env = __fpga_proc_env(proc)
      proc = __fpga_ld32(proc + 12) # L:P_UPPER
    end
    0
  end

  # irep と env に局所変数を 1 つ足す (C の num は、呼ぶ所が 1 つだけなのでいつも 1)
  # C: src/proc.c mrb_proc_merge_lvar
  def __fpga_proc_merge_lvar(irep, env, id, v)
    n = __fpga_u16(irep + 0) # L:I_NLOCALS
    __fpga_raise(RuntimeError, "too many local variables for binding (mruby limitation)") if n + 1 > 50 # IREP_LVAR_MERGE_LIMIT
    f = __fpga_ld32(env + 4) # L:H_FLAGS
    has_svar = __fpga_and(f, 134217728) > 0 # L:ENV_SVAR MRB_ENV_SVAR_P
    svar = has_svar ? __fpga_ldv(__fpga_ld32(env + 8) + n * 16) : nil # L:E_STACK L:VALUE
    __fpga_st32(irep + 52, __fpga_realloc(__fpga_ld32(irep + 52), n * 4)) # L:I_LV nlocals - 1 (self) + 1
    stack = __fpga_realloc(__fpga_ld32(env + 8), (has_svar ? n + 2 : n + 1) * 16) # L:E_STACK L:VALUE
    __fpga_st32(env + 8, stack) # L:E_STACK
    __fpga_stv(stack + (n + 1) * 16, svar) if has_svar # L:VALUE
    __fpga_st32(__fpga_ld32(irep + 52) + (n - 1) * 4, id) # L:I_LV
    __fpga_stv(stack + n * 16, v) # L:VALUE
    __fpga_field_write_barrier_value(env, v)
    __fpga_st32(irep + 0, (n + 1) * 65537) # L:I_NLOCALS nregs = nlocals
    __fpga_st32(env + 4, f + 4096) # L:H_FLAGS MRB_ENV_SET_LEN
  end

  # C: mrbgems/mruby-binding/src/binding.c mrb_binding_new
  def __fpga_binding_new(proc, recv, env, ci)
    binding = __fpga_obj(__fpga_slot(__fpga_addr(Binding), 8)) # L:TT_OBJECT
    __fpga_iv_set(binding, __fpga_addr(:pc), __fpga_bt_idx(ci, __fpga_ld32(proc + 8))) if proc > 0 # L:P_BODY
    lvspace = __fpga_binding_proc_new_lvspace(proc, env) # binding_wrap_lvspace
    env = __fpga_binding_env_new_lvspace(env)
    __fpga_iv_set(binding, __fpga_addr(:proc), __fpga_obj(lvspace))
    __fpga_iv_set(binding, __fpga_addr(:recv), recv)
    __fpga_iv_set(binding, __fpga_addr(:env), __fpga_obj(env))
    binding
  end

  # C: mrbgems/mruby-binding/src/binding.c caller_error
  def __fpga_binding_caller_error
    __fpga_raise(RuntimeError, "Cannot create Binding object for non-Ruby caller")
  end

  # C: src/proc.c mrb_vm_ci_env_reify
  def __fpga_ci_env_reify(ci)
    e = __fpga_ci_env(ci)
    return e if e > 0
    e = __fpga_env_new(ci, __fpga_u16(__fpga_ld32(__fpga_ld32(ci + 8) + 8) + 0), __fpga_ld32(ci + 16), __fpga_ci_tclass(ci)) # L:CI_PROC L:P_BODY L:I_NLOCALS L:CI_STACK
    __fpga_st32(ci + 24, e) # L:CI_U
    e
  end

  # C: mrbgems/mruby-binding/src/binding.c binding_define_toplevel
  def __fpga_binding_define_toplevel
    top = __fpga_obj(__fpga_image(4)) # L:IMG_top_self
    frame = __fpga_binding_env_new_lvspace(0)
    __fpga_st32(frame + 0, __fpga_image(5)) # L:H_CLASS L:IMG_object_class
    __fpga_stv(__fpga_ld32(frame + 8), top) # L:E_STACK
    __fpga_st32(frame + 4, __fpga_or(__fpga_ld32(frame + 4), 268435456)) # L:H_FLAGS MRB_ENV_SET_VISIBILITY private (flags の bit 16)
    b = __fpga_binding_new(0, top, frame, 0)
    __fpga_iv_set(b, __fpga_addr(:source_location), ["<main>", 0])
    __fpga_obj_iv_set(__fpga_image(5), __fpga_addr(:TOPLEVEL_BINDING), b) # L:IMG_object_class mrb_define_global_const
  end

  # C: mrbgems/mruby-binding/src/binding.c mrb_mruby_binding_gem_init
  def __fpga_init_binding
    sc = __fpga_singleton(Binding)
    __fpga_undef_method(sc, __fpga_addr(:new)) # mrb_undef_class_method_id
    __fpga_undef_method(sc, __fpga_addr(:allocate)) # mrb_undef_class_method_id
    __fpga_binding_define_toplevel
  end
end

class Object
  # 呼んだ側のフレームは ci[-1]。C で同じ ci に乗る send などの def と __fpga_ の helper は飛ばす (D184)
  # C: mrbgems/mruby-binding/src/binding.c mrb_f_binding
  def __fpga_f_binding(recv, ci)
    base = __fpga_cibase
    while __fpga_vm_inline_caller_p(ci)
      ci -= 64 # L:CI_SIZE
      ci -= 64 while __fpga_bt_hidden_p(__fpga_ld32(ci + 4)) # L:CI_SIZE L:CI_MID
    end
    ci -= 64 # L:CI_SIZE mrb_proc_get_caller
    __fpga_binding_caller_error if ci < base || __fpga_ld32(ci + 8) == 0 || __fpga_bt_cfunc_p(__fpga_ld32(ci + 8)) # L:CI_PROC
    env = __fpga_ci_env_reify(ci)
    __fpga_binding_new(__fpga_ld32(ci + 8), recv, env, ci) # L:CI_PROC
  end
end

module Kernel
  # C: mrbgems/mruby-binding/src/binding.c mrb_f_binding
  def binding
    __fpga_f_binding(self, __fpga_ld32(__fpga_image(0) + 12)) # L:IMG_c L:CTX_CI
  end

  # C: mrbgems/mruby-binding/src/binding.c mrb_f_binding
  def self.binding
    __fpga_f_binding(self, __fpga_ld32(__fpga_image(0) + 12)) # L:IMG_c L:CTX_CI
  end
end

class Binding
  # C: mrbgems/mruby-binding/src/binding.c binding_initialize_copy
  def initialize_copy(src)
    __fpga_binding_type_ensure(src)
    src_proc = __fpga_binding_extract_proc(src)
    src_env = __fpga_binding_extract_env(src)
    __fpga_check_frozen(__fpga_addr(self))
    if __fpga_and(__fpga_shr(__fpga_ld32(src_env + 4), 12), 255) < 2 # L:H_FLAGS L:H_FLAGS_SHIFT MRB_ENV_LEN
      # when local variables of src are self only
      env = __fpga_ld32(src_proc + 16) # L:P_ENV
      lvspace = __fpga_binding_proc_new_lvspace(__fpga_ld32(src_proc + 12), env) # L:P_UPPER binding_wrap_lvspace
      env = __fpga_binding_env_new_lvspace(env)
    else
      __fpga_binding_check_proc_upper_count(src_proc)
      lvspace = __fpga_binding_proc_new_lvspace(src_proc, src_env) # binding_wrap_lvspace
      env = __fpga_binding_env_new_lvspace(src_env)
      # local variables may be modified even if src is frozen (CRuby imitation)
      p2 = __fpga_binding_proc_new_lvspace(src_proc, src_env) # binding_wrap_lvspace
      e2 = __fpga_binding_env_new_lvspace(src_env)
      __fpga_iv_set_force(src, :proc, __fpga_obj(p2))
      __fpga_iv_set_force(src, :env, __fpga_obj(e2))
    end
    __fpga_iv_set(self, __fpga_addr(:proc), __fpga_obj(lvspace))
    __fpga_iv_set(self, __fpga_addr(:env), __fpga_obj(env))
    self
  end

  # C: src/variable.c mrb_obj_iv_set_force
  def __fpga_iv_set_force(obj, sym, v)
    __fpga_tbl_set(__fpga_iv_tbl(__fpga_addr(obj)), __fpga_addr(sym), v)
    __fpga_field_write_barrier_value(__fpga_addr(obj), v)
  end

  # C: mrbgems/mruby-binding/src/binding.c binding_local_variable_defined_p
  def local_variable_defined?(name)
    id = __fpga_obj_to_sym(name) # mrb_get_args の n
    __fpga_binding_search(__fpga_binding_extract_proc(self), __fpga_binding_extract_env(self), id) > 0
  end

  # C: mrbgems/mruby-binding/src/binding.c binding_local_variable_get
  def local_variable_get(name)
    id = __fpga_obj_to_sym(name) # mrb_get_args の n
    e = __fpga_binding_search(__fpga_binding_extract_proc(self), __fpga_binding_extract_env(self), id)
    __fpga_raisef(NameError, "local variable %!n is not defined", [__fpga_mkval(4, id)]) if e == 0 # L:TAG_SYM
    __fpga_ldv(e)
  end

  # C: mrbgems/mruby-binding/src/binding.c binding_local_variable_set
  def local_variable_set(name, obj)
    id = __fpga_obj_to_sym(name) # mrb_get_args の n
    proc = __fpga_binding_extract_proc(self)
    env = __fpga_binding_extract_env(self)
    e = __fpga_binding_search(proc, env, id)
    if e > 0
      __fpga_stv(e, obj)
      __fpga_binding_barrier(proc, env, e, obj)
    else
      __fpga_proc_merge_lvar(__fpga_ld32(proc + 8), env, id, obj) # L:P_BODY
    end
    obj
  end

  # 値を置いた env の write barrier。C は binding の置き場の env に掛けるが、値が入ったのは外側の env のことがあるので、その env に掛ける
  # C: mrbgems/mruby-binding/src/binding.c binding_local_variable_set (D187)
  def __fpga_binding_barrier(proc, env, e, obj)
    while env > 0
      stack = __fpga_ld32(env + 8) # L:E_STACK
      return __fpga_field_write_barrier_value(env, obj) if e >= stack && e < stack + __fpga_and(__fpga_shr(__fpga_ld32(env + 4), 12), 255) * 16 # L:H_FLAGS L:H_FLAGS_SHIFT L:VALUE MRB_ENV_LEN
      env = __fpga_proc_env(proc)
      proc = __fpga_ld32(proc + 12) # L:P_UPPER
    end
  end

  # C: mrbgems/mruby-binding/src/binding.c binding_local_variables
  def local_variables
    __fpga_proc_local_variables(__fpga_binding_extract_proc(self))
  end

  # C: mrbgems/mruby-binding/src/binding.c binding_receiver
  def receiver
    __fpga_iv_get(self, __fpga_addr(:recv))
  end

  # C: mrbgems/mruby-binding/src/binding.c binding_source_location
  def source_location
    return __fpga_iv_get(self, __fpga_addr(:source_location)) if __fpga_iv_defined(self, __fpga_addr(:source_location))
    up = __fpga_ld32(__fpga_binding_extract_proc(self) + 12) # L:P_UPPER
    loc = nil
    if up > 0 && __fpga_bt_cfunc_p(up) == false
      pc = __fpga_binding_extract_pc(self)
      loc = __fpga_debug_file_line(__fpga_ld32(up + 8), pc) if pc >= 0 # L:P_BODY mrb_debug_get_position
    end
    __fpga_iv_set(self, __fpga_addr(:source_location), loc) unless __fpga_frozen_p(__fpga_addr(self))
    loc
  end

  # C: src/object.c mrb_any_to_s
  def inspect
    __fpga_any_to_s(self)
  end
end
