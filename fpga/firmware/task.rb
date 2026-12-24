# firmware: mruby-task (mrbgems/mruby-task/src/task.c) の sleep_ms と scheduler (task の context の切り替え、execute_task、mrb_tick、
# task_run_body、mrb_task_run) と、FPGA の HAL (ports/posix/task_hal.c の形を板のモデルの mmio で、D102)。時刻は全 task が待つ時と、走る命令で進む (D100)。
# task の状態は mrb_state.task (layout.rb の IMG_task_*)、task の構造体は layout.rb の TK_* (c は中の mrb_context、CTX_*)。
# Task の Ruby の API (Task の物、Task::Queue、Task#raise、GC.scheduler_driven) はこの file の後ろ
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

  # task の stack を越えて C の関数 (firmware の写し) の中にいるか。mrb->c から resumer を辿って task の context まで、各 context の
  # 今の ci から cibase の上までに、cci > 0 のフレームか firmware のフレームがあれば真。各 context の一番上の firmware のフレームは
  # 呼んでいる C の関数 (今の context) か Fiber#resume の写し (resumer) なので数えない。命令の罠のフレーム (D11 の続きの種類が
  # 1〜3、6、7) は vm.c の中の道 (OP_SUPER ほか) なので数えない (D105)。C では自分の ci を block やメソッドに置き換える def (instance_eval、
  # send ほか、D184) のフレームも数えず、その def を呼んだ所の cci だけを見る。借りた物でない fiber で resumer の無い物 (transfer) は真。
  # c->vmexec (mrb_fiber_resume の fiber) は firmware に無い (D182)
  # C: src/vm.c mrb_task_across_c_boundary (D105)
  def __fpga_task_across_c_boundary
    heap = __fpga_image(1085) # L:IMG_heap_start
    c = __fpga_image(0) # L:IMG_c
    while true
      ci = __fpga_ld32(c + 12) # L:CTX_CI
      base = __fpga_ld32(c + 16) # L:CTX_CIBASE
      ci -= 64 while ci > base && __fpga_ld32(ci + 8) < heap # L:CI_SIZE L:CI_PROC
      inline = false
      while ci > base
        trap = __fpga_task_trap_frame_p(ci)
        by_trap = __fpga_task_trap_frame_p(ci - 64) # L:CI_SIZE 罠が呼んだフレームの cci (CINFO_SKIP) も数えない
        k = trap ? 0 : __fpga_vm_inline_caller(ci)
        return true if trap == false && ((__fpga_ld8(ci + 1) > 0 && by_trap == false && k == 0) || (__fpga_ld32(ci + 8) < heap && inline == false)) # L:CI_CCI L:CI_PROC
        inline = k > 0
        ci = inline ? k : ci - 64 # L:CI_SIZE
      end
      return c == __fpga_image(1) && (c == __fpga_image(0)) == false unless __fpga_fiber_ctx_p(c) # L:IMG_root_c L:IMG_c 借りた物は root か task の c
      return true if __fpga_ld32(c + 0) == 0 # L:CTX_PREV
      c = __fpga_ld32(c + 0) # L:CTX_PREV
    end
  end

  # 命令の罠のフレームか (D11 の続きの種類が CONT_ADVANCE、CONT_SEND、CONT_VALUE、CONT_KWSEND、CONT_BLKSEND、CONT_ENTER)
  # C: none (D105)
  def __fpga_task_trap_frame_p(ci)
    k = __fpga_ld8(ci + 3) # L:CI_CONT
    k == 1 || k == 2 || k == 3 || k == 6 || k == 7 || k == 8 # L:CONT_ADVANCE L:CONT_SEND L:CONT_VALUE L:CONT_KWSEND L:CONT_BLKSEND L:CONT_ENTER
  end

  # 走っている task (root の context なら 0)。mrb->c は task の mrb_task の中の c か、task が走らせている fiber。fiber の context は
  # resumer を辿って task の c (MRB2TASK_C) へ。resumer の無い fiber (transfer) は ready の queue の RUNNING の task
  # C: mrbgems/mruby-task/src/task.c mrb_task_running
  def __fpga_task_running
    c = __fpga_image(0) # L:IMG_c
    while __fpga_fiber_ctx_p(c)
      prev = __fpga_ld32(c + 0) # L:CTX_PREV
      if prev == 0
        t = __fpga_image(1098) # L:IMG_task_q_ready
        while t > 0
          return t if __fpga_ld8(t + 5) == 3 # L:TK_STATUS L:TASK_STATUS_RUNNING
          t = __fpga_ld32(t + 0) # L:TK_NEXT
        end
        return 0
      end
      c = prev
    end
    return 0 if c == __fpga_image(1) # L:IMG_root_c
    c - 72 # L:TK_C MRB2TASK_C
  end

  # C: mrbgems/mruby-task/src/task.c task_release_fiber
  def __fpga_task_release_fiber(c)
    f = __fpga_ld32(c + 32) # L:CTX_FIB
    if f > 0
      __fpga_st32(f + 8, 1127 * 4) # L:FB_CXT L:IMG_task_gone_context L:WORD
      __fpga_st32(c + 32, 0) # L:CTX_FIB
    end
    nil
  end

  # 止まった task の終わっていない fiber を終わらせる。env を先に閉じる (GC が t->parked から全部に届くうちに)
  # C: mrbgems/mruby-task/src/task.c task_abandon_fibers
  def __fpga_task_abandon_fibers(t)
    c = __fpga_ld32(t + 108) # L:TK_PARKED
    while (c == t + 72) == false # L:TK_C
      return nil if c == 0
      __fpga_env_detach_all(c)
      c = __fpga_ld32(c + 0) # L:CTX_PREV
    end
    c = __fpga_ld32(t + 108) # L:TK_PARKED
    while (c == t + 72) == false # L:TK_C
      prev = __fpga_ld32(c + 0) # L:CTX_PREV
      __fpga_st32(c + 28, 5) # L:CTX_STATUS L:FIBER_TERMINATED
      __fpga_st32(c + 0, 0) # L:CTX_PREV
      c = prev
    end
    __fpga_st32(t + 108, 0) # L:TK_PARKED
    nil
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
      __fpga_task_abandon_fibers(t)
      __fpga_task_q_delete(t)
      unless __fpga_ld8(t + 5) == 0 # L:TK_STATUS L:TASK_STATUS_DORMANT
        __fpga_st8(t + 5, 0) # L:TK_STATUS L:TASK_STATUS_DORMANT
        __fpga_task_q_insert(t)
        __fpga_task_trim_context(t + 72) # L:TK_C (D140)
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

  # task の mrb_context (stack と ci の並び) を作り、ci[0] を proc の頭に。stack と ci は C の始めの大きさに余り (STACK_RESERVE、CI_RESERVE) を足す (D140)。
  # 確保できなければ context だけ STOPPED にして NoMemoryError
  # C: mrbgems/mruby-task/src/task.c task_init_context (D140)
  def __fpga_task_init_context(t, pr)
    c = t + 72 # L:TK_C
    __fpga_fill(c, 0, 36) # L:CTX_SIZE mrb_context_zero
    slen = 64 # L:TASK_STACK_INIT_SIZE
    nregs = __fpga_u16(__fpga_ld32(pr + 8) + 2) # L:P_BODY L:I_NREGS
    slen += nregs if nregs > slen
    slen += 512 # L:STACK_RESERVE (D140)
    cnum = 4 + 48 # L:TASK_CI_INIT_SIZE L:CI_RESERVE (D140)
    stbase = __fpga_malloc_simple(slen * 16) # L:VALUE
    cibase = __fpga_malloc_simple(cnum * 64) # L:CI_SIZE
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
    __fpga_st32(c + 20, cibase + cnum * 64) # L:CTX_CIEND L:CI_SIZE
    __fpga_st32(c + 12, cibase) # L:CTX_CI
    __fpga_fill(cibase, 0, 64) # L:CI_SIZE ci_zero
    __fpga_st32(cibase + 24, __fpga_proc_target_class(pr)) # L:CI_U mrb_vm_ci_target_class_set(ci, MRB_PROC_TARGET_CLASS(proc))
    __fpga_st32(cibase + 8, pr) # L:CI_PROC
    __fpga_st32(cibase + 16, stbase) # L:CI_STACK
    __fpga_st32(cibase + 20, __fpga_ld32(__fpga_ld32(pr + 8) + 8)) # L:CI_PC L:P_BODY L:I_ISEQ proc->body.irep->iseq
    __fpga_st32(c + 28, 0) # L:CTX_STATUS L:TASK_CREATED
  end

  # 止まった task の context の余り (STACK_RESERVE、CI_RESERVE) をその場で返す。終わった task は GC に登録されたまま dormant の queue に残るので、
  # 余りを持たせておくと task 1 つごとに約 11 KB が戻らない。使っている所 (今の ci のフレームの終わりまで) は残す。
  # もう一度走らせる道は mrb_task_reset_context だけで、そこで取り直す。今走っている context (自分を止めた時) は、execute_task が戻った後で返す
  # C: none (D140)
  def __fpga_task_trim_context(c)
    stbase = __fpga_ld32(c + 4) # L:CTX_STBASE
    cibase = __fpga_ld32(c + 16) # L:CTX_CIBASE
    ci = __fpga_ld32(c + 12) # L:CTX_CI
    return nil if stbase == 0 || cibase == 0 || ci == 0
    x = __fpga_image(0) # L:IMG_c
    while x > 0
      return nil if x == c
      x = __fpga_ld32(x + 0) # L:CTX_PREV
    end
    n = __fpga_shr(__fpga_ld32(c + 20) - cibase, 6) # L:CTX_CIEND (CI_SIZE の 64 は 6 bit)
    keep = __fpga_shr(ci - cibase, 6) + 1
    return nil if n <= 48 || keep > 48 # L:CI_RESERVE L:CI_RESERVE もう返した context か、深い所で止まった context
    keep = 4 if keep < 4 # L:TASK_CI_INIT_SIZE
    size = __fpga_shr(__fpga_ld32(c + 8) - stbase, 4) - 512 # L:CTX_STEND L:STACK_RESERVE (VALUE の 16 バイトは 4 bit)
    top = __fpga_shr(__fpga_ld32(ci + 16) - stbase, 4) + __fpga_ci_nregs(ci) # L:CI_STACK
    size = top if size < top
    __fpga_basic_alloc_func(cibase, keep * 64) # L:CI_SIZE 縮めるだけなので番地は変わらない
    __fpga_st32(c + 20, cibase + keep * 64) # L:CTX_CIEND L:CI_SIZE
    if stbase + size * 16 < __fpga_ld32(c + 8) # L:VALUE L:CTX_STEND
      __fpga_basic_alloc_func(stbase, size * 16) # L:VALUE
      __fpga_st32(c + 8, stbase + size * 16) # L:CTX_STEND L:VALUE
    end
    nil
  end

  # C: mrbgems/mruby-task/src/task.c task_create_common
  def __fpga_task_create_common(pr, name, priority)
    t = __fpga_task_alloc
    __fpga_st8(t + 4, priority) # L:TK_PRIORITY
    __fpga_st8(t + 5, 2) # L:TK_STATUS L:TASK_STATUS_READY
    __fpga_st8(t + 6, 0) # L:TK_REASON L:TASK_REASON_NONE
    __fpga_stv(t + 16, name) # L:TK_NAME
    task_obj = __fpga_obj(__fpga_data_object_alloc(__fpga_addr(Task), t, 2)) # L:DATA_TYPE_TASK mrb_class_get(mrb, "Task")
    __fpga_stv(t + 40, task_obj) # L:TK_SELF
    __fpga_gc_register(task_obj)
    __fpga_task_init_context(t, pr)
    __fpga_task_q_insert(t)
    r = __fpga_image(1098) # L:IMG_task_q_ready
    if r > 0 && __fpga_ld8(r + 5) == 3 && priority < __fpga_ld8(r + 4) # L:TK_STATUS L:TASK_STATUS_RUNNING L:TK_PRIORITY
      __fpga_st32(1103 * 4, 1) # L:IMG_task_switching L:WORD
    end
    t
  end

  # mrc_create_task (picoruby-mruby の mrc_utils.c) から呼ぶ
  # C: mrbgems/mruby-task/src/task.c mrb_create_task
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
    __fpga_ldv(t + 40) # L:TK_SELF
  end

  # 前の slice が C の関数の写しの中 (D184) で終わった task のフレームは、その時の arena の位置を CI_AI に持つ。今の slice の
  # mrb_vm_exec の ai が下なら、そこへ下げる (C は ci を置き換えるので内側の ai が無い。上のままだと、戻る時に arena を古い中身まで広げる)
  # C: none (D82)
  def __fpga_task_rebase_ai(t)
    ai = __fpga_image(1074) + 1 # L:IMG_gc_arena_idx CI_AI は ai + 1
    c = __fpga_image(0) # L:IMG_c task の context か、その中で resume した fiber の context
    while c > 0
      ci = __fpga_ld32(c + 12) # L:CTX_CI
      base = __fpga_ld32(c + 16) # L:CTX_CIBASE
      while ci >= base
        w = __fpga_ld32(ci + 56) # L:CI_AI
        protect = __fpga_and(w, 2147483648) # L:CI_AI_PROTECT
        __fpga_st32(ci + 56, ai + protect) if w - protect > ai # L:CI_AI
        ci -= 64 # L:CI_SIZE
      end
      break if c == t + 72 # L:TK_C
      c = __fpga_ld32(c + 0) # L:CTX_PREV
      c = t + 72 if c == 0 # L:TK_C resumer の無い fiber の根 (D183)
    end
  end

  # 走らせる task の Task#raise を受け (raise の来る所が IMMEDIATE か、待ちから起こされた時)、mrb_vm_exec で task の ci から続ける。
  # mrb_vm_exec は mrb->task.raise があれば止まった所から上げる。捕まらなかった例外は結果になる (vm.c の L_RAISE が cibase で値として返す)
  # C: mrbgems/mruby-task/src/task.c execute_task_vm
  def __fpga_execute_task_vm(t, pr, pc)
    __fpga_st32(1118 * 4, 1) # L:IMG_task_exception_as_result L:WORD
    r = __fpga_ld32(t + 112) # L:TK_RAISE
    if r > 0 && (__fpga_ld8(t + 8) == 0 || __fpga_ld8(t + 9) > 0) # L:TK_RAISE_MODE MRB_TASK_RAISE_IMMEDIATE L:TK_RAISE_WOKEN
      __fpga_st32(1119 * 4, r) # L:IMG_task_raise L:WORD
      __fpga_st32(t + 112, 0) # L:TK_RAISE
    end
    __fpga_st8(t + 9, 0) # L:TK_RAISE_WOKEN
    __fpga_task_rebase_ai(t)
    __fpga_stv(t + 56, __fpga_vm_exec(pr, pc)) # L:TK_RESULT
    exc = __fpga_ld32(3 * 4) # L:IMG_exc L:WORD
    if exc > 0
      __fpga_stv(t + 56, __fpga_obj(exc)) # L:TK_RESULT
      __fpga_st32(3 * 4, 0) # L:IMG_exc L:WORD
    end
    __fpga_st32(1118 * 4, 0) # L:IMG_task_exception_as_result L:WORD
    __fpga_ldv(t + 56) # L:TK_RESULT
  end

  # task を 1 つ走らせる: mrb->c を task の context (前の slice が fiber の中で止まったならその fiber、t->parked) にして mrb_vm_exec し、
  # 戻ったら元の context に戻す。slice が task から resume した fiber の中で終わったら t->parked に覚える。止まった task は dormant へ。
  # mrb_protect_error は無い (task の中の例外は exception_as_result で値になり、scheduler の firmware のフレームまで来ない、D141)。
  # vmexec (fiber_terminate を止める印) は無い (D182)
  # C: mrbgems/mruby-task/src/task.c execute_task (D141)
  def __fpga_execute_task(t)
    c = __fpga_ld32(t + 108) # L:TK_PARKED
    c = t + 72 if c == 0 # L:TK_C
    ci = __fpga_ld32(c + 12) # L:CTX_CI
    if ci == 0 || __fpga_ld32(ci + 8) == 0 # L:CI_PROC
      __fpga_task_abandon_fibers(t)
      __fpga_task_q_delete(t)
      __fpga_st8(t + 5, 0) # L:TK_STATUS L:TASK_STATUS_DORMANT
      __fpga_st32(t + 72 + 28, 5) # L:TK_C L:CTX_STATUS L:TASK_STOPPED
      __fpga_task_q_insert(t)
      return nil
    end
    __fpga_st8(t + 7, 3) # L:TK_TIMESLICE L:TASK_TIMESLICE
    __fpga_st8(t + 5, 3) # L:TK_STATUS L:TASK_STATUS_RUNNING
    prev_c = __fpga_image(0) # L:IMG_c
    prev_ci = __fpga_ld32(prev_c + 12) # L:CTX_CI
    prev_cci = __fpga_ld8(prev_ci + 1) # L:CI_CCI
    __fpga_st32(t + 72 + 0, prev_c) # L:TK_C L:CTX_PREV t->c.prev = mrb->c
    __fpga_st32(0 * 4, c) # L:IMG_c L:WORD mrb->c = c
    __fpga_st32(t + 108, 0) # L:TK_PARKED
    __fpga_st32(1103 * 4, 0) # L:IMG_task_switching L:WORD
    pr = __fpga_ld32(ci + 8) # L:CI_PROC
    pc = __fpga_ld32(ci + 20) # L:CI_PC
    ai = __fpga_gc_arena_save
    __fpga_stv(t + 56, __fpga_execute_task_vm(t, pr, pc)) # L:TK_RESULT
    __fpga_gc_arena_restore(ai)
    __fpga_st32(1118 * 4, 0) # L:IMG_task_exception_as_result L:WORD
    __fpga_st32(1103 * 4, 0) # L:IMG_task_switching L:WORD
    x = __fpga_image(0) # L:IMG_c
    while x > 0
      if x == t + 72 # L:TK_C
        unless __fpga_image(0) == t + 72 # L:IMG_c L:TK_C
          __fpga_st32(t + 108, __fpga_image(0)) # L:TK_PARKED L:IMG_c
          __fpga_write_barrier(__fpga_ld32(__fpga_image(0) + 32)) # L:IMG_c L:CTX_FIB
        end
        break
      end
      x = __fpga_ld32(x + 0) # L:CTX_PREV
    end
    __fpga_st32(0 * 4, prev_c) # L:IMG_c L:WORD
    __fpga_st32(t + 72 + 0, 0) # L:TK_C L:CTX_PREV
    __fpga_st32(prev_c + 12, prev_ci) # L:CTX_CI
    __fpga_st8(prev_ci + 1, prev_cci) # L:CI_CCI
    if __fpga_ld32(t + 72 + 28) == 5 # L:TK_C L:CTX_STATUS L:TASK_STOPPED
      __fpga_st32(1103 * 4, 0) # L:IMG_task_switching L:WORD
      __fpga_task_abandon_fibers(t)
      __fpga_task_q_delete(t)
      __fpga_st8(t + 5, 0) # L:TK_STATUS L:TASK_STATUS_DORMANT
      __fpga_task_q_insert(t)
      __fpga_task_trim_context(t + 72) # L:TK_C (D140)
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

  # scheduler の loop。ready の task を順に走らせ、無ければ GC.scheduler_driven の step か idle で待つ。全 task が dormant なら終わる。
  # C: mrbgems/mruby-task/src/task.c task_run_body (D141)
  def __fpga_task_run_body
    while true
      __fpga_task_call_scheduler_hook if __fpga_image(1136) > 0 # L:IMG_task_scheduler_hook
      t = __fpga_image(1098) # L:IMG_task_q_ready
      if t == 0
        break if __fpga_image(1099) == 0 && __fpga_image(1100) == 0 # L:IMG_task_q_waiting L:IMG_task_q_suspended 全 task が dormant
        if __fpga_gc_scheduler_pending
          __fpga_gc_step # mrb_gc_scheduler_jitter は MRB_GC_PROFILE だけ
          next
        end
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

  # fn は mrb->task.scheduler_hook の C の関数にあたる Object の def の名前 (シンボルの番号、0 は外す)、ud はその引数の整数
  # C: mrbgems/mruby-task/src/task.c mrb_task_set_scheduler_hook
  def __fpga_task_set_scheduler_hook(fn, ud)
    __fpga_st32(1136 * 4, fn) # L:IMG_task_scheduler_hook L:WORD
    __fpga_st32(1137 * 4, ud) # L:IMG_task_scheduler_hook_ud L:WORD
    nil
  end

  # mrb->task.scheduler_hook(mrb, mrb->task.scheduler_hook_ud)
  # C: mrbgems/mruby-task/src/task.c task_run_body
  def __fpga_task_call_scheduler_hook
    __fpga_sendv(nil, __fpga_mkval(4, __fpga_image(1136)), [__fpga_image(1137)], nil, true) # L:TAG_SYM L:IMG_task_scheduler_hook L:IMG_task_scheduler_hook_ud
    nil
  end

  # 1 回だけ進める scheduler の入口。GC.scheduler_driven の 1 step を進めたら真、することが無ければ nil、終わった task の結果はそのまま返す
  # C: mrbgems/mruby-task/src/task.c mrb_task_run_once
  def __fpga_task_run_once
    __fpga_task_call_scheduler_hook if __fpga_image(1136) > 0 # L:IMG_task_scheduler_hook
    t = __fpga_image(1098) # L:IMG_task_q_ready
    if t == 0
      return nil unless __fpga_gc_scheduler_pending
      __fpga_gc_step # mrb_gc_scheduler_jitter は MRB_GC_PROFILE だけ
      return true
    end
    return true if __fpga_task_cleanup_if_stopped(t)
    __fpga_execute_task(t)
    __fpga_task_change_state(t, 2) if __fpga_ld8(t + 5) == 2 # L:TASK_STATUS_READY L:TK_STATUS L:TASK_STATUS_READY
    __fpga_incremental_gc unless __fpga_image(1056) == 0 # L:IMG_gc_state L:MRB_GC_STATE_ROOT
    return __fpga_ldv(t + 56) if __fpga_ld8(t + 5) == 0 # L:TK_RESULT L:TK_STATUS L:TASK_STATUS_DORMANT
    true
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
      curr_wakeup = __fpga_ld32(curr + 36) if __fpga_ld8(curr + 6) == 8 # L:TK_QUEUE_WAKEUP L:TK_REASON L:TASK_REASON_QUEUE
      if (curr_wakeup == 4294967295) == false
        if __fpga_int32(curr_wakeup - tick) > 0
          next_wakeup = curr_wakeup if next_wakeup == 4294967295 || __fpga_int32(curr_wakeup - next_wakeup) < 0
        else
          __fpga_task_q_delete(curr)
          __fpga_st8(curr + 5, 2) # L:TK_STATUS L:TASK_STATUS_READY
          if __fpga_ld8(curr + 6) == 8 # L:TK_REASON L:TASK_REASON_QUEUE
            __fpga_st32(curr + 32, 0) # L:TK_QUEUE_TARGET
            __fpga_st32(curr + 36, 4294967295) # L:TK_QUEUE_WAKEUP
          end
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
    __fpga_st32(1118 * 4, 0) # L:IMG_task_exception_as_result L:WORD
    __fpga_st32(1119 * 4, 0) # L:IMG_task_raise L:WORD
    __fpga_task_set_scheduler_hook(0, 0)
    __fpga_init_task_queue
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

# Task の Ruby の API (task.c の mrb_mruby_task_gem_init の mrb_define_*)。Task の物は class Task (CDATA) の data object で、
# data は mrb_task の番地 (mrb_task_type は DATA_TYPE_TASK、D108)
class Task
  # C: mrbgems/mruby-task/src/task.c mrb_task_s_new
  def self.new(name: __fpga_undef, priority: __fpga_undef, &blk)
    __fpga_raise(ArgumentError, "tried to create task without a block") if __fpga_tag(blk) == 0 # L:TAG_NIL
    name_val = nil
    prio = 128 # L:TASK_PRIORITY_DEFAULT
    unless __fpga_tag(name) == 6 # L:TAG_UNDEF
      __fpga_raise(TypeError, "name must be a String") unless __fpga_tag(name) == 7 && __fpga_tt(__fpga_addr(name)) == 18 # L:TAG_OBJ L:TT_STRING
      name_val = name
    end
    unless __fpga_tag(priority) == 6 # L:TAG_UNDEF
      __fpga_raise(TypeError, "priority must be an Integer") unless __fpga_tag(priority) == 3 # L:TAG_INT
      prio = priority
      __fpga_raise(ArgumentError, "priority must be 0-255") if prio < 0 || prio > 255
    end
    t = __fpga_task_create_common(__fpga_addr(blk), name_val, prio)
    __fpga_ldv(t + 40) # L:TK_SELF
  end

  # root の context は main の task (Task.current が初めて呼ばれた時に作る。queue には入らない)
  # C: mrbgems/mruby-task/src/task.c mrb_task_s_current
  def self.current
    running = __fpga_task_running
    return __fpga_ldv(running + 40) if running > 0 # L:TK_SELF
    if __fpga_image(1104) == 0 # L:IMG_task_main_task
      data = __fpga_data_object_alloc(__fpga_addr(self), 0, 2) # L:DATA_TYPE_TASK
      t = __fpga_calloc(1, 120) # L:TK_SIZE
      __fpga_st8(t + 4, 0) # L:TK_PRIORITY
      __fpga_st8(t + 5, 3) # L:TK_STATUS L:TASK_STATUS_RUNNING
      __fpga_stv(t + 16, "main") # L:TK_NAME
      __fpga_stv(t + 40, __fpga_obj(data)) # L:TK_SELF
      __fpga_st32(data + 12, t) # L:D_DATA
      __fpga_gc_register(__fpga_ldv(t + 40)) # L:TK_SELF
      __fpga_st32(1104 * 4, t) # L:IMG_task_main_task L:WORD
    end
    __fpga_ldv(__fpga_image(1104) + 40) # L:IMG_task_main_task L:TK_SELF
  end

  # C: mrbgems/mruby-task/src/task.c mrb_task_s_list
  def self.list
    ary = __fpga_obj(__fpga_ary_new_capa(0))
    i = 0
    while i < 4 # MRB_NUM_TASK_QUEUE
      t = __fpga_image(1097 + i) # L:IMG_task_q_dormant
      while t > 0
        ary.__fpga_push1(__fpga_ldv(t + 40)) # L:TK_SELF
        t = __fpga_ld32(t + 0) # L:TK_NEXT
      end
      i += 1
    end
    ary
  end

  # root の context からは ready の task を 1 つ走らせる (task_run_one_iteration)。task の中は切り替えを頼む
  # C: mrbgems/mruby-task/src/task.c mrb_task_s_pass
  def self.pass
    if __fpga_image(0) == __fpga_image(1) # L:IMG_c L:IMG_root_c
      __fpga_task_run_one_iteration
    else
      __fpga_raise(RuntimeError, "can't pass across C function boundary") if __fpga_task_across_c_boundary
      __fpga_st32(1103 * 4, 1) # L:IMG_task_switching L:WORD
    end
    nil
  end

  # 排他 (mrb_task_excl_enter と MRB_ENSURE) は無い (D141)
  # C: mrbgems/mruby-task/src/task.c mrb_task_s_stat (D141)
  def self.stat
    data = __fpga_hash_new
    __fpga_hash_set(data, :tick, __fpga_image(1101)) # L:IMG_task_tick
    __fpga_hash_set(data, :wakeup_tick, __fpga_image(1102)) # L:IMG_task_wakeup_tick
    __fpga_hash_set(data, :dormant, __fpga_task_stat_sub(__fpga_image(1097))) # L:IMG_task_q_dormant
    __fpga_hash_set(data, :ready, __fpga_task_stat_sub(__fpga_image(1098))) # L:IMG_task_q_ready
    __fpga_hash_set(data, :waiting, __fpga_task_stat_sub(__fpga_image(1099))) # L:IMG_task_q_waiting
    __fpga_hash_set(data, :suspended, __fpga_task_stat_sub(__fpga_image(1100))) # L:IMG_task_q_suspended
    data
  end

  # 名前は C の中で比べる (== を送らない)
  # C: mrbgems/mruby-task/src/task.c mrb_task_s_get
  def self.get(name)
    __fpga_ensure_string_type(name) # mrb_get_args の S
    i = 0
    while i < 4 # MRB_NUM_TASK_QUEUE
      t = __fpga_image(1097 + i) # L:IMG_task_q_dormant
      while t > 0
        n = __fpga_ldv(t + 16) # L:TK_NAME
        return __fpga_ldv(t + 40) if __fpga_tag(n) == 7 && __fpga_tt(__fpga_addr(n)) == 18 && __fpga_str_equal(n, name) # L:TK_SELF L:TAG_OBJ L:TT_STRING
        t = __fpga_ld32(t + 0) # L:TK_NEXT
      end
      i += 1
    end
    nil
  end

  # C: mrbgems/mruby-task/src/task.c mrb_task_s_run
  def self.run
    __fpga_task_run
  end

  # C: mrbgems/mruby-task/src/task.c mrb_task_s_tick
  def self.tick
    __fpga_image(1101) * 4 # L:IMG_task_tick L:TASK_TICK_UNIT
  end

  # C: mrbgems/mruby-task/src/task.c mrb_task_status
  def status
    s = __fpga_ld8(__fpga_task_get_ptr(self) + 5) # L:TK_STATUS
    return :RUNNING if s == 3 # L:TASK_STATUS_RUNNING
    return :READY if s == 2 # L:TASK_STATUS_READY
    return :WAITING if s == 4 # L:TASK_STATUS_WAITING
    return :SUSPENDED if s == 8 # L:TASK_STATUS_SUSPENDED
    return :DORMANT if s == 0 # L:TASK_STATUS_DORMANT
    :UNKNOWN
  end

  # "#<Task:%p 名前:状態>"。名前は String か Symbol、ほかは (unnamed)
  # C: mrbgems/mruby-task/src/task.c mrb_task_inspect
  def inspect
    t = __fpga_task_get_ptr(self)
    s = __fpga_ld8(t + 5) # L:TK_STATUS
    status_str = "UNKNOWN"
    status_str = "RUNNING" if s == 3 # L:TASK_STATUS_RUNNING
    status_str = "READY" if s == 2 # L:TASK_STATUS_READY
    status_str = "WAITING" if s == 4 # L:TASK_STATUS_WAITING
    status_str = "SUSPENDED" if s == 8 # L:TASK_STATUS_SUSPENDED
    status_str = "DORMANT" if s == 0 # L:TASK_STATUS_DORMANT
    n = __fpga_ldv(t + 16) # L:TK_NAME
    if __fpga_tag(n) == 7 && __fpga_tt(__fpga_addr(n)) == 18 # L:TAG_OBJ L:TT_STRING
      name_str = n
    elsif __fpga_tag(n) == 4 # L:TAG_SYM
      name_str = __fpga_sym_str(__fpga_addr(n))
    else
      name_str = "(unnamed)"
    end
    buf = "\x23<Task:"
    __fpga_str_cat_str(buf, __fpga_ptr_to_str(t))
    __fpga_str_cat_str(buf, " ")
    __fpga_str_cat_str(buf, name_str)
    __fpga_str_cat_str(buf, ":")
    __fpga_str_cat_str(buf, status_str)
    __fpga_str_cat_str(buf, ">")
  end

  # C: mrbgems/mruby-task/src/task.c mrb_task_name
  def name
    n = __fpga_ldv(__fpga_task_get_ptr(self) + 16) # L:TK_NAME
    return "(noname)" if __fpga_tag(n) == 0 # L:TAG_NIL
    n
  end

  # C: mrbgems/mruby-task/src/task.c mrb_task_set_name
  def name=(name)
    t = __fpga_task_get_ptr(self)
    __fpga_stv(t + 16, name) # L:TK_NAME
    name
  end

  # C: mrbgems/mruby-task/src/task.c mrb_task_priority
  def priority
    __fpga_ld8(__fpga_task_get_ptr(self) + 4) # L:TK_PRIORITY
  end

  # C: mrbgems/mruby-task/src/task.c mrb_task_set_priority
  def priority=(priority)
    t = __fpga_task_get_ptr(self)
    priority = __fpga_as_int(priority) # mrb_get_args の "i"
    __fpga_raise(ArgumentError, "priority must be 0-255") if priority < 0 || priority > 255
    __fpga_st8(t + 4, priority) # L:TK_PRIORITY
    s = __fpga_ld8(t + 5) # L:TK_STATUS
    if s == 2 || s == 3 # L:TASK_STATUS_READY L:TASK_STATUS_RUNNING
      __fpga_task_q_delete(t)
      __fpga_task_q_insert(t)
    end
    priority
  end

  # C: mrbgems/mruby-task/src/task.c mrb_task_suspend
  def suspend
    t = __fpga_task_get_ptr(self)
    __fpga_task_check_scheduler_lock
    __fpga_suspend_task_internal(t)
    self
  end

  # C: mrbgems/mruby-task/src/task.c mrb_task_resume
  def resume
    t = __fpga_task_get_ptr(self)
    __fpga_task_check_scheduler_lock
    __fpga_resume_task_internal(t)
    self
  end

  # C: mrbgems/mruby-task/src/task.c mrb_task_terminate
  def terminate
    t = __fpga_task_get_ptr(self)
    __fpga_task_check_scheduler_lock
    __fpga_terminate_task_internal(t)
    self
  end

  # C: mrbgems/mruby-task/src/task.c mrb_task_close
  def close
    __fpga_close_task(self)
    nil
  end

  # C: mrbgems/mruby-task/src/task.c mrb_task_join
  def join
    t = __fpga_task_get_ptr(self)
    __fpga_raise(RuntimeError, "join can only be called from running task") if __fpga_image(0) == __fpga_image(1) # L:IMG_c L:IMG_root_c
    current = __fpga_task_running
    __fpga_raise(ArgumentError, "can't join self") if t == current
    return __fpga_ldv(t + 56) if __fpga_ld8(t + 5) == 0 # L:TK_RESULT L:TK_STATUS L:TASK_STATUS_DORMANT
    __fpga_raise(RuntimeError, "can't join across C function boundary") if __fpga_task_across_c_boundary
    __fpga_task_check_scheduler_lock
    __fpga_task_raise_at_wait(current)
    __fpga_task_q_delete(current)
    __fpga_st8(current + 5, 4) # L:TK_STATUS L:TASK_STATUS_WAITING
    __fpga_st8(current + 6, 4) # L:TK_REASON L:TASK_REASON_JOIN
    __fpga_st32(current + 32, t) # L:TK_JOIN
    __fpga_task_q_insert(current)
    __fpga_st32(1103 * 4, 1) # L:IMG_task_switching L:WORD
    __fpga_ldv(t + 56) # L:TK_RESULT
  end

  # C: mrbgems/mruby-task/src/task.c mrb_task_value
  def value
    __fpga_task_value(self)
  end
end

module Kernel
  # C: mrbgems/mruby-task/src/task.c mrb_f_sleep
  def sleep(sec = __fpga_undef)
    __fpga_f_sleep(sec)
  end

  # mrb_define_module_function_id の特異メソッドの側
  # C: mrbgems/mruby-task/src/task.c mrb_f_sleep
  def self.sleep(sec = __fpga_undef)
    __fpga_f_sleep(sec)
  end

  # C: mrbgems/mruby-task/src/task.c mrb_f_usleep
  def usleep(usec)
    __fpga_f_usleep(usec)
  end

  # mrb_define_module_function_id の特異メソッドの側
  # C: mrbgems/mruby-task/src/task.c mrb_f_usleep
  def self.usleep(usec)
    __fpga_f_usleep(usec)
  end
end

class Object
  # TASK_GET_PTR_OR_RAISE: mrb_data_get_ptr (Task でなければ TypeError) の data が NULL (close した task) なら ArgumentError
  # C: mrbgems/mruby-task/src/task.c TASK_GET_PTR_OR_RAISE
  def __fpga_task_get_ptr(obj)
    t = __fpga_data_get_ptr(obj, 2) # L:DATA_TYPE_TASK
    __fpga_raise(ArgumentError, "invalid task") if t == 0
    t
  end

  # C: mrbgems/mruby-task/src/task.c mrb_task_value
  def __fpga_task_value(task)
    t = __fpga_data_check_get_ptr(task, 2) # L:DATA_TYPE_TASK
    return nil if t == 0
    __fpga_ldv(t + 56) # L:TK_RESULT
  end

  # 引数が無ければ task を SUSPENDED にする (root の context では何もしない)。秒は uint32_t の µs に収まる所までで、待った秒を返す
  # C: mrbgems/mruby-task/src/task.c mrb_f_sleep
  def __fpga_f_sleep(sec)
    if __fpga_tag(sec) == 6 # L:TAG_UNDEF
      return nil if __fpga_image(0) == __fpga_image(1) # L:IMG_c L:IMG_root_c
      __fpga_raise(RuntimeError, "can't sleep across C function boundary") if __fpga_task_across_c_boundary
      __fpga_task_check_scheduler_lock
      t = __fpga_task_running
      __fpga_task_raise_at_wait(t)
      __fpga_task_q_delete(t)
      __fpga_st8(t + 5, 8) # L:TK_STATUS L:TASK_STATUS_SUSPENDED
      __fpga_task_q_insert(t)
      __fpga_st32(1103 * 4, 1) # L:IMG_task_switching L:WORD
      return nil
    end
    f = __fpga_as_float(sec) # mrb_get_args の "|f"
    __fpga_raise(ArgumentError, "time interval must be positive") if __fpga_f64_cmp(f, 0) < 0
    sec_max = 4294 # (mrb_int)(UINT32_MAX / 1000000)
    if __fpga_f64_cmp(f, __fpga_f64_from_int(sec_max)) > 0
      ms = sec_max * 1000
    else
      ms = __fpga_f64_to_int(__fpga_f64_mul(f, __fpga_f64_from_int(1000))) # (mrb_int)(sec * 1000)
    end
    __fpga_sleep_ms_impl(__fpga_uint32(ms))
    ms / 1000
  end

  # C: mrbgems/mruby-task/src/task.c mrb_f_usleep
  def __fpga_f_usleep(usec)
    usec = __fpga_as_int(usec) # mrb_get_args の "i"
    __fpga_raise(ArgumentError, "time interval must be positive") if usec < 0
    __fpga_sleep_us_impl(__fpga_uint32(usec))
    usec
  end

  # C: mrbgems/mruby-task/src/task.c mrb_stat_sub
  def __fpga_task_stat_sub(queue)
    stat = __fpga_hash_new
    tasks = __fpga_obj(__fpga_ary_new_capa(0))
    curr = queue
    count = 0
    while curr > 0
      count += 1
      tasks.__fpga_push1(__fpga_ldv(curr + 40)) # L:TK_SELF
      curr = __fpga_ld32(curr + 0) # L:TK_NEXT
    end
    __fpga_hash_set(stat, :count, count)
    __fpga_hash_set(stat, :tasks, tasks)
    stat
  end

  # C: mrbgems/mruby-task/src/task.c task_run_one_iteration
  def __fpga_task_run_one_iteration
    __fpga_task_call_scheduler_hook if __fpga_image(1136) > 0 # L:IMG_task_scheduler_hook
    t = __fpga_image(1098) # L:IMG_task_q_ready
    return nil if t == 0
    return nil if __fpga_task_cleanup_if_stopped(t)
    __fpga_execute_task(t)
    nil
  end

  # WAITING と DORMANT の task も SUSPENDED にする
  # C: mrbgems/mruby-task/src/task.c suspend_task_internal
  def __fpga_suspend_task_internal(t)
    return nil if __fpga_ld8(t + 5) == 8 # L:TK_STATUS L:TASK_STATUS_SUSPENDED
    need_switch = t == __fpga_image(1098) || __fpga_ld8(t + 5) == 3 # L:IMG_task_q_ready L:TK_STATUS L:TASK_STATUS_RUNNING
    __fpga_task_change_state(t, 8) # L:TASK_STATUS_SUSPENDED
    __fpga_st32(1103 * 4, 1) if need_switch # L:IMG_task_switching L:WORD
    nil
  end

  # C: mrbgems/mruby-task/src/task.c resume_task_internal
  def __fpga_resume_task_internal(t)
    return nil unless __fpga_ld8(t + 5) == 8 # L:TK_STATUS L:TASK_STATUS_SUSPENDED
    reason = __fpga_ld8(t + 6) # L:TK_REASON
    target = reason == 0 ? 2 : 4 # L:TASK_REASON_NONE L:TASK_STATUS_READY L:TASK_STATUS_WAITING
    __fpga_task_change_state(t, target)
    r = __fpga_image(1098) # L:IMG_task_q_ready
    if target == 2 && r > 0 && __fpga_ld8(r + 5) == 3 # L:TASK_STATUS_READY L:TK_STATUS L:TASK_STATUS_RUNNING
      __fpga_st32(1103 * 4, 1) if __fpga_ld8(t + 4) < __fpga_ld8(r + 4) # L:IMG_task_switching L:WORD L:TK_PRIORITY L:TK_PRIORITY
    end
    reason = __fpga_ld8(t + 6) # L:TK_REASON
    qw = __fpga_ld32(t + 36) # L:TK_QUEUE_WAKEUP
    if reason == 1 || (reason == 8 && (qw == 4294967295) == false) # L:TASK_REASON_SLEEP L:TASK_REASON_QUEUE
      task_wakeup = reason == 1 ? __fpga_ld32(t + 32) : qw # L:TASK_REASON_SLEEP L:TK_WAKEUP
      w = __fpga_image(1102) # L:IMG_task_wakeup_tick
      __fpga_st32(1102 * 4, task_wakeup) if w == 4294967295 || __fpga_int32(task_wakeup - w) < 0 # L:IMG_task_wakeup_tick L:WORD
    end
    nil
  end

  # C: mrbgems/mruby-task/src/task.c terminate_task_internal
  def __fpga_terminate_task_internal(t)
    return nil if __fpga_ld8(t + 5) == 0 # L:TK_STATUS L:TASK_STATUS_DORMANT
    was_running = __fpga_ld8(t + 5) == 3 # L:TK_STATUS L:TASK_STATUS_RUNNING
    __fpga_task_abandon_fibers(t)
    __fpga_task_q_delete(t)
    __fpga_st8(t + 5, 0) # L:TK_STATUS L:TASK_STATUS_DORMANT
    __fpga_st32(t + 72 + 28, 5) # L:TK_C L:CTX_STATUS L:TASK_STOPPED
    __fpga_task_q_insert(t)
    __fpga_task_trim_context(t + 72) # L:TK_C (D140)
    __fpga_wake_up_join_waiters(t)
    __fpga_st32(1103 * 4, 1) if was_running # L:IMG_task_switching L:WORD
    nil
  end

  # C: mrbgems/mruby-task/src/task.c mrb_close_task
  def __fpga_close_task(task)
    __fpga_task_check_scheduler_lock
    t = __fpga_data_check_get_ptr(task, 2) # L:DATA_TYPE_TASK
    return nil if t == 0
    if t == __fpga_image(1104) || ((__fpga_image(0) == __fpga_image(1)) == false && t == __fpga_task_running) # L:IMG_task_main_task L:IMG_c L:IMG_root_c
      __fpga_raise(RuntimeError, "can't close current task")
    end
    __fpga_terminate_task_internal(t)
    __fpga_task_q_delete(t)
    __fpga_st32(__fpga_addr(task) + 12, 0) # L:D_DATA DATA_PTR(task) = NULL
    __fpga_env_detach_all(t + 72) # L:TK_C task_unshare_envs
    __fpga_task_free(t)
    nil
  end

  # --- 埋め込む側 (picoruby-sandbox ほか) が task の context を使い回す API。task は Task の物、pr は Proc の番地
  # context の stack、ci、svars を捨てて、pr の頭から作り直す
  # C: mrbgems/mruby-task/src/task.c mrb_task_init_context
  def __fpga_task_init_context_api(task, pr)
    __fpga_task_check_scheduler_lock
    t = __fpga_data_check_get_ptr(task, 2) # L:DATA_TYPE_TASK
    return nil if t == 0
    __fpga_task_abandon_fibers(t)
    __fpga_task_release_context(t + 72) # L:TK_C
    __fpga_task_init_context(t, pr)
    nil
  end

  # task_release_fiber、task_unshare_envs の後、stack と ci と svars を返す
  # C: mrbgems/mruby-task/src/task.c mrb_task_init_context
  def __fpga_task_release_context(c)
    __fpga_task_release_fiber(c)
    __fpga_env_detach_all(c) # task_unshare_envs
    __fpga_free(__fpga_ld32(c + 4)) # L:CTX_STBASE
    __fpga_st32(c + 4, 0) # L:CTX_STBASE
    __fpga_free(__fpga_ld32(c + 16)) # L:CTX_CIBASE
    __fpga_st32(c + 16, 0) # L:CTX_CIBASE
    __fpga_free(__fpga_ld32(c + 24)) # L:CTX_SVARS
    __fpga_st32(c + 24, 0) # L:CTX_SVARS
    nil
  end

  # C: mrbgems/mruby-task/src/task.c mrb_task_reset_context
  def __fpga_task_reset_context(task)
    __fpga_task_check_scheduler_lock
    t = __fpga_data_check_get_ptr(task, 2) # L:DATA_TYPE_TASK
    return nil if t == 0
    c = t + 72 # L:TK_C
    __fpga_task_abandon_fibers(t)
    ci = __fpga_ld32(c + 16) # L:CTX_CIBASE
    __fpga_st32(c + 12, ci) # L:CTX_CI
    n = __fpga_shr(__fpga_ld32(c + 20) - ci, 6) # L:CTX_CIEND (CI_SIZE の 64 は 6 bit)
    if ci > 0 && n <= 48 # L:CI_RESERVE 止まった時に返した余りを取り直す (D140)。止まった context は mark しないので、ci の Proc は読まない
      size = __fpga_shr(__fpga_ld32(c + 8) - __fpga_ld32(c + 4), 4) # L:CTX_STEND L:CTX_STBASE (VALUE の 16 バイトは 4 bit)
      __fpga_op_stack_extend(c, size + 512, 4 + 48) # L:STACK_RESERVE L:TASK_CI_INIT_SIZE L:CI_RESERVE
      ci = __fpga_ld32(c + 16) # L:CTX_CIBASE
    end
    __fpga_st32(c + 28, 0) # L:CTX_STATUS L:TASK_CREATED
    if ci > 0
      e = __fpga_ci_env(ci) # mrb_vm_ci_target_class_set
      __fpga_st32(e > 0 ? e + 0 : ci + 24, __fpga_image(5)) # L:H_CLASS L:CI_U L:IMG_object_class
      __fpga_ci_svar_set(c, ci, 0)
    end
    nil
  end

  # 今のフレームに Proc を置く。stack は、そのフレームの位置から nregs が収まるように伸ばす (余り STACK_RESERVE も、D140)
  # C: mrbgems/mruby-task/src/task.c mrb_task_proc_set
  def __fpga_task_proc_set(task, pr)
    __fpga_task_check_scheduler_lock
    t = __fpga_data_check_get_ptr(task, 2) # L:DATA_TYPE_TASK
    return nil if t == 0
    c = t + 72 # L:TK_C
    pr = __fpga_ld32(pr + 12) while pr > 0 && __fpga_and(__fpga_ld32(pr + 24), 8192) > 0 # L:P_UPPER L:P_FLAGS L:PROC_ALIAS
    irep = pr == 0 || __fpga_bt_cfunc_p(pr) ? 0 : __fpga_ld32(pr + 8) # L:P_BODY
    if irep > 0 && __fpga_ld32(c + 4) > 0 && __fpga_ld32(c + 12) > 0 # L:CTX_STBASE L:CTX_CI
      off = __fpga_shr(__fpga_ld32(__fpga_ld32(c + 12) + 16) - __fpga_ld32(c + 4), 4) # L:CTX_CI L:CI_STACK L:CTX_STBASE (VALUE の 16 バイトは 4 bit)
      __fpga_op_stack_extend(c, off + __fpga_u16(irep + 2) + 512, 0) # L:I_NREGS L:STACK_RESERVE (D140)
    end
    if irep > 0 && __fpga_ld32(c + 16) > 0 # L:CTX_CIBASE
      e = __fpga_ci_env(__fpga_ld32(c + 16)) # L:CTX_CIBASE
      nlocals = __fpga_u16(irep + 0) # L:I_NLOCALS
      if e > 0 && __fpga_ld32(e + 12) > 0 && __fpga_and(__fpga_shr(__fpga_ld32(e + 4), 12), 255) < nlocals # L:E_CXT L:H_FLAGS L:H_FLAGS_SHIFT MRB_ENV_ONSTACK_P MRB_ENV_LEN
        __fpga_st32(e + 4, __fpga_or(__fpga_and(__fpga_ld32(e + 4), __fpga_xor(__fpga_shl(255, 12), -1)), __fpga_shl(nlocals, 12))) # L:H_FLAGS L:H_FLAGS_SHIFT MRB_ENV_SET_LEN
      end
    end
    ci = __fpga_ld32(c + 12) # L:CTX_CI
    if ci > 0 && pr > 0
      __fpga_st32(ci + 8, pr) # L:CI_PROC mrb_vm_ci_proc_set
      __fpga_st32(ci + 20, __fpga_ld32(__fpga_ld32(pr + 8) + 8)) # L:CI_PC L:P_BODY L:I_ISEQ
    end
    nil
  end

  # Proc を、一時の task で最後まで走らせて結果を返す (切り替えは無い)。捕まらない例外は、上げずに結果として返す。
  # C の argc と argv は使われていないので取らない。vmexec (fiber_terminate を止める印) は無い (D182)
  # C: mrbgems/mruby-task/src/task.c mrb_execute_proc_synchronously
  def __fpga_execute_proc_synchronously(pr)
    ai = __fpga_gc_arena_save
    lock = __fpga_image(1116) # L:IMG_task_scheduler_lock
    __fpga_raise(RuntimeError, "scheduler lock overflow") if lock >= 255 # MRB_TASK_SCHEDULER_LOCK_MAX
    __fpga_st32(1116 * 4, lock + 1) # L:IMG_task_scheduler_lock L:WORD
    t = __fpga_task_alloc
    __fpga_st8(t + 4, 0) # L:TK_PRIORITY
    __fpga_st8(t + 5, 0) # L:TK_STATUS L:TASK_STATUS_DORMANT
    __fpga_st8(t + 6, 0) # L:TK_REASON L:TASK_REASON_NONE
    __fpga_stv(t + 16, "(sync)") # L:TK_NAME
    __fpga_task_init_context(t, pr)
    task_obj = __fpga_data_object_alloc(__fpga_addr(Task), t, 2) # L:DATA_TYPE_TASK
    __fpga_stv(t + 40, __fpga_obj(task_obj)) # L:TK_SELF
    __fpga_st8(t + 5, 2) # L:TK_STATUS L:TASK_STATUS_READY
    __fpga_task_q_insert(t)
    __fpga_st8(t + 5, 3) # L:TK_STATUS L:TASK_STATUS_RUNNING
    prev_c = __fpga_image(0) # L:IMG_c
    prev_ci = __fpga_ld32(prev_c + 12) # L:CTX_CI
    prev_cci = __fpga_ld8(prev_ci + 1) # L:CI_CCI
    saved_switching = __fpga_image(1103) # L:IMG_task_switching
    saved_as_result = __fpga_image(1118) # L:IMG_task_exception_as_result
    __fpga_st32(t + 72 + 0, prev_c) # L:TK_C L:CTX_PREV
    __fpga_st32(0 * 4, t + 72) # L:IMG_c L:WORD L:TK_C
    __fpga_st32(1103 * 4, 0) # L:IMG_task_switching L:WORD 前の切り替えの頼みは scheduler の物なので、走らせる間はよけておく
    __fpga_st32(1118 * 4, 1) # L:IMG_task_exception_as_result L:WORD
    until __fpga_ld32(t + 72 + 28) == 5 # L:TK_C L:CTX_STATUS L:TASK_STOPPED
      ci = __fpga_ld32(__fpga_image(0) + 12) # L:IMG_c L:CTX_CI
      __fpga_stv(t + 56, __fpga_vm_exec(__fpga_ld32(ci + 8), __fpga_ld32(ci + 20))) # L:TK_RESULT L:CI_PROC L:CI_PC
      break if __fpga_ld32(t + 72 + 28) == 5 # L:TK_C L:CTX_STATUS L:TASK_STOPPED
      if __fpga_ld8(t + 5) == 3 # L:TK_STATUS L:TASK_STATUS_RUNNING
        __fpga_st32(1103 * 4, 0) # L:IMG_task_switching L:WORD
        next
      end
      __fpga_st32(3 * 4, __fpga_addr(__fpga_exc_new_str(RuntimeError, "Cannot suspend the current task during synchronous execution"))) # L:IMG_exc L:WORD
      __fpga_st32(t + 72 + 28, 5) # L:TK_C L:CTX_STATUS L:TASK_STOPPED
    end
    __fpga_st32(1118 * 4, saved_as_result) # L:IMG_task_exception_as_result L:WORD
    __fpga_st32(t + 72 + 0, 0) # L:TK_C L:CTX_PREV
    exc = __fpga_ld32(3 * 4) # L:IMG_exc L:WORD
    if exc > 0
      __fpga_stv(t + 56, __fpga_obj(exc)) # L:TK_RESULT
      __fpga_st32(3 * 4, 0) # L:IMG_exc L:WORD
    end
    result = __fpga_ldv(t + 56) # L:TK_RESULT
    __fpga_gc_protect_value(result)
    __fpga_task_q_delete(t)
    __fpga_st32(task_obj + 8, 0) # L:D_TYPE DATA_TYPE(task_obj) = NULL (GC が t を返さない)
    __fpga_task_release_context(t + 72) # L:TK_C
    __fpga_free(t)
    __fpga_st32(0 * 4, prev_c) # L:IMG_c L:WORD
    __fpga_st32(prev_c + 12, prev_ci) # L:CTX_CI
    __fpga_st8(prev_ci + 1, prev_cci) # L:CI_CCI
    __fpga_st32(1116 * 4, lock) # L:IMG_task_scheduler_lock L:WORD
    __fpga_st32(1103 * 4, saved_switching) # L:IMG_task_switching L:WORD
    __fpga_gc_arena_restore(ai)
    __fpga_gc_protect_value(result)
    result
  end

# task の stack を指している env を閉じる (task の stack が無くなる前に)。各フレームの svar の入れ物を持たせる (resolve は TRUE)
# C: src/vm.c mrb_env_detach_all
def __fpga_env_detach_all(c)
  base = __fpga_ld32(c + 16) # L:CTX_CIBASE
  ci = __fpga_ld32(c + 12) # L:CTX_CI
  return nil if base == 0 || ci == 0
  gc_was = __fpga_image(1061) # L:IMG_gc_disabled
  __fpga_st32(1061 * 4, 1) # L:IMG_gc_disabled L:WORD
  while ci >= base
    e = __fpga_ci_env(ci)
    if e > 0 && __fpga_object_dead_p(e) == false && __fpga_ld32(e + 12) > 0 # L:E_CXT MRB_ENV_ONSTACK_P
      sv = 0
      unless ci == base
        sv = __fpga_ci_svar(c, ci)
        if sv == 0
          sv = __fpga_svar_frame_container(c, ci)
          sv = 0 if sv > 0 && __fpga_tt(sv) == 20 && __fpga_object_dead_p(sv) # L:TT_ENV
        end
      end
      __fpga_env_detach(e, sv, true)
    end
    ci -= 64 # L:CI_SIZE
  end
  __fpga_st32(1061 * 4, gc_was) # L:IMG_gc_disabled L:WORD
  nil
end

  # mrb_task_type の dfree。main の task は GC の登録を外さない (mrb_close の中)
  # C: mrbgems/mruby-task/src/task.c mrb_task_free
  def __fpga_task_free(t)
    return nil if t == 0
    __fpga_gc_unregister(__fpga_ldv(t + 40)) unless t == __fpga_image(1104) # L:TK_SELF L:IMG_task_main_task
    __fpga_task_release_fiber(t + 72) # L:TK_C
    __fpga_free(__fpga_ld32(t + 72 + 4)) # L:TK_C L:CTX_STBASE
    __fpga_free(__fpga_ld32(t + 72 + 16)) # L:TK_C L:CTX_CIBASE
    __fpga_free(__fpga_ld32(t + 72 + 24)) # L:TK_C L:CTX_SVARS
    __fpga_free(t)
    nil
  end
end

# Task::Queue (task_queue.c)。mrb_task_queue は closed の 1 バイト (mrb_task_queue_type は DATA_TYPE_TASK_QUEUE、D108)。
# 物は iv の __items__ の配列。pop ほかは像の mrblib (mruby-task の mrblib/queue.rb)
class Task::Queue
  # C: mrbgems/mruby-task/src/task_queue.c queue_initialize
  def initialize
    q = __fpga_malloc(1) # sizeof(mrb_task_queue)
    __fpga_st8(q, 0) # q->closed = 0
    __fpga_data_init(self, q, 3) # L:DATA_TYPE_TASK_QUEUE
    __fpga_iv_set(self, __fpga_addr(:__items__), __fpga_obj(__fpga_ary_new_capa(0)))
    self
  end

  # C: mrbgems/mruby-task/src/task_queue.c queue_push
  def __push(obj)
    r = __fpga_task_queue_push(self, obj)
    __fpga_raise(__fpga_obj(__fpga_image(1120)), "queue closed") if r == 1 # L:IMG_task_queue_error_class MRB_TASK_QUEUE_PUSH_CLOSED
    __fpga_raise(ArgumentError, "invalid queue") if r == 2 # MRB_TASK_QUEUE_PUSH_INVALID
    self
  end

  # C: mrbgems/mruby-task/src/task_queue.c queue_deadline
  def __deadline(timeout_ms)
    timeout_ms = __fpga_as_int(timeout_ms) # mrb_get_args の "i"
    __fpga_raise(ArgumentError, "timeout_ms must be non-negative") if timeout_ms < 0
    ticks = (timeout_ms + 4 - 1) / 4 # L:TASK_TICK_UNIT L:TASK_TICK_UNIT
    __fpga_raise(RangeError, "timeout_ms is too large") if 2147483647 < ticks # INT32_MAX
    __fpga_task_normalize_wakeup(__fpga_uint32(__fpga_image(1101) + ticks)) # L:IMG_task_tick
  end

  # 物があれば返す。閉じていれば nil。待つなら task を WAITING (REASON_QUEUE) にして WAIT_RETRY を返す (mrblib の pop が回し直す)
  # C: mrbgems/mruby-task/src/task_queue.c queue_pop_try
  def __pop_try(non_block = false, deadline_value = nil)
    non_block = __fpga_tag(non_block) > 1 # L:TAG_FALSE mrb_get_args の "b" (mrb_test)
    q = __fpga_data_get_ptr(self, 3) # L:DATA_TYPE_TASK_QUEUE
    __fpga_raise(ArgumentError, "invalid queue") if q == 0
    items = __fpga_task_queue_items(self)
    if __fpga_alen(items) > 0
      item = __fpga_aref(items, 0)
      __fpga_gc_protect_value(item)
      __fpga_ary_shift(items)
      __fpga_st32(__fpga_addr(items) + 8, 0) if __fpga_alen(items) == 0 # L:A_LEN mrb_ary_clear
      return item
    end
    return nil if __fpga_ld8(q) > 0 # q->closed
    __fpga_raise(__fpga_obj(__fpga_image(1120)), "queue empty") if non_block # L:IMG_task_queue_error_class
    has_deadline = (__fpga_tag(deadline_value) == 0) == false # L:TAG_NIL
    deadline = 0
    if has_deadline
      deadline = __fpga_uint32(deadline_value)
      return __fpga_obj(__fpga_image(1122)) if __fpga_int32(deadline - __fpga_image(1101)) <= 0 # L:IMG_task_queue_wait_timeout L:IMG_task_tick
    end
    __fpga_raise(RuntimeError, "blocking pop can only be called from within a task") if __fpga_image(0) == __fpga_image(1) # L:IMG_c L:IMG_root_c
    __fpga_task_check_scheduler_lock
    __fpga_raise(RuntimeError, "blocking pop cannot be called from within a C function boundary") if __fpga_task_across_c_boundary
    current = __fpga_task_running
    __fpga_task_raise_at_wait(current)
    __fpga_task_q_delete(current)
    __fpga_st8(current + 5, 4) # L:TK_STATUS L:TASK_STATUS_WAITING
    __fpga_st8(current + 6, 8) # L:TK_REASON L:TASK_REASON_QUEUE
    __fpga_st32(current + 32, q) # L:TK_QUEUE_TARGET
    __fpga_st32(current + 36, has_deadline ? deadline : 4294967295) # L:TK_QUEUE_WAKEUP
    w = __fpga_image(1102) # L:IMG_task_wakeup_tick
    __fpga_st32(1102 * 4, deadline) if has_deadline && (w == 4294967295 || __fpga_int32(deadline - w) < 0) # L:IMG_task_wakeup_tick L:WORD
    __fpga_task_q_insert(current)
    __fpga_st32(1103 * 4, 1) # L:IMG_task_switching L:WORD
    __fpga_obj(__fpga_image(1121)) # L:IMG_task_queue_wait_retry
  end

  # C: mrbgems/mruby-task/src/task_queue.c queue_size
  def size
    __fpga_alen(__fpga_task_queue_items(self))
  end
  alias length size # task_queue.c は size と length に同じ関数 queue_size を置く

  # C: mrbgems/mruby-task/src/task_queue.c queue_empty_p
  def empty?
    __fpga_alen(__fpga_task_queue_items(self)) == 0
  end

  # C: mrbgems/mruby-task/src/task_queue.c queue_clear
  def clear
    items = __fpga_task_queue_items(self)
    __fpga_check_frozen(__fpga_addr(items)) # mrb_ary_clear の ary_modify
    __fpga_st32(__fpga_addr(items) + 8, 0) # L:A_LEN mrb_ary_clear
    self
  end

  # C: mrbgems/mruby-task/src/task_queue.c queue_close
  def close
    q = __fpga_data_get_ptr(self, 3) # L:DATA_TYPE_TASK_QUEUE
    __fpga_raise(ArgumentError, "invalid queue") if q == 0
    if __fpga_ld8(q) == 0
      __fpga_st8(q, 1) # q->closed = 1
      __fpga_task_queue_wake_all_waiters(q)
    end
    self
  end

  # C: mrbgems/mruby-task/src/task_queue.c queue_closed_p
  def closed?
    q = __fpga_data_get_ptr(self, 3) # L:DATA_TYPE_TASK_QUEUE
    __fpga_raise(ArgumentError, "invalid queue") if q == 0
    __fpga_ld8(q) > 0
  end

  # C: mrbgems/mruby-task/src/task_queue.c queue_num_waiting
  def num_waiting
    q = __fpga_data_get_ptr(self, 3) # L:DATA_TYPE_TASK_QUEUE
    __fpga_raise(ArgumentError, "invalid queue") if q == 0
    count = 0
    curr = __fpga_image(1099) # L:IMG_task_q_waiting
    while curr > 0
      count += 1 if __fpga_ld8(curr + 6) == 8 && __fpga_ld32(curr + 32) == q # L:TK_REASON L:TASK_REASON_QUEUE L:TK_QUEUE_TARGET
      curr = __fpga_ld32(curr + 0) # L:TK_NEXT
    end
    count
  end
end

class Task
  # 走っている task の raise の来る所 (root の context では nil)
  # C: mrbgems/mruby-task/src/task.c mrb_task_s_raise_mode
  def self.__raise_mode
    t = __fpga_task_running
    t > 0 ? __fpga_ld8(t + 8) : nil # L:TK_RAISE_MODE
  end

  # C: mrbgems/mruby-task/src/task.c mrb_task_s_set_raise_mode
  def self.__raise_mode=(mode)
    mode = __fpga_as_int(mode) # mrb_get_args の "i"
    __fpga_raisef(ArgumentError, "invalid raise mode %i", [mode]) if mode < 0 || 2 < mode # L:TASK_RAISE_NEVER MRB_TASK_RAISE_IMMEDIATE
    t = __fpga_task_running
    __fpga_task_set_raise_mode(t, mode) if t > 0
    mode
  end

  # task が止まった所で例外を上げる。待っている (sleep、join、queue) か SUSPENDED の task は READY にして受けさせる
  # C: mrbgems/mruby-task/src/task.c mrb_task_raise
  def raise(exc = __fpga_undef, mesg = __fpga_undef)
    t = __fpga_task_get_ptr(self)
    if __fpga_tag(exc) == 6 # L:TAG_UNDEF mrb_get_args の数が 0
      exc = RuntimeError
      mesg = "unhandled exception"
    end
    mesg = nil if __fpga_tag(mesg) == 6 # L:TAG_UNDEF
    exc = __fpga_make_exception(exc, mesg)
    t = __fpga_task_get_ptr(self) # #initialize が task を close したかもしれない
    return nil if __fpga_ld8(t + 5) == 0 # L:TK_STATUS L:TASK_STATUS_DORMANT
    if t == __fpga_task_running
      __fpga_exc_raise(exc) if __fpga_ld8(t + 8) == 0 # L:TK_RAISE_MODE MRB_TASK_RAISE_IMMEDIATE
      __fpga_st32(t + 112, __fpga_addr(exc)) # L:TK_RAISE
      return self
    end
    __fpga_task_check_scheduler_lock
    __fpga_st32(t + 112, __fpga_addr(exc)) # L:TK_RAISE
    s = __fpga_ld8(t + 5) # L:TK_STATUS
    if (s == 4 || s == 8) && (__fpga_ld8(t + 8) == 2) == false # L:TASK_STATUS_WAITING L:TASK_STATUS_SUSPENDED L:TK_RAISE_MODE L:TASK_RAISE_NEVER
      __fpga_st8(t + 9, 1) # L:TK_RAISE_WOKEN
      if __fpga_ld8(t + 6) == 8 # L:TK_REASON L:TASK_REASON_QUEUE
        __fpga_st32(t + 32, 0) # L:TK_QUEUE_TARGET
        __fpga_st32(t + 36, 4294967295) # L:TK_QUEUE_WAKEUP
      end
      __fpga_st8(t + 6, 0) # L:TK_REASON L:TASK_REASON_NONE
      __fpga_task_change_state(t, 2) # L:TASK_STATUS_READY
    end
    self
  end
end

class Object
  # C: include/mruby/data.h mrb_data_init
  def __fpga_data_init(v, ptr, type)
    __fpga_st32(__fpga_addr(v) + 12, ptr) # L:D_DATA
    __fpga_st32(__fpga_addr(v) + 8, type) # L:D_TYPE
  end

  # C: mrbgems/mruby-task/src/task.c mrb_task_set_raise_mode
  def __fpga_task_set_raise_mode(t, mode)
    old = __fpga_ld8(t + 8) # L:TK_RAISE_MODE
    __fpga_st8(t + 8, mode) # L:TK_RAISE_MODE
    __fpga_st32(1103 * 4, 1) if __fpga_ld32(t + 112) > 0 && mode == 0 # L:IMG_task_switching L:WORD L:TK_RAISE MRB_TASK_RAISE_IMMEDIATE
    old
  end

  # C: mrbgems/mruby-task/src/task_queue.c queue_items
  def __fpga_task_queue_items(q)
    items = __fpga_iv_get(q, __fpga_addr(:__items__))
    __fpga_raise(ArgumentError, "uninitialized queue") unless __fpga_tag(items) == 7 && __fpga_tt(__fpga_addr(items)) == 17 # L:TAG_OBJ L:TT_ARRAY
    items
  end

  # 0 OK、1 閉じている、2 Task::Queue でない (mrb_task_queue_push_result)
  # C: mrbgems/mruby-task/src/task_queue.c mrb_task_queue_push
  def __fpga_task_queue_push(queue, obj)
    q = __fpga_data_check_get_ptr(queue, 3) # L:DATA_TYPE_TASK_QUEUE
    return 2 if q == 0 # MRB_TASK_QUEUE_PUSH_INVALID
    return 1 if __fpga_ld8(q) > 0 # MRB_TASK_QUEUE_PUSH_CLOSED
    items = __fpga_iv_get(queue, __fpga_addr(:__items__))
    return 2 unless __fpga_tag(items) == 7 && __fpga_tt(__fpga_addr(items)) == 17 # L:TAG_OBJ L:TT_ARRAY
    items.__fpga_push1(obj)
    __fpga_task_queue_wake_one_waiter(q)
    0
  end

  # C: mrbgems/mruby-task/src/task_queue.c queue_wake_one_waiter
  def __fpga_task_queue_wake_one_waiter(q)
    curr = __fpga_image(1099) # L:IMG_task_q_waiting
    while curr > 0
      nxt = __fpga_ld32(curr + 0) # L:TK_NEXT
      if __fpga_ld8(curr + 6) == 8 && __fpga_ld32(curr + 32) == q # L:TK_REASON L:TASK_REASON_QUEUE L:TK_QUEUE_TARGET
        __fpga_task_queue_wake(curr)
        __fpga_st32(1103 * 4, 1) # L:IMG_task_switching L:WORD
        return nil
      end
      curr = nxt
    end
    nil
  end

  # C: mrbgems/mruby-task/src/task_queue.c queue_wake_all_waiters
  def __fpga_task_queue_wake_all_waiters(q)
    woke_any = false
    curr = __fpga_image(1099) # L:IMG_task_q_waiting
    while curr > 0
      nxt = __fpga_ld32(curr + 0) # L:TK_NEXT
      if __fpga_ld8(curr + 6) == 8 && __fpga_ld32(curr + 32) == q # L:TK_REASON L:TASK_REASON_QUEUE L:TK_QUEUE_TARGET
        __fpga_task_queue_wake(curr)
        woke_any = true
      end
      curr = nxt
    end
    __fpga_st32(1103 * 4, 1) if woke_any # L:IMG_task_switching L:WORD
    nil
  end

  # queue を待つ task を READY に (queue_wake_one_waiter と queue_wake_all_waiters の中の同じ所)
  # C: mrbgems/mruby-task/src/task_queue.c queue_wake_one_waiter
  def __fpga_task_queue_wake(curr)
    __fpga_task_q_delete(curr)
    __fpga_st8(curr + 5, 2) # L:TK_STATUS L:TASK_STATUS_READY
    __fpga_st8(curr + 6, 0) # L:TK_REASON L:TASK_REASON_NONE
    __fpga_st32(curr + 32, 0) # L:TK_QUEUE_TARGET
    __fpga_st32(curr + 36, 4294967295) # L:TK_QUEUE_WAKEUP
    __fpga_task_q_insert(curr)
  end

  # Task::Error を GC から守り、WAIT_RETRY と WAIT_TIMEOUT の印の物を作って Task::Queue の定数に置く
  # C: mrbgems/mruby-task/src/task_queue.c mrb_init_task_queue
  def __fpga_init_task_queue
    err = Task::Error
    __fpga_st32(1120 * 4, __fpga_addr(err)) # L:IMG_task_queue_error_class L:WORD
    __fpga_gc_register(err)
    retry_ = __fpga_obj(__fpga_slot(__fpga_image(5), 8)) # L:IMG_object_class L:TT_OBJECT mrb_obj_new
    __fpga_st32(1121 * 4, __fpga_addr(retry_)) # L:IMG_task_queue_wait_retry L:WORD
    timeout = __fpga_obj(__fpga_slot(__fpga_image(5), 8)) # L:IMG_object_class L:TT_OBJECT mrb_obj_new
    __fpga_st32(1122 * 4, __fpga_addr(timeout)) # L:IMG_task_queue_wait_timeout L:WORD
    __fpga_gc_register(retry_)
    __fpga_gc_register(timeout)
    __fpga_obj_iv_set(__fpga_addr(Task::Queue), __fpga_addr(:WAIT_RETRY), retry_) # mrb_define_const_id
    __fpga_obj_iv_set(__fpga_addr(Task::Queue), __fpga_addr(:WAIT_TIMEOUT), timeout) # mrb_define_const_id
  end
end

# GC.scheduler_driven と GC.debt_limit (mruby-task の src/gc.c)。駆動の本体は core の gc.c (mrb_gc_scheduler_driven ほか)
module GC
  # C: mrbgems/mruby-task/src/gc.c gc_scheduler_driven_get
  def self.scheduler_driven
    __fpga_image(1066) > 0 # L:IMG_gc_sched_driven
  end

  # C: mrbgems/mruby-task/src/gc.c gc_scheduler_driven_set
  def self.scheduler_driven=(v)
    flag = __fpga_tag(v) > 1 # L:TAG_FALSE mrb_get_args の "b"
    __fpga_gc_scheduler_driven(flag)
    flag
  end

  # C: mrbgems/mruby-task/src/gc.c gc_debt_limit_get
  def self.debt_limit
    __fpga_s64(__fpga_image(1070), __fpga_image(1071)) # L:IMG_gc_debt_limit L:IMG_gc_debt_limit_lo
  end

  # C: mrbgems/mruby-task/src/gc.c gc_debt_limit_set
  def self.debt_limit=(v)
    limit = __fpga_as_int(v) # mrb_get_args の "i"
    __fpga_raise(ArgumentError, "debt_limit must be non-negative") if limit < 0
    __fpga_st32(1070 * 4, __fpga_shr(limit, 32)) # L:IMG_gc_debt_limit L:WORD
    __fpga_st32(1071 * 4, limit) # L:IMG_gc_debt_limit_lo L:WORD
    limit
  end
end

class Object
  # GC の駆動を task の scheduler に渡す (確保の道の step を止める) か、確保の道に戻す
  # C: src/gc.c mrb_gc_scheduler_driven
  def __fpga_gc_scheduler_driven(enable)
    if enable
      if __fpga_image(1061) > 0 || __fpga_image(1060) > 0 # L:IMG_gc_disabled L:IMG_gc_iterating
        __fpga_raise(RuntimeError, "scheduler-driven GC enabled when GC disabled")
      end
      __fpga_change_gen_gc_mode(false) if __fpga_image(1062) > 0 # L:IMG_gc_generational is_generational
      __fpga_st32(1065 * 4, 0) # L:IMG_gc_auto_step L:WORD
      __fpga_st32(1066 * 4, 1) # L:IMG_gc_sched_driven L:WORD
    else
      __fpga_st32(1066 * 4, 0) # L:IMG_gc_sched_driven L:WORD
      __fpga_st32(1065 * 4, 1) # L:IMG_gc_auto_step L:WORD
    end
    nil
  end

  # scheduler の idle で GC の 1 step をするか: 周の途中、debt が尽きた、malloc の増え
  # C: src/gc.c mrb_gc_scheduler_pending
  def __fpga_gc_scheduler_pending
    return false if __fpga_image(1066) == 0 || __fpga_image(1061) > 0 || __fpga_image(1060) > 0 # L:IMG_gc_sched_driven L:IMG_gc_disabled L:IMG_gc_iterating
    return true if __fpga_image(1056) > 0 # L:IMG_gc_state L:MRB_GC_STATE_ROOT
    return true if __fpga_gc_debt >= 0
    return true if __fpga_image(1068) > 0 # L:IMG_gc_malloc_increase
    false
  end

  # auto_step を見ない incremental の 1 step (MRB_GC_PROFILE は無い、D132)
  # C: src/gc.c mrb_gc_step (D132)
  def __fpga_gc_step
    return 0 if __fpga_image(1061) > 0 || __fpga_image(1060) > 0 # L:IMG_gc_disabled L:IMG_gc_iterating
    __fpga_incremental_gc_run
  end
end
