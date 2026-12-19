# firmware: mruby-task (mrbgems/mruby-task/src/task.c) の sleep_ms と scheduler (task の context の切り替え、execute_task、mrb_tick、
# task_run_body、mrb_task_run) と、FPGA の HAL (ports/posix/task_hal.c の形を板のモデルの mmio で、D102)。時刻は全 task が待つ時だけ進む (D100)。
# task の状態は mrb_state.task (layout.rb の IMG_task_*)、task の構造体は layout.rb の TK_* (c は中の mrb_context、CTX_*)。
# task の Ruby の API (Task.new ほか、Task の物) は S7-6b、Task::Queue と Task#raise は S7-6c (D141)
module Kernel
  # C: mrbgems/mruby-task/src/task.c mrb_f_sleep_ms
  def sleep_ms(ms)
    __fpga_f_sleep_ms(ms)
  end

  # mrb_define_module_function_id の特異メソッドの側
  # C: mrbgems/mruby-task/src/task.c mrb_f_sleep_ms
  def self.sleep_ms(ms)
    __fpga_f_sleep_ms(ms)
  end
end

class Object
  # C: mrbgems/mruby-task/src/task.c mrb_f_sleep_ms
  def __fpga_f_sleep_ms(ms)
    ms = __fpga_as_int(ms) # mrb_get_args の "i"
    __fpga_raise(ArgumentError, "time interval must be positive") if ms < 0
    __fpga_sleep_ms_impl(__fpga_uint32(ms)) # (uint32_t)ms
    nil
  end

  # C: mrbgems/mruby-task/src/task.c sleep_ms_impl
  def __fpga_sleep_ms_impl(ms)
    __fpga_sleep_us_impl(__fpga_uint32(ms * 1000))
  end

  # root の context と C の関数の中は HAL で止まって待つ。task の中なら WAITING にして switching を立て、VM が次の切り替えの所
  # (C の関数の戻り) で scheduler へ戻る
  # C: mrbgems/mruby-task/src/task.c sleep_us_impl
  def __fpga_sleep_us_impl(usec)
    if __fpga_image(0) == __fpga_image(1) # L:IMG_c L:IMG_root_c
      __fpga_hal_task_sleep_us(usec)
      __fpga_st32(1103 * 4, 0) # L:IMG_task_switching L:WORD
      return nil
    end
    __fpga_task_raise_at_wait(__fpga_task_running)
    if __fpga_task_across_c_boundary
      __fpga_hal_task_sleep_us(usec)
      __fpga_st32(1103 * 4, 0) # L:IMG_task_switching L:WORD
      return nil
    end
    __fpga_task_check_scheduler_lock
    t = __fpga_task_running
    __fpga_task_q_delete(t)
    __fpga_st8(t + 5, 4) # L:TK_STATUS L:TASK_STATUS_WAITING
    __fpga_st8(t + 6, 1) # L:TK_REASON L:TASK_REASON_SLEEP
    __fpga_st32(t + 32, __fpga_task_normalize_wakeup(__fpga_uint32(__fpga_image(1101) + usec / 1000 / 4))) # L:TK_WAKEUP L:IMG_task_tick L:TASK_TICK_UNIT
    w = __fpga_image(1102) # L:IMG_task_wakeup_tick
    __fpga_st32(1102 * 4, __fpga_ld32(t + 32)) if w == 4294967295 || __fpga_int32(__fpga_ld32(t + 32) - w) < 0 # L:IMG_task_wakeup_tick L:WORD L:TK_WAKEUP
    __fpga_task_q_insert(t)
    __fpga_st32(1103 * 4, 1) # L:IMG_task_switching L:WORD
    nil
  end

  # C の関数の中か (vm.c の mrb_task_across_c_boundary: 今の context の cibase より上に cci > 0 の ci があるか。Fiber は無い、D132)。
  # firmware のフレーム (像の中の Proc) は C の関数の写し。呼んだ C の関数そのもの (上に続く firmware のフレームの並び) は数えず、
  # その下に cci > 0 のフレームか firmware のフレームがあれば真 (D105)
  # C: src/vm.c mrb_task_across_c_boundary (D105)
  def __fpga_task_across_c_boundary
    heap = __fpga_image(1085) # L:IMG_heap_start
    ci = __fpga_ld32(__fpga_image(0) + 12) # L:IMG_c L:CTX_CI
    base = __fpga_ld32(__fpga_image(0) + 16) # L:IMG_c L:CTX_CIBASE
    ci -= 64 while ci > base && __fpga_ld32(ci + 8) < heap # L:CI_SIZE L:CI_PROC
    while ci > base
      return true if __fpga_ld8(ci + 1) > 0 || __fpga_ld32(ci + 8) < heap # L:CI_CCI L:CI_PROC
      ci -= 64 # L:CI_SIZE
    end
    false
  end

  # 走っている task (mrb->c の task、root の context なら 0)。mrb->c は task の mrb_task の中の c (MRB2TASK_C)。Fiber は無い (D132)
  # C: mrbgems/mruby-task/src/task.c mrb_task_running (D132)
  def __fpga_task_running
    c = __fpga_image(0) # L:IMG_c
    return 0 if c == __fpga_image(1) # L:IMG_root_c
    c - 72 # L:TK_C MRB2TASK_C
  end

  # C: mrbgems/mruby-task/src/task.c mrb_task_raise_at_wait
  def __fpga_task_raise_at_wait(t)
    if t > 0 && __fpga_ld32(t + 112) > 0 && (__fpga_ld8(t + 8) == 2) == false # L:TK_RAISE L:TK_RAISE_MODE L:TASK_RAISE_NEVER
      exc = __fpga_ld32(t + 112) # L:TK_RAISE
      __fpga_st32(t + 112, 0) # L:TK_RAISE
      __fpga_exc_raise(__fpga_obj(exc))
    end
  end

  # C: mrbgems/mruby-task/include/task.h task_check_scheduler_lock
  def __fpga_task_check_scheduler_lock
    __fpga_raise(RuntimeError, "Cannot use asynchronous Task API during synchronous execution") if __fpga_image(1116) > 0 # L:IMG_task_scheduler_lock
  end

  # C: mrbgems/mruby-task/include/task.h mrb_task_normalize_wakeup
  def __fpga_task_normalize_wakeup(deadline)
    deadline == 4294967295 ? 4294967294 : deadline
  end

  # task の状態が入る queue の見出しの番地 (mrb_state.task.queues の語)
  # C: mrbgems/mruby-task/src/task.c q_get_queue
  def __fpga_task_q_get_queue(t)
    s = __fpga_ld8(t + 5) # L:TK_STATUS
    return 1098 * 4 if s == 2 || s == 3 # L:IMG_task_q_ready L:WORD L:TASK_STATUS_READY L:TASK_STATUS_RUNNING
    return 1099 * 4 if s == 4 # L:IMG_task_q_waiting L:WORD L:TASK_STATUS_WAITING
    return 1100 * 4 if s == 8 # L:IMG_task_q_suspended L:WORD L:TASK_STATUS_SUSPENDED
    1097 * 4 # L:IMG_task_q_dormant L:WORD
  end

  # priority の順 (小さい方が先)、同じ priority は後ろへ
  # C: mrbgems/mruby-task/src/task.c mrb_task_q_insert
  def __fpga_task_q_insert(t)
    q = __fpga_task_q_get_queue(t)
    curr = __fpga_ld32(q)
    prev = 0
    priority = __fpga_ld8(t + 4) # L:TK_PRIORITY
    while curr > 0 && __fpga_ld8(curr + 4) <= priority # L:TK_PRIORITY
      prev = curr
      curr = __fpga_ld32(curr + 0) # L:TK_NEXT
    end
    __fpga_st32(t + 0, curr) # L:TK_NEXT
    if prev == 0
      __fpga_st32(q, t)
    else
      __fpga_st32(prev + 0, t) # L:TK_NEXT
    end
  end

  # C: mrbgems/mruby-task/src/task.c mrb_task_q_delete
  def __fpga_task_q_delete(t)
    q = __fpga_task_q_get_queue(t)
    curr = __fpga_ld32(q)
    prev = 0
    while curr > 0
      if curr == t
        if prev == 0
          __fpga_st32(q, __fpga_ld32(curr + 0)) # L:TK_NEXT
        else
          __fpga_st32(prev + 0, __fpga_ld32(curr + 0)) # L:TK_NEXT L:TK_NEXT
        end
        __fpga_st32(t + 0, 0) # L:TK_NEXT
        return nil
      end
      prev = curr
      curr = __fpga_ld32(curr + 0) # L:TK_NEXT
    end
    nil
  end

  # 止まった task を queue から外して dormant へ (dormant のまま queue に残っていた task は外すだけ)
  # C: mrbgems/mruby-task/src/task.c task_cleanup_if_stopped
  def __fpga_task_cleanup_if_stopped(t)
    if __fpga_ld8(t + 5) == 0 || __fpga_ld32(t + 72 + 28) == 5 # L:TK_STATUS L:TASK_STATUS_DORMANT L:TK_C L:CTX_STATUS L:TASK_STOPPED
      __fpga_task_q_delete(t)
      unless __fpga_ld8(t + 5) == 0 # L:TK_STATUS L:TASK_STATUS_DORMANT
        __fpga_st8(t + 5, 0) # L:TK_STATUS L:TASK_STATUS_DORMANT
        __fpga_task_q_insert(t)
      end
      return true
    end
    false
  end

  # C: mrbgems/mruby-task/src/task.c task_alloc
  def __fpga_task_alloc
    t = __fpga_malloc(120) # L:TK_SIZE
    __fpga_fill(t, 0, 120) # L:TK_SIZE memset (mrb_value の 0 は nil)
    t
  end

  # task の mrb_context (stack と ci の並び) を作り、ci[0] を proc の頭に。stack と ci は固定の大きさ (D140)。
  # 確保できなければ context だけ STOPPED にして NoMemoryError
  # C: mrbgems/mruby-task/src/task.c task_init_context (D140)
  def __fpga_task_init_context(t, pr)
    c = t + 72 # L:TK_C
    __fpga_fill(c, 0, 36) # L:CTX_SIZE mrb_context_zero
    slen = 16384 # L:TASK_STACK_VALUES TASK_STACK_INIT_SIZE と nregs の代わり (D140)
    stbase = __fpga_malloc_simple(slen * 16) # L:VALUE
    cibase = __fpga_malloc_simple(1024 * 64) # L:TASK_CI_FRAMES L:CI_SIZE
    if stbase == 0 || cibase == 0
      __fpga_free(stbase)
      __fpga_free(cibase)
      __fpga_st32(c + 28, 5) # L:CTX_STATUS L:TASK_STOPPED
      __fpga_exc_raise(__fpga_obj(__fpga_image(1080))) # L:IMG_nomem_err
    end
    __fpga_st32(c + 4, stbase) # L:CTX_STBASE
    __fpga_st32(c + 8, stbase + slen * 16) # L:CTX_STEND L:VALUE
    __fpga_fill(stbase + 16, 0, (slen - 1) * 16) # L:VALUE SET_NIL_VALUE を stbase + 1 から stend まで
    __fpga_stv(stbase, __fpga_obj(__fpga_image(4))) # L:IMG_top_self mrb_top_self
    __fpga_st32(c + 16, cibase) # L:CTX_CIBASE
    __fpga_st32(c + 20, cibase + 1024 * 64) # L:CTX_CIEND L:TASK_CI_FRAMES L:CI_SIZE
    __fpga_st32(c + 12, cibase) # L:CTX_CI
    __fpga_fill(cibase, 0, 64) # L:CI_SIZE ci_zero
    __fpga_st32(cibase + 24, __fpga_proc_target_class(pr)) # L:CI_U mrb_vm_ci_target_class_set(ci, MRB_PROC_TARGET_CLASS(proc))
    __fpga_st32(cibase + 8, pr) # L:CI_PROC
    __fpga_st32(cibase + 16, stbase) # L:CI_STACK
    __fpga_st32(cibase + 20, __fpga_ld32(__fpga_ld32(pr + 8) + 8)) # L:CI_PC L:P_BODY L:I_ISEQ proc->body.irep->iseq
    __fpga_st32(c + 28, 0) # L:CTX_STATUS L:TASK_CREATED
  end

  # task の物 (Task の data object の self と mrb_gc_register) は Task の class を写す時 (S7-6b) に作る。今は self は nil (D141)
  # C: mrbgems/mruby-task/src/task.c task_create_common (D141)
  def __fpga_task_create_common(pr, name, priority)
    t = __fpga_task_alloc
    __fpga_st8(t + 4, priority) # L:TK_PRIORITY
    __fpga_st8(t + 5, 2) # L:TK_STATUS L:TASK_STATUS_READY
    __fpga_st8(t + 6, 0) # L:TK_REASON L:TASK_REASON_NONE
    __fpga_stv(t + 16, name) # L:TK_NAME
    __fpga_task_init_context(t, pr)
    __fpga_task_q_insert(t)
    r = __fpga_image(1098) # L:IMG_task_q_ready
    if r > 0 && __fpga_ld8(r + 5) == 3 && priority < __fpga_ld8(r + 4) # L:TK_STATUS L:TASK_STATUS_RUNNING L:TK_PRIORITY
      __fpga_st32(1103 * 4, 1) # L:IMG_task_switching L:WORD
    end
    t
  end

  # mrc_create_task (picoruby-mruby の mrc_utils.c) から呼ぶ。Task の物が無いので、t->self の代わりに mrb_task の番地を返す (D141)
  # C: mrbgems/mruby-task/src/task.c mrb_create_task (D141)
  def __fpga_create_task(pr, name, priority, top_self)
    __fpga_task_check_scheduler_lock
    prio = 128 # L:TASK_PRIORITY_DEFAULT
    unless __fpga_tag(priority) == 0 # L:TAG_NIL
      __fpga_raise(TypeError, "priority must be an Integer") unless __fpga_tag(priority) == 3 # L:TAG_INT
      prio = priority
      __fpga_raise(ArgumentError, "priority must be 0-255") if prio < 0 || prio > 255
    end
    name_val = __fpga_tag(name) == 0 ? "(noname)" : name # L:TAG_NIL
    t = __fpga_task_create_common(pr, name_val, prio)
    __fpga_stv(__fpga_ld32(__fpga_ld32(t + 72 + 12) + 16), top_self) unless __fpga_tag(top_self) == 0 # L:TK_C L:CTX_CI L:CI_STACK L:TAG_NIL
    t
  end

  # 走らせる task の Task#raise を受け、mrb_vm_exec で task の ci から続ける。捕まらなかった例外は結果になる (exception_as_result、
  # vm.c の L_RAISE が cibase で値として返す)。Task#raise の受け取り (mrb->task.raise) は S7-6c (D141)
  # C: mrbgems/mruby-task/src/task.c execute_task_vm (D141)
  def __fpga_execute_task_vm(t, pr, pc)
    __fpga_st8(t + 9, 0) # L:TK_RAISE_WOKEN
    __fpga_stv(t + 56, __fpga_vm_exec(pr, pc)) # L:TK_RESULT
    exc = __fpga_ld32(3 * 4) # L:IMG_exc L:WORD
    if exc > 0
      __fpga_stv(t + 56, __fpga_obj(exc)) # L:TK_RESULT
      __fpga_st32(3 * 4, 0) # L:IMG_exc L:WORD
    end
    __fpga_ldv(t + 56) # L:TK_RESULT
  end

  # task を 1 つ走らせる: mrb->c を task の context にして mrb_vm_exec し、戻ったら元の context に戻す。止まった task は dormant へ。
  # mrb_protect_error は無い (task の中の例外は exception_as_result で値になり、scheduler の firmware のフレームまで来ない、D141)。
  # Fiber は無いので parked と vmexec は無い (D132)
  # C: mrbgems/mruby-task/src/task.c execute_task (D141)
  def __fpga_execute_task(t)
    c = t + 72 # L:TK_C
    ci = __fpga_ld32(c + 12) # L:CTX_CI
    if ci == 0 || __fpga_ld32(ci + 8) == 0 # L:CI_PROC
      __fpga_task_q_delete(t)
      __fpga_st8(t + 5, 0) # L:TK_STATUS L:TASK_STATUS_DORMANT
      __fpga_st32(c + 28, 5) # L:CTX_STATUS L:TASK_STOPPED
      __fpga_task_q_insert(t)
      return nil
    end
    __fpga_st8(t + 7, 3) # L:TK_TIMESLICE L:TASK_TIMESLICE
    __fpga_st8(t + 5, 3) # L:TK_STATUS L:TASK_STATUS_RUNNING
    prev_c = __fpga_image(0) # L:IMG_c
    prev_ci = __fpga_ld32(prev_c + 12) # L:CTX_CI
    prev_cci = __fpga_ld8(prev_ci + 1) # L:CI_CCI
    __fpga_st32(c + 0, prev_c) # L:CTX_PREV
    __fpga_st32(0 * 4, c) # L:IMG_c L:WORD mrb->c = c
    __fpga_st32(t + 108, 0) # L:TK_PARKED
    __fpga_st32(1103 * 4, 0) # L:IMG_task_switching L:WORD
    pr = __fpga_ld32(ci + 8) # L:CI_PROC
    pc = __fpga_ld32(ci + 20) # L:CI_PC
    ai = __fpga_gc_arena_save
    __fpga_stv(t + 56, __fpga_execute_task_vm(t, pr, pc)) # L:TK_RESULT
    __fpga_gc_arena_restore(ai)
    __fpga_st32(1103 * 4, 0) # L:IMG_task_switching L:WORD
    __fpga_st32(0 * 4, prev_c) # L:IMG_c L:WORD
    __fpga_st32(c + 0, 0) # L:CTX_PREV
    __fpga_st32(prev_c + 12, prev_ci) # L:CTX_CI
    __fpga_st8(prev_ci + 1, prev_cci) # L:CI_CCI
    if __fpga_ld32(c + 28) == 5 # L:CTX_STATUS L:TASK_STOPPED
      __fpga_st32(1103 * 4, 0) # L:IMG_task_switching L:WORD
      __fpga_task_q_delete(t)
      __fpga_st8(t + 5, 0) # L:TK_STATUS L:TASK_STATUS_DORMANT
      __fpga_task_q_insert(t)
      __fpga_wake_up_join_waiters(t)
    elsif __fpga_ld8(t + 5) == 3 # L:TK_STATUS L:TASK_STATUS_RUNNING
      __fpga_st8(t + 5, 2) # L:TK_STATUS L:TASK_STATUS_READY
    end
    nil
  end

  # C: mrbgems/mruby-task/src/task.c wake_up_join_waiters
  def __fpga_wake_up_join_waiters(done)
    curr = __fpga_image(1099) # L:IMG_task_q_waiting
    while curr > 0
      nxt = __fpga_ld32(curr + 0) # L:TK_NEXT
      if __fpga_ld8(curr + 6) == 4 && __fpga_ld32(curr + 32) == done # L:TK_REASON L:TASK_REASON_JOIN L:TK_JOIN
        __fpga_task_q_delete(curr)
        __fpga_st8(curr + 5, 2) # L:TK_STATUS L:TASK_STATUS_READY
        __fpga_st8(curr + 6, 0) # L:TK_REASON L:TASK_REASON_NONE
        __fpga_st32(curr + 32, 0) # L:TK_JOIN
        __fpga_task_q_insert(curr)
        if (__fpga_image(0) == __fpga_image(1)) == false && __fpga_image(1103) == 0 # L:IMG_c L:IMG_root_c L:IMG_task_switching
          running = __fpga_task_running
          __fpga_st32(1103 * 4, 1) if running > 0 && __fpga_ld8(curr + 4) < __fpga_ld8(running + 4) # L:IMG_task_switching L:WORD L:TK_PRIORITY L:TK_PRIORITY
        end
      end
      curr = nxt
    end
  end

  # C: mrbgems/mruby-task/src/task.c task_change_state
  def __fpga_task_change_state(t, status)
    __fpga_task_q_delete(t)
    __fpga_st8(t + 5, status) # L:TK_STATUS
    __fpga_task_q_insert(t)
  end

  # scheduler の loop。ready の task を順に走らせ、無ければ idle で待つ。全 task が dormant なら終わる。
  # scheduler_hook と GC.scheduler_driven の step は無い (D141)
  # C: mrbgems/mruby-task/src/task.c task_run_body (D141)
  def __fpga_task_run_body
    while true
      t = __fpga_image(1098) # L:IMG_task_q_ready
      if t == 0
        break if __fpga_image(1099) == 0 && __fpga_image(1100) == 0 # L:IMG_task_q_waiting L:IMG_task_q_suspended 全 task が dormant
        __fpga_hal_task_idle_cpu
        next
      end
      next if __fpga_task_cleanup_if_stopped(t)
      __fpga_execute_task(t)
      __fpga_task_change_state(t, 2) if __fpga_ld8(t + 5) == 2 # L:TASK_STATUS_READY L:TK_STATUS L:TASK_STATUS_READY
      __fpga_incremental_gc unless __fpga_image(1056) == 0 # L:IMG_gc_state L:MRB_GC_STATE_ROOT
    end
    nil
  end

  # mrb_protect_error は無い (scheduler の中の例外は起動のフレームまで巻き戻る、D141)
  # C: mrbgems/mruby-task/src/task.c mrb_task_run (D141)
  def __fpga_task_run
    return nil if __fpga_image(1117) > 0 # L:IMG_task_loop_running
    __fpga_st32(1117 * 4, 1) # L:IMG_task_loop_running L:WORD
    result = __fpga_task_run_body
    __fpga_st32(1117 * 4, 0) # L:IMG_task_loop_running L:WORD
    result
  end

  # tick の割り込み (MRB_TICK_UNIT ms ごと)
  # C: mrbgems/mruby-task/src/task.c mrb_tick
  def __fpga_tick
    tick = __fpga_uint32(__fpga_image(1101) + 1) # L:IMG_task_tick
    __fpga_st32(1101 * 4, tick) # L:IMG_task_tick L:WORD
    t = __fpga_image(1098) # L:IMG_task_q_ready
    if t > 0 && __fpga_ld8(t + 5) == 3 && __fpga_ld8(t + 7) > 0 # L:TK_STATUS L:TASK_STATUS_RUNNING L:TK_TIMESLICE
      __fpga_st8(t + 7, __fpga_ld8(t + 7) - 1) # L:TK_TIMESLICE
      __fpga_st32(1103 * 4, 1) if __fpga_ld8(t + 7) == 0 # L:IMG_task_switching L:WORD L:TK_TIMESLICE
    end
    w = __fpga_image(1102) # L:IMG_task_wakeup_tick
    return nil if w == 4294967295 || __fpga_int32(w - tick) > 0
    curr = __fpga_image(1099) # L:IMG_task_q_waiting
    next_wakeup = 4294967295
    while curr > 0
      nxt = __fpga_ld32(curr + 0) # L:TK_NEXT
      curr_wakeup = 4294967295
      curr_wakeup = __fpga_ld32(curr + 32) if __fpga_ld8(curr + 6) == 1 # L:TK_WAKEUP L:TK_REASON L:TASK_REASON_SLEEP
      if (curr_wakeup == 4294967295) == false
        if __fpga_int32(curr_wakeup - tick) > 0
          next_wakeup = curr_wakeup if next_wakeup == 4294967295 || __fpga_int32(curr_wakeup - next_wakeup) < 0
        else
          __fpga_task_q_delete(curr)
          __fpga_st8(curr + 5, 2) # L:TK_STATUS L:TASK_STATUS_READY
          __fpga_st8(curr + 6, 0) # L:TK_REASON L:TASK_REASON_NONE
          __fpga_task_q_insert(curr)
          __fpga_st32(1103 * 4, 1) # L:IMG_task_switching L:WORD
        end
      end
      curr = nxt
    end
    __fpga_st32(1102 * 4, next_wakeup) # L:IMG_task_wakeup_tick L:WORD
    nil
  end

  # --- HAL (FPGA の板のモデル、D102)
  # mrb_mruby_task_gem_init の状態の初期化と mrb_hal_task_init (tick の timer は板が回す)
  # C: mrbgems/mruby-task/ports/posix/task_hal.c mrb_hal_task_init (D102)
  def __fpga_init_task
    __fpga_st32(1097 * 4, 0) # L:IMG_task_q_dormant L:WORD
    __fpga_st32(1098 * 4, 0) # L:IMG_task_q_ready L:WORD
    __fpga_st32(1099 * 4, 0) # L:IMG_task_q_waiting L:WORD
    __fpga_st32(1100 * 4, 0) # L:IMG_task_q_suspended L:WORD
    __fpga_st32(1101 * 4, 0) # L:IMG_task_tick L:WORD
    __fpga_st32(1102 * 4, 4294967295) # L:IMG_task_wakeup_tick L:WORD
    __fpga_st32(1103 * 4, 0) # L:IMG_task_switching L:WORD
    __fpga_st32(1104 * 4, 0) # L:IMG_task_main_task L:WORD
    __fpga_st32(1116 * 4, 0) # L:IMG_task_scheduler_lock L:WORD
    __fpga_st32(1117 * 4, 0) # L:IMG_task_loop_running L:WORD
  end

  # 割り込みを待ち (WFI)、来た割り込みを処理する
  # C: mrbgems/mruby-task/ports/posix/task_hal.c mrb_hal_task_idle_cpu (D102)
  def __fpga_hal_task_idle_cpu
    __fpga_st32(67108900, 1) # L:MMIO_WFI
    __fpga_task_irq
  end

  # tick の割り込みの処理 (posix は ticker の thread が mrb_tick を呼ぶ。harness の firmware-patches/posix-board-clock.patch では board_tick)
  # C: mrbgems/mruby-task/ports/posix/task_hal.c ticker (D102)
  def __fpga_task_irq
    if __fpga_and(__fpga_ld32(67108904), 1) > 0 # L:MMIO_IRQ L:MMIO_IRQ_TICK
      __fpga_st32(67108904, 1) # L:MMIO_IRQ L:MMIO_IRQ_TICK
      __fpga_tick
    end
  end

  # 止まって待つ sleep: tick の単位に切り捨てた数だけ idle で待つ (D100)
  # C: mrbgems/mruby-task/ports/posix/task_hal.c mrb_hal_task_sleep_us (D100)
  def __fpga_hal_task_sleep_us(usec)
    n = usec / (4 * 1000) # L:TASK_TICK_UNIT
    while n > 0
      __fpga_hal_task_idle_cpu
      n -= 1
    end
  end

  # --- C の整数の型 (D104)
  # (uint32_t)x
  # C: none (D104)
  def __fpga_uint32(x)
    __fpga_and(x, 4294967295)
  end

  # (int32_t)x、(int)x
  # C: none (D104)
  def __fpga_int32(x)
    u = __fpga_and(x, 4294967295)
    u >= 2147483648 ? u - 4294967296 : u
  end
end
