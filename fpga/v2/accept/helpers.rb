# accept の参照の像にだけ、firmware の後ろに足す mruby の test の C の helper の写し (乖離表 D31)。
# host は同じ C を build_config/fpga-accept.rb と host_gem で VM に入れる。firmware と同じ ROM の Object の def なので、
# C の関数のフレームとして扱われる (D41)。クラスを作って名前を付けるのは helpers_init.rb (gem の init にあたる)
class Object
  # C: src/class.c mrb_define_method
  def __accept_define_method(c, name, fn)
    __fpga_method_raw(__fpga_addr(c), __fpga_addr(name), __fpga_and(__fpga_search(__fpga_image(5), __fpga_addr(fn)), -4)) # L:IMG_object_class L:VIS_MASK (~3)
  end

  # C: src/class.c mrb_define_class_method
  def __accept_define_class_method(c, name, fn)
    __fpga_method_raw(__fpga_singleton(c), __fpga_addr(name), __fpga_and(__fpga_search(__fpga_image(5), __fpga_addr(fn)), -4)) # L:IMG_object_class L:VIS_MASK (~3)
  end

  # --- mruby-test の env.c
  # C: mrbgems/mruby-test/env.c env_of_proc
  def __accept_env_of_proc(pr)
    __fpga_raise(TypeError, "Proc required") unless __fpga_tag(pr) == 7 && __fpga_tt(__fpga_addr(pr)) == 16 # L:TAG_OBJ L:TT_PROC mrb_check_type
    __fpga_proc_env(__fpga_addr(pr))
  end

  # C: mrbgems/mruby-test/env.c env_svar_p
  def __accept_env_svar_p(pr)
    e = __accept_env_of_proc(pr)
    return nil if e == 0
    __fpga_and(__fpga_ld32(e + 4), 134217728) > 0 # L:H_FLAGS L:ENV_SVAR MRB_ENV_SVAR_P
  end

  # C: mrbgems/mruby-test/env.c env_len
  def __accept_env_len(pr)
    e = __accept_env_of_proc(pr)
    return nil if e == 0
    __fpga_and(__fpga_shr(__fpga_ld32(e + 4), 12), 255) # L:H_FLAGS L:H_FLAGS_SHIFT MRB_ENV_LEN
  end

  # C: mrbgems/mruby-test/env.c env_svar_slot
  def __accept_env_svar_slot(pr)
    e = __accept_env_of_proc(pr)
    slot = e == 0 ? 0 : __fpga_env_svar_slot(e)
    return :none if slot == 0
    v = __fpga_ldv(slot)
    return :nil if __fpga_tag(v) == 0 # L:TAG_NIL
    return :other unless __fpga_tag(v) == 7 # L:TAG_OBJ
    return :svar if __fpga_tt(__fpga_addr(v)) == 30 # L:TT_SVAR
    return :env if __fpga_tt(__fpga_addr(v)) == 20 # L:TT_ENV
    :other
  end

  # C: mrbgems/mruby-test/env.c env_svar_read
  def __accept_env_svar_read
    __fpga_vm_svar_get(0) # MRB_SVAR_LASTLINE
  end

  # C: mrbgems/mruby-test/env.c env_svar_write
  def __accept_env_svar_write(v)
    __fpga_vm_svar_set(0, v) # MRB_SVAR_LASTLINE
    v
  end

  # mrb_cfunc_env_get(mrb, 0): 走っている Proc の env の 0 番
  # C: mrbgems/mruby-test/env.c env_cfunc_value
  def __accept_env_cfunc_value
    ci = __fpga_ld32(__fpga_image(0) + 12) # L:IMG_c L:CTX_CI
    __fpga_ldv(__fpga_ld32(__fpga_proc_env(__fpga_ld32(ci + 8)) + 8)) # L:CI_PROC L:E_STACK
  end

  # Object の def fn (ROM) を本体に持つ heap の Proc の番地
  # C: src/proc.c mrb_proc_new_cfunc
  def __accept_proc_new_cfunc(fn)
    m = __fpga_and(__fpga_search(__fpga_image(5), fn), -4) # L:IMG_object_class L:VIS_MASK (~3)
    p = __fpga_slot(__fpga_image(8), 16) # L:IMG_proc_class L:TT_PROC
    __fpga_gc_protect(p)
    __fpga_st32(p + 8, __fpga_ld32(m + 8)) # L:P_BODY L:P_BODY
    p
  end

  # mrb_proc_new_cfunc_with_env(mrb, env_cfunc_value, 1, &v): 本体は ROM の irep、env は値 1 つで閉じたもの
  # C: mrbgems/mruby-test/env.c env_cfunc_proc_new
  def __accept_env_cfunc_proc_new(v)
    p = __accept_proc_new_cfunc(__fpga_addr(:__accept_env_cfunc_value))
    e = __fpga_slot(0, 20) # L:TT_ENV mrb_env_new
    __fpga_gc_protect(e)
    stack = __fpga_malloc(16) # L:VALUE
    __fpga_stv(stack, v)
    __fpga_st32(e + 8, stack) # L:E_STACK
    __fpga_st32(e + 4, __fpga_or(__fpga_ld32(e + 4), 4096)) # L:H_FLAGS MRB_ENV_SET_LEN(e, 1) (長さは語の bit 12 から)
    __fpga_st32(p + 16, e) # L:P_ENV
    __fpga_st32(p + 24, __fpga_or(__fpga_ld32(p + 24), 1024)) # L:P_FLAGS L:PROC_ENVSET
    __fpga_field_write_barrier(p, e)
    __fpga_obj(p)
  end

  # C は MRB_GC_STRESS と MRB_DEBUG と compiler のある build でだけ調べ、ほかの build は nil (host も nil)
  # C: mrbgems/mruby-test/env.c env_shutdown_svar
  def __accept_env_shutdown_svar
    nil
  end

  # --- mruby-test の iv.c
  # C: mrbgems/mruby-test/iv.c iv_set_hidden
  def __accept_iv_set_hidden(name, val)
    __fpga_iv_set(self, __fpga_obj_to_sym(name), val)
    val
  end

  # --- mruby-test の vformat.c。va_list の代わりに値を渡す: char は 1 バイトの String、char* は NUL の前まで、%l の長さは先に切る
  # C: mrbgems/mruby-test/vformat.c vf_s_format_0
  def __accept_vf_0(fmt)
    __fpga_ensure_string_type(fmt)
    __fpga_format(fmt, [])
  end

  # C: mrbgems/mruby-test/vformat.c vf_s_format_c
  def __accept_vf_c(fmt, arg)
    __fpga_ensure_string_type(fmt)
    __fpga_ensure_string_type(arg)
    __fpga_format(fmt, [__fpga_str_new(__fpga_ld32(__fpga_addr(arg) + 16), 1)]) # L:S_PTR
  end

  # C: mrbgems/mruby-test/vformat.c vf_s_format_i
  def __accept_vf_i(fmt, i)
    __fpga_ensure_string_type(fmt)
    __fpga_format(fmt, [__fpga_as_int(i)])
  end

  # C: mrbgems/mruby-test/vformat.c vf_s_format_l
  def __accept_vf_l(fmt, arg, i)
    __fpga_ensure_string_type(fmt)
    __fpga_ensure_string_type(arg)
    len = __fpga_as_int(i)
    slen = __fpga_ld32(__fpga_addr(arg) + 8) # L:S_LEN
    len = slen if len > slen
    __fpga_format(fmt, [__fpga_str_new(__fpga_ld32(__fpga_addr(arg) + 16), len)]) # L:S_PTR
  end

  # C: mrbgems/mruby-test/vformat.c vf_s_format_s
  def __accept_vf_s(fmt, arg)
    __fpga_ensure_string_type(fmt)
    __fpga_ensure_string_type(arg)
    p = __fpga_ld32(__fpga_addr(arg) + 16) # L:S_PTR
    n = 0
    n += 1 while n < __fpga_ld32(__fpga_addr(arg) + 8) && __fpga_ld8(p + n) > 0 # L:S_LEN strlen
    __fpga_format(fmt, [__fpga_str_new(p, n)])
  end

  # f、n、C、v (値をそのまま渡す)
  # C: mrbgems/mruby-test/vformat.c vf_s_format_v
  def __accept_vf_v(fmt, v)
    __fpga_ensure_string_type(fmt)
    __fpga_format(fmt, [v])
  end

  # --- mruby-task の test の tasktest.c
  # clock() が ms 進むまで回る。host_gem の clock と同じく、時計を見るたびに tick が 1 つ進む (始めに 1 回、その後は end に届くまで)
  # C: mrbgems/mruby-task/test/tasktest.c tasktest_block
  def __accept_tasktest_block(ms)
    ms = __fpga_as_int(ms)
    __fpga_hal_task_sleep_us(4000) # MRB_TICK_UNIT * 1000
    now = 0
    while now < ms
      __fpga_hal_task_sleep_us(4000)
      now += 4 # L:TASK_TICK_UNIT
    end
    nil
  end

  # C: mrbgems/mruby-task/test/tasktest.c tasktest_block_then_raise
  def __accept_tasktest_block_then_raise(ms)
    __accept_tasktest_block(ms)
    __fpga_raise(RuntimeError, "raised after blocking")
  end

  # ud は数の番地
  # C: mrbgems/mruby-task/test/tasktest.c tasktest_probe_hook
  def __accept_tasktest_probe_hook(ud)
    __fpga_st32(ud, __fpga_ld32(ud) + 1)
  end

  # probe_count_a と probe_count_b (C の static) の番地。初めて使う時に確保し、TaskTest の隠れた iv に番地を持つ
  # C: mrbgems/mruby-task/test/tasktest.c tasktest_probe_count
  def __accept_tasktest_probe_at(which)
    a = __fpga_iv_get(::TaskTest, __fpga_addr(:__probe))
    if __fpga_tag(a) == 0 # L:TAG_NIL
      a = __fpga_calloc(2, 4)
      __fpga_iv_set(::TaskTest, __fpga_addr(:__probe), a)
    end
    a + (__fpga_as_int(which) == 0 ? 0 : 4)
  end

  # C: mrbgems/mruby-task/test/tasktest.c tasktest_install_probe_hook
  def __accept_tasktest_install_probe_hook(which)
    a = __accept_tasktest_probe_at(which)
    __fpga_st32(a, 0)
    __fpga_task_set_scheduler_hook(__fpga_addr(:__accept_tasktest_probe_hook), a)
    nil
  end

  # C: mrbgems/mruby-task/test/tasktest.c tasktest_probe_count
  def __accept_tasktest_probe_count(which)
    __fpga_ld32(__accept_tasktest_probe_at(which))
  end

  # wake_queue は TaskTest の隠れた iv、nil なら wake_armed は偽
  # C: mrbgems/mruby-task/test/tasktest.c tasktest_wake_hook
  def __accept_tasktest_wake_hook(ud)
    q = __fpga_iv_get(::TaskTest, __fpga_addr(:__wake))
    unless __fpga_tag(q) == 0 # L:TAG_NIL
      __fpga_iv_set(::TaskTest, __fpga_addr(:__wake), nil)
      __fpga_task_queue_push(q, 42)
    end
  end

  # C: mrbgems/mruby-task/test/tasktest.c tasktest_install_wake_hook
  def __accept_tasktest_install_wake_hook(q)
    __fpga_iv_set(::TaskTest, __fpga_addr(:__wake), q)
    __fpga_task_set_scheduler_hook(__fpga_addr(:__accept_tasktest_wake_hook), 0)
    nil
  end

  # C: mrbgems/mruby-task/test/tasktest.c tasktest_clear_hook
  def __accept_tasktest_clear_hook
    __fpga_task_set_scheduler_hook(0, 0)
  end

  # C: mrbgems/mruby-task/test/tasktest.c tasktest_run_once
  def __accept_tasktest_run_once
    __fpga_task_run_once
  end

  # C: mrbgems/mruby-task/test/tasktest.c tasktest_reinit_context
  def __accept_tasktest_reinit_context(task, &blk)
    __fpga_raise(ArgumentError, "block required") if __fpga_tag(blk) == 0 # L:TAG_NIL
    __fpga_task_init_context_api(task, __fpga_addr(blk))
  end

  # C: mrbgems/mruby-task/test/tasktest.c tasktest_yield_from_c
  def __accept_tasktest_yield_from_c(&blk)
    __fpga_raise(ArgumentError, "block required") if __fpga_tag(blk) == 0 # L:TAG_NIL
    yield
  end

  # C: mrbgems/mruby-task/test/tasktest.c tasktest_set_svar
  def __accept_tasktest_set_svar
    __fpga_vm_svar_set(0, true) # MRB_SVAR_LASTLINE
    nil
  end

  # C: mrbgems/mruby-task/test/tasktest.c tasktest_run_sync
  def __accept_tasktest_run_sync(&blk)
    __fpga_raise(ArgumentError, "block required") if __fpga_tag(blk) == 0 # L:TAG_NIL
    __fpga_execute_proc_synchronously(__fpga_addr(blk))
  end

  # C: mrbgems/mruby-task/test/tasktest.c tasktest_rerun
  def __accept_tasktest_rerun(task, &blk)
    __fpga_raise(ArgumentError, "block required") if __fpga_tag(blk) == 0 # L:TAG_NIL
    t = __fpga_task_get_ptr(task)
    __fpga_task_check_scheduler_lock
    __fpga_suspend_task_internal(t)
    __fpga_task_reset_context(task)
    __fpga_task_proc_set(task, __fpga_addr(blk))
    __fpga_resume_task_internal(t)
    nil
  end

  # C: mrbgems/mruby-task/test/tasktest.c tasktest_suspend_body
  def __accept_tasktest_suspend_body(task)
    __fpga_suspend_task_internal(__fpga_task_get_ptr(task))
    nil
  end

  # C: mrbgems/mruby-task/test/tasktest.c tasktest_suspending_proc
  def __accept_tasktest_suspending_proc
    __fpga_obj(__accept_proc_new_cfunc(__fpga_addr(:__accept_tasktest_suspend_body)))
  end
end
