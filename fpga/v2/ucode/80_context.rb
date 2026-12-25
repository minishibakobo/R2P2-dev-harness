# context の切り替え: task と fiber の始まりと終わり、__fpga_vm_exec ほかの primitive、切り替えの所 (task_check)、時刻の割り込み (ref.rb の同じ名前の method)
#
# 離れるフレームの pc は、参照では命令ごとに記憶にあるが、回路はレジスタに持つので、離れる時に書く

SKIP_FRAME = L::CINFO_SKIP << 16

# 番地 reg + at の ci が、罠の続きのフレーム (trap_cont?: 続きがあり、CONT_BOOT と CONT_RUN でない) なら yes へ。t0 を使う
def trap_frame(reg, at, yes)
  no = :"not_trap_#{@code.size}"
  u mem: :ld8, a: reg, imm: at + L::CI_CONT
  u dst: :t0, a: :mem, jmp: [:z, no]
  u op: :and, dst: :t0, a: :t0, imm: 0xFE
  u a: :t0, imm: -L::CONT_BOOT, jmp: [:nz, yes]
  label no
end
# 番地 reg + at の ci が firmware のフレーム (fw_ci?) か。cond は :ltu ならその時、:geu ならそうでない時に to へ
def fw_frame(reg, at, cond, to)
  u mem: :ld32, a: reg, imm: at + L::CI_PROC
  u mem: :ld32, a: :mem, imm: L::P_BODY
  u op: :sub, a: :mem, b: :heap, jmp: [cond, to]
end

# --- context の一番下のフレームが値 x を返した (ret_base)。root なら終わり
label :ret_base
u mem: :ld32, **img(:root_c)
u op: :sub, a: :mem, b: :ctx, jmp: %i[z stop_here]
u call: :activation
u mem: :st32, **img_store(:gc_arena_idx, :ai)
u dst: :w, a: :ctx, call: :is_fiber
u a: :t0, jmp: %i[nz fiber_end]
u dst: :t0, imm: L::TASK_STOPPED
u mem: :st32, a: :ctx, imm: L::CTX_STATUS, b: :t0, jmp: :vm_exec_leave
label :fiber_end
u dst: :t0, imm: L::FIBER_TERMINATED
u mem: :st32, a: :ctx, imm: L::CTX_STATUS, b: :t0
u mem: :ld32, a: :ctx, imm: L::CTX_PREV
u dst: :t7, a: :mem, jmp: %i[nz fiber_prev]
u mem: :ld32, a: :ctx, imm: L::FIBER_CTX_ROOT
u dst: :t7, a: :mem, jmp: :fiber_go
label :fiber_prev
u mem: :st32, a: :ctx, imm: L::CTX_PREV
label :fiber_go
u mem: :st32, **img_store(:c, :t7)
u dst: :t0, imm: L::FIBER_RUNNING
u mem: :st32, a: :t7, imm: L::CTX_STATUS, b: :t0, jmp: :continue_ctx
label :stop_here
u unit: :halt, jmp: :stop_here

# __fpga_vm_exec を呼んだ firmware のフレームへ、値 x で戻る。fiber の中なら resumer を辿って task の context から
label :vm_exec_leave
u dst: :w, a: :ctx
label :leave_up
u call: :is_fiber
u mem: :ld32, a: :w, imm: L::CTX_PREV
u dst: :t7, a: :mem
u a: :t0, jmp: %i[z leave_go]
u a: :t7, jmp: %i[z leave_root]
u dst: :w, a: :t7, jmp: :leave_up
label :leave_root
u mem: :ld32, a: :w, imm: L::FIBER_CTX_ROOT
u dst: :w, a: :mem, jmp: :leave_up
label :leave_go
u a: :t7, jmp: %i[nz continue_ctx]
label :leave_none
u unit: :err, jmp: :leave_none
# context t7 の一番上の ci (SEND で待っている firmware のフレーム) の R[a] に x を置いて、次の命令から
label :continue_ctx
u dst: :ctx, a: :t7, call: :load_top
u unit: :take                                            # 待っている SEND を取り出して、a と次の pc だけ使う
u val: %i[wrx a]
u call: :activation
u done: true

# context ctx と、その一番上のフレームを読み、そのフレームの pc へ
label :load_top
u call: :load_ctx
u mem: :ld32, a: :ctx, imm: L::CTX_CI
u dst: :ci, a: :mem, call: :load_frame
u mem: :ldc32, imm: L::CI_PC
u a: :mem, unit: :setpc, ret: true
# w の context が fiber の物なら t0 は 1 (fiber_ctx?)
label :is_fiber
u mem: :ld32, a: :w, imm: L::CTX_FIB
u dst: :t0, a: :mem, ret: :z
u mem: :ld32, a: :t0, imm: L::H_FLAGS
u op: :bfx, dst: :t0, a: :mem, imm: 1 << 6 | 12          # FIBER_BORROWED
u op: :xor, dst: :t0, a: :t0, imm: 1, ret: true
# 今の arena の位置を ai にし、context の一番下の ci の CI_AI にも
label :ctx_ai
u mem: :ld32, **img(:gc_arena_idx)
u dst: :ai, a: :mem
u dst: :t0, a: :ai, imm: 1
u mem: :st32, a: :cibase, imm: L::CI_AI, b: :t0, ret: true

# __fpga_vm_exec(proc, pc): mrb->c の context の一番上の ci を、proc と pc から
label :__fpga_vm_exec
u dst: :ret_pc, a: :pc0
u mem: :stc32, imm: L::CI_PC, b: :ret_pc
u mem: :st32, **img_store(:exc, :z)
u mem: :ld32, **img(:c)
u dst: :ctx, a: :mem
u mem: :ld32, a: :ctx, imm: L::CTX_CI
u dst: :t0, a: :mem
u mem: :st32, a: :t0, imm: L::CI_PROC, b: :xp
u mem: :st32, a: :t0, imm: L::CI_PC, b: :yp, call: :load_top
u call: :ctx_ai
u mem: :ld32, **img(:task_raise)
u dst: :t5, a: :mem, jmp: %i[nz exec_raise]
u jmp: %i[look jumped]
u done: true
label :exec_raise                                        # Task#raise: 止まった所から上げる
u mem: :st32, **img_store(:task_raise, :z)
u a: :t5, unit: :setx, tag: :obj
label :raise_x                                           # 一番上のフレームの所で x を上げる
u mem: :ldc32, imm: L::CI_PC
u dst: :ret_pc, a: :mem
u dst: :t1, call: :trap_window
u a: :w, imm: 16, val: %i[wrx alu]
u dst: :n, imm: 1
u dst: :t0, imm: trap_no(:__fpga_exc_raise), jmp: :trap_ret_pc

# __fpga_ctx_switch(v, mode): mrb->c の context へ。0 続ける、1 作ったばかりの fiber を頭から、2 そこで v を上げる
label :__fpga_ctx_switch
u dst: :ret_pc, a: :pc0
u mem: :stc32, imm: L::CI_PC, b: :ret_pc
u mem: :ld32, **img(:c)
u dst: :t7, a: :mem
u a: :yp, jmp: %i[z continue_ctx]
u dst: :ctx, a: :t7, call: :load_top
u a: :yp, imm: -1, jmp: %i[nz switch_raise]
u call: :ctx_ai
u done: true
label :switch_raise
u call: :activation
u jmp: :raise_x

# __fpga_ctx_move(stbase, stend, cibase, ciend): 写し終えた stack と ci へ。窓とレジスタの番地は、同じ添字の所に
label :__fpga_ctx_move
u op: :sub, dst: :t7, a: :w, b: :base
u op: :sub, dst: :t6, a: :ci, b: :cibase
u mem: :st32, a: :ctx, imm: L::CTX_STBASE, b: :xp
u mem: :st32, a: :ctx, imm: L::CTX_STEND, b: :yp
u a: :w, imm: 48, val: %i[rdx alu]
u a: :w, imm: 64, val: %i[rdy alu]
u mem: :st32, a: :ctx, imm: L::CTX_CIBASE, b: :xp
u mem: :st32, a: :ctx, imm: L::CTX_CIEND, b: :yp
u dst: :t6, a: :t6, b: :xp
u mem: :st32, a: :ctx, imm: L::CTX_CI, b: :t6
u call: :load_ctx
u dst: :ci, a: :t6, call: :load_frame
u dst: :w, a: :base, b: :t7, jmp: :prim_nil

# --- プログラムの一番外
# __fpga_run(proc, self): 窓は R[nregs]。kind :run のフレーム (続きは CONT_RUN、活性化の印は SKIP で protect しない)
label :__fpga_run
u mem: :st32, **img_store(:exc, :z)
u op: :sub, dst: :t0, a: :w, b: :base
u op: :shr, dst: :t0, a: :t0, imm: 4
u dst: :dst, a: :t0, imm: 1
u dst: :ret_pc, a: :pcn
u op: :bfx, dst: :t7, a: :xp, imm: 32 << 6
u mem: :ld16, a: :irep, imm: L::I_NREGS
u op: :shl, dst: :t1, a: :mem, imm: 4
u dst: :w, a: :base, b: :t1
u a: :w, val: %i[wry alu]
u a: :w, imm: 16, val: %i[wrt alu nil]
u mem: :ld32, a: :t7, imm: L::P_TCLASS
u dst: :found, a: :mem
u mem: :ld32, a: :t7, imm: L::P_BODY
u dst: :t6, a: :mem
u dst: :sym
u dst: :n
u dst: :t0
u mem: :ld32, **img(:gc_arena_idx)
u dst: :ai, a: :mem
u dst: :t5, a: :ai, imm: 1
u dst: :resumed
u dst: :t4, **k(SKIP_FRAME | L::VIS_PRIVATE << 8 | L::CONT_RUN)
u call: :push
u dst: :fcall, imm: 2                                    # 残すレジスタ (self とブロックの枠)
u dst: :t1, imm: 2, call: :check_room
u a: :t0, jmp: %i[nz call_extend]
u done: true

# OP_STOP: __fpga_run のフレームは nil を、task の一番下は mrb->exc か regs[irep->nlocals] を返す。ほかは終わり
label :STOP
u unit: :setx, tag: :nil
u mem: :ldc8, imm: L::CI_CONT
u a: :mem, imm: -L::CONT_RUN, jmp: %i[z stop_ret]
u op: :sub, a: :ci, b: :cibase, jmp: %i[nz stop_here]
u mem: :ld32, **img(:root_c)
u op: :sub, a: :mem, b: :ctx, jmp: %i[z stop_here]
u mem: :ld16, a: :irep, imm: L::I_NLOCALS
u op: :shl, dst: :t0, a: :mem, imm: 4
u a: :base, b: :t0, val: %i[rdx alu]
u mem: :ld32, **img(:exc)
u dst: :t0, a: :mem, jmp: %i[z stop_ret]
u a: :t0, unit: :setx, tag: :obj
label :stop_ret
u mem: :ld32, a: :irep, imm: L::I_CLEN
u a: :mem, jmp: %i[nz stop_trap]
u dst: :t0, a: :ci, call: :env_to_close
u a: :t0, jmp: %i[z ret_pop]
label :stop_trap                                         # 罠 __fpga_op_stop(値)
u dst: :t1, call: :trap_window
u a: :w, imm: 16, val: %i[wrx alu]
u dst: :n, imm: 1
u dst: :t0, imm: trap_no(:__fpga_op_stop), jmp: :trap_advance

# __fpga_exec_irep(self, proc, 引数の配列, ブロック): VM から呼ばれた C の関数のフレームを、proc の irep のフレームに置き換える。
# そうでなければ __fpga_invoke と同じ。link は置き換えるフレーム、found は proc、{t5, t6} はブロック
label :__fpga_exec_irep
u dst: :link, a: :ci
label :exec_down                                         # helper (__fpga_) のフレームは降ろす
u op: :sub, a: :cibase, b: :link, jmp: %i[geu __fpga_invoke]
u mem: :ld64, a: :link, imm: L::CI_N
u dst: :t6, a: :memh
u dst: :sym, a: :meml
u op: :and, a: :t6, imm: 0xFF, jmp: %i[nz __fpga_invoke] # 続きがある (kind が :call でない)
fw_frame(:link, 0, :geu, :__fpga_invoke)
u call: :fpga_name
u a: :t7, jmp: %i[z exec_found]
u dst: :link, a: :link, imm: -L::CI_SIZE, jmp: :exec_down
label :exec_found
u op: :bfx, dst: :t1, a: :t6, imm: 8 << 6 | 16           # cci
u a: :t1, jmp: %i[nz __fpga_invoke]
fw_frame(:link, -L::CI_SIZE, :ltu, :__fpga_invoke)
u op: :bfx, dst: :found, a: :yp, imm: 32 << 6
u dst: :n
u a: :w, imm: 48, val: %i[rdy alu]
u a: :yt, imm: -L::TAG_OBJ, jmp: %i[nz exec_noargs]
u mem: :ld32, a: :yp, imm: L::A_LEN
u dst: :n, a: :mem
u dst: :t2, a: :n                                        # 広げる前に、今の窓の上と余りに入るか (args_check)
u mem: :ld16, a: :irep, imm: L::I_NREGS
u dst: :t1, a: :mem, b: :n
u op: :shl, dst: :t1, a: :t1, imm: 4
u dst: :t1, a: :t1, b: :base
u dst: :t1, a: :t1, **k((4 - 16) * L::VALUE)
u op: :sub, a: :stlim, b: :t1, jmp: %i[ltu window_extend]
u op: :sub, a: :cilim, b: :ci, jmp: %i[ltu window_extend]
u mem: :ld32, a: :yp, imm: L::A_PTR
u dst: :dst, a: :mem
label :exec_noargs
u a: :w, imm: 64, val: %i[rdy alu]
u dst: :t5, a: :yt
u dst: :t6, a: :yp
label :exec_pop
u op: :sub, a: :ci, b: :link, jmp: %i[z exec_at]
u call: :cipop
u dst: :ci, a: :ci, imm: -L::CI_SIZE, jmp: :exec_pop
label :exec_at
u mem: :st32, a: :ctx, imm: L::CTX_CI, b: :ci
u mem: :st32, a: :ci, imm: L::CI_PROC, b: :found
u call: :load_frame
u val: %i[wrx self]
u dst: :t0, a: :base, imm: L::VALUE
u dst: :t4, a: :n, jmp: %i[z exec_blk]
label :exec_copy
u a: :dst, val: %i[rdy alu]
u a: :t0, val: %i[wry alu]
u dst: :dst, a: :dst, imm: L::VALUE
u dst: :t0, a: :t0, imm: L::VALUE
u dst: :t4, a: :t4, imm: -1, jmp: %i[nz exec_copy]
label :exec_blk
u a: :t5, unit: :setx, tag: :int                         # wrg は tag を x の値から取る
u a: :t0, b: :t6, val: %i[wrg alu]
u dst: :t1, a: :n
u op: :sub, a: :n, **k(15), jmp: %i[ltu exec_n]
u dst: :t1, imm: 15
label :exec_n
u mem: :st8, a: :ci, imm: L::CI_N, b: :t1
u mem: :st32, a: :ci, imm: L::CI_ARGC, b: :n
u dst: :t1
u a: :t5, imm: -L::TAG_OBJ, jmp: %i[nz exec_setblk]
u mem: :ld8, a: :t6, imm: L::H_FLAGS + 3
u a: :mem, imm: -L::TT[:PROC], jmp: %i[nz exec_setblk]
u op: :bfx, dst: :t1, a: :t6, imm: 32 << 6
label :exec_setblk
u mem: :st32, a: :ci, imm: L::CI_BLK, b: :t1
u call: :activation
u mem: :st32, **img_store(:gc_arena_idx, :ai)
u dst: :fcall, a: :n, imm: 2, jmp: :block_start

# --- task の切り替えの所 (task_check)。:jumped が印を見つけた時だけ来る。取り出しは次の命令を指している
label :task_maybe
u unit: :take                                            # 次の命令の番地を pc0 に
u mem: :ld32, **img(:root_c)
u op: :sub, a: :mem, b: :ctx, jmp: %i[z task_no]
u dst: :fcall
u mem: :ld32, a: :ctx, imm: L::CTX_STATUS
u a: :mem, imm: -L::TASK_STOPPED, jmp: %i[nz task_switch]
u dst: :fcall, imm: 1, jmp: :across
label :task_switch
u mem: :ld32, **img(:exc)
u a: :mem, jmp: %i[nz task_no]
u mem: :ld32, **img(:gc_iterating)
u a: :mem, jmp: %i[z across]
label :task_no
u a: :pc0, unit: :setpc
u done: true
# C の関数の境を越えるか (across_c_boundary?)。今の context と、fiber なら resumer の context を下へ
label :across
u dst: :w, a: :ctx
u dst: :link, a: :ci
label :across_ctx
u mem: :ld32, a: :w, imm: L::CTX_CIBASE
u dst: :found, a: :mem
u op: :sub, a: :w, b: :ctx, jmp: %i[z across_scan]
label :across_skip                                       # resumer の一番上の firmware のフレーム (Fiber#resume の写し) は数えない
u op: :sub, a: :found, b: :link, jmp: %i[geu across_scan]
fw_frame(:link, 0, :geu, :across_scan)
u dst: :link, a: :link, imm: -L::CI_SIZE, jmp: :across_skip
label :across_scan
u call: :frames_scan
u a: :t0, jmp: %i[nz across_yes]
u call: :is_fiber
u a: :t0, jmp: %i[nz across_up]
u op: :sub, a: :w, b: :ctx, jmp: %i[z across_no]
u mem: :ld32, **img(:root_c)
u op: :sub, a: :mem, b: :w, jmp: %i[z across_yes]
label :across_no                                         # 切り替える: 呼んだ firmware へ nil
u dst: :ret_pc, a: :pc0
u mem: :stc32, imm: L::CI_PC, b: :ret_pc
u unit: :setx, tag: :nil, jmp: :vm_exec_leave
label :across_up
u mem: :ld32, a: :w, imm: L::CTX_PREV
u dst: :w, a: :mem, jmp: %i[z across_yes]
u mem: :ld32, a: :w, imm: L::CTX_CI
u dst: :link, a: :mem, jmp: :across_ctx
label :across_yes
u a: :fcall, jmp: %i[z task_no]
# STOPPED の task が C の関数の中にいる (stopped_inner_return): 一番近い C の関数の活性化の頭のフレームから nil を返す
u dst: :found, a: :cibase
u dst: :link, a: :ci, call: :frames_scan
u a: :t0, jmp: %i[z leave_none]
u op: :sub, a: :ci, b: :link, jmp: %i[ltu leave_none]
u dst: :t5, a: :ci
label :inner_env
u op: :sub, a: :t5, b: :link, jmp: %i[ltu inner_pop]
u dst: :t0, a: :t5, call: :env_to_close
u a: :t0, jmp: %i[nz inner_trap]
u dst: :t5, a: :t5, imm: -L::CI_SIZE, jmp: :inner_env
label :inner_pop
u op: :sub, a: :ci, b: :link, jmp: %i[z inner_at]
u call: :cipop
u dst: :ci, a: :ci, imm: -L::CI_SIZE, jmp: :inner_pop
label :inner_at
u mem: :st32, a: :ctx, imm: L::CTX_CI, b: :ci
u call: :load_frame
u call: :activation
u unit: :setx, tag: :nil, jmp: :ret_pop
label :inner_trap                                        # 罠 __fpga_unwind_close(頭の ci, nil, true)
u dst: :ret_pc, a: :pc0
u dst: :t1, call: :trap_window
u a: :w, imm: 16, b: :link, val: %i[wrt alu int]
u a: :w, imm: 32, val: %i[wrt alu nil]
u a: :w, imm: 48, val: %i[wrt alu true]
u dst: :n, imm: 3
u dst: :t0, imm: trap_no(:__fpga_unwind_close), jmp: :trap_ret_pc

# ci link から下 (一番下の found の手前まで) で、一番近い C の関数の境。t0 が 1 なら、link はその活性化の頭のフレーム。
# t5 は、今見ているフレームが INLINE_DEFS (D184) の物か、t4 は inline_caller の答え
label :frames_scan
u dst: :t5
label :scan_at
u op: :sub, a: :found, b: :link, jmp: %i[geu scan_none]
u dst: :t4
trap_frame(:link, 0, :scan_next)
u dst: :t4, a: :link, imm: -L::CI_SIZE                   # 呼んだ def。間の helper は飛ばす
label :scan_helper
u op: :sub, a: :found, b: :t4, jmp: %i[geu scan_def]
u mem: :ld32, a: :t4, imm: L::CI_MID
u dst: :sym, a: :mem, call: :fpga_name
u a: :t7, jmp: %i[z scan_def]
u dst: :t4, a: :t4, imm: -L::CI_SIZE, jmp: :scan_helper
label :scan_def
fw_frame(:t4, 0, :geu, :scan_nodef)
u mem: :ld32, a: :t4, imm: L::CI_MID
u dst: :t2, a: :mem
u mem: :ld32, **img(:hw_syms)
u dst: :t1, a: :mem, imm: Image::HW_SYMS.index("send") * L::WORD
u dst: :t3, imm: Image::HW_SYMS.size - Image::HW_SYMS.index("send")
label :scan_name
u mem: :ld32, a: :t1
u op: :sub, a: :mem, b: :t2, jmp: %i[z scan_own]
u dst: :t1, a: :t1, imm: L::WORD
u dst: :t3, a: :t3, imm: -1, jmp: %i[nz scan_name]
label :scan_nodef
u dst: :t4
label :scan_own
u a: :t5, jmp: %i[nz scan_cci]
fw_frame(:link, 0, :geu, :scan_cci)
u dst: :link, a: :link, imm: L::CI_SIZE                  # firmware のフレーム: 頭はその 1 つ上
u dst: :t0, imm: 1, ret: true
label :scan_cci
u a: :t4, jmp: %i[nz scan_next]
u mem: :ld8, a: :link, imm: L::CI_CCI
u a: :mem, jmp: %i[z scan_next]
trap_frame(:link, -L::CI_SIZE, :scan_next)               # 罠が呼んだフレームの cci は数えない
u dst: :t0, imm: 1, ret: true
label :scan_next
u dst: :t5, a: :t4, jmp: %i[nz scan_up]
u dst: :link, a: :link, imm: -L::CI_SIZE, jmp: :scan_at
label :scan_up
u dst: :link, a: :t4, jmp: :scan_at
label :scan_none
u dst: :t0, ret: true

# --- 時刻の割り込み (clock): 次の命令を始めずに来る (pc0 はその命令)。戻ったら同じ命令から
label :irq
u dst: :ret_pc, a: :pc0
u dst: :t1, call: :trap_window
u dst: :n
u dst: :t0, imm: trap_no(:__fpga_task_irq), jmp: :trap_ret_pc
