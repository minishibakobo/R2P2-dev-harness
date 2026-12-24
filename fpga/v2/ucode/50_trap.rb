# 罠と、その続き。env とブロック

# 回路が持たない命令、回路の道に合わない時: 罠 __fpga_op_<名前>(a, b, c)
label :op_missing
u dst: :fcall, jmp: :op_trap
label :op_missing_restore                                # 終えたら arena を戻す命令 (R2)
u dst: :fcall, imm: 1
label :op_trap
u dst: :t1, call: :trap_window
u a: :w, imm: 16, b: :opa, val: %i[wrt alu int]
u a: :w, imm: 32, b: :opb, val: %i[wrt alu int]
u a: :w, imm: 48, b: :opc, val: %i[wrt alu int]
u dst: :n, imm: 3
u dst: :link
u dst: :cont2
u dst: :ret_pc, a: :pcn
u dst: :t4, **k(L::CONT_ADVANCE << 32)
u dst: :t0, a: :opnum, jmp: :trap_go
# 終えたら次の命令へ進む罠 (続きは CONT_ADVANCE)
label :trap_advance
u dst: :fcall
u dst: :link
u dst: :cont2
u dst: :ret_pc, a: :pcn
u dst: :t4, **k(L::CONT_ADVANCE << 32), jmp: :trap_go
# 罠を呼ぶ (trap_call)。来る時: w 窓 (引数は置いてある)、n、t0 罠の番号、t4 続きの種類 << 32、fcall は続きの CI_CFCALL、link と cont2 は続きの語 {CI_CA, CI_CN} と {CI_CSYM, CI_CRET}、ret_pc
label :trap_go
u dst: :resumed
u op: :shl, dst: :t1, a: :t0, imm: 3
u dst: :t1, a: :t1, b: :traps
u mem: :ld32, a: :t1
u dst: :t7, a: :mem, jmp: %i[z trap_none]
u mem: :ld32, a: :t1, imm: 4
u dst: :sym, a: :mem
u op: :shl, dst: :t1, a: :n, imm: 4
u dst: :t1, a: :t1, b: :w
u a: :t1, imm: 16, val: %i[wrt alu nil]
u mem: :ld32, **img(:top_self)
u a: :w, b: :mem, val: %i[wrt alu obj]
u mem: :ld32, a: :t7, imm: L::P_TCLASS
u dst: :found, a: :mem
u mem: :ld32, a: :t7, imm: L::P_BODY
u dst: :t6, a: :mem
u dst: :dst
u dst: :t0
u dst: :t5
u op: :or, dst: :t4, a: :t4, **k(L::CINFO_DIRECT << 48)
u call: :push
u mem: :st32, a: :ci, imm: L::CI_CFCALL, b: :fcall
u mem: :st64, a: :ci, imm: L::CI_CA, b: :link
u mem: :st64, a: :ci, imm: L::CI_CSYM, b: :cont2
u a: :iseq, unit: :setpc
u done: true
label :trap_none
u unit: :err, jmp: :trap_none

# 罠の窓: w = R[max(nregs + 1, t1)]
label :trap_window
u mem: :ld16, a: :irep, imm: L::I_NREGS
u dst: :t2, a: :mem, imm: 1
u op: :sub, a: :t2, b: :t1, jmp: %i[ltu trap_above]
u dst: :t1, a: :t2
label :trap_above
u op: :shl, dst: :t1, a: :t1, imm: 4
u dst: :w, a: :base, b: :t1, ret: true

# RETURN 系の罠 __fpga_op_return(値)
label :return_trap
u dst: :t1, call: :trap_window
u a: :w, imm: 16, val: %i[wrx alu]
u dst: :n, imm: 1
u dst: :t0, imm: trap_no(:__fpga_op_return), jmp: :trap_advance

# --- 戻った罠の続き (resume_trap)。t4 種類、t5 CI_AI、t6 見出し、ci は戻った先 (終わった ci は ci + 64)
label :ret_cont
u a: :t4, imm: -L::CONT_ADVANCE, jmp: %i[z cont_advance]
u a: :t4, imm: -L::CONT_VALUE, jmp: %i[z cont_value]
u a: :t4, imm: -L::CONT_ENTER, jmp: %i[z cont_enter]
u a: :t4, imm: -L::CONT_RUN, jmp: %i[z cont_run]
u a: :t4, imm: -L::CONT_BLKSEND, jmp: %i[z cont_send]
u a: :t4, imm: -L::CONT_KWSEND, jmp: %i[z cont_send]
label :cont_other
u unit: :err, jmp: :cont_other
label :cont_run                                          # __fpga_run の戻り: 値は普通に。切り替えは見ない
u dst: :t7, jmp: :ret_value
label :cont_advance
u mem: :ld32, a: :ci, imm: L::CI_SIZE + L::CI_CFCALL
u a: :mem, jmp: %i[z cont_next]
u jmp: %i[fw cont_next]
u mem: :st32, **img_store(:gc_arena_idx, :ai)
label :cont_next
u dst: :t7, jmp: :ret_next
label :cont_value
u mem: :ld32, a: :ci, imm: L::CI_SIZE + L::CI_CA
u op: :shl, dst: :t0, a: :mem, imm: 4
u a: :t0, b: :base, val: %i[wrx alu], jmp: :ret_next
label :cont_enter                                        # 伸ばした後: 引数の後ろを nil にして、フレームを頭から
u mem: :ld32, a: :ci, imm: L::CI_SIZE + L::CI_CA
u dst: :t0, a: :mem
u a: :iseq, unit: :setpc
u mem: :ld16, a: :irep, imm: L::I_NREGS
u op: :sub, dst: :t1, a: :mem, b: :t0, jmp: %i[z cont_enter_go]
u a: :t1, jmp: %i[neg cont_enter_go]
u op: :shl, dst: :t0, a: :t0, imm: 4
u dst: :t0, a: :t0, b: :base
label :cont_enter_nil
u a: :t0, val: %i[wrt alu nil]
u dst: :t0, a: :t0, imm: L::VALUE
u dst: :t1, a: :t1, imm: -1, jmp: %i[nz cont_enter_nil]
label :cont_enter_go
u jmp: %i[nfw jumped]
u done: true

# 活性化の終わり (R4): arena を保存した所へ戻し、protect の印があれば返す値を積む
label :ret_saved
u op: :bfx, dst: :t0, a: :t5, imm: 31 << 6
u dst: :t0, a: :t0, imm: -1
u op: :bfx, a: :t5, imm: 1 << 6 | 31, jmp: %i[z saved_store]
u jmp: %i[xnobj saved_store]
u mem: :ld32, a: :xp, imm: L::H_FLAGS
u op: :bfx, dst: :t1, a: :mem, imm: 3 << 6 | L::H_COLOR_SHIFT
u a: :t1, imm: -7, jmp: %i[z saved_store]                # RED は積まない
u op: :shl, dst: :t1, a: :t0, imm: 2
u mem: :ld32, **img(:gc_arena)
u dst: :t1, a: :t1, b: :mem
u mem: :st32, a: :t1, b: :xp
u dst: :t0, a: :t0, imm: 1
label :saved_store
u mem: :st32, **img_store(:gc_arena_idx, :t0)
u op: :bfx, dst: :t1, a: :t6, imm: 8 << 6 | 16           # cci
u a: :t1, imm: -L::CINFO_SKIP, jmp: %i[nz ret_next]
u call: :activation
u jmp: :ret_next

# ai = activation_ai(ci): ci から下で一番近い SKIP のフレームの CI_AI、無ければ cibase の CI_AI
label :activation
u mem: :ld32, a: :ctx, imm: L::CTX_CIBASE
u dst: :t1, a: :mem
u dst: :t0, a: :ci
label :activation_look
u op: :sub, a: :t0, b: :t1, jmp: %i[ltu activation_base]
u mem: :ld8, a: :t0, imm: L::CI_CCI
u a: :mem, imm: -L::CINFO_SKIP, jmp: %i[z activation_at]
u dst: :t0, a: :t0, imm: -L::CI_SIZE, jmp: :activation_look
label :activation_base
u dst: :t0, a: :t1
u mem: :ld32, a: :t0, imm: L::CI_AI
u dst: :ai, a: :mem, ret: :z
label :activation_at
u mem: :ld32, a: :t0, imm: L::CI_AI
u op: :bfx, dst: :ai, a: :mem, imm: 31 << 6
u dst: :ai, a: :ai, imm: -1, ret: true

# ci を降ろす (cipop)。env の中身は無い (あれば firmware が先に閉じている)。t0〜t4 を使う
label :cipop
u mem: :ld32, a: :ci, imm: L::CI_U
u dst: :t0, a: :mem, jmp: %i[z cipop_blk]
u mem: :ld32, a: :t0, imm: L::H_FLAGS
u op: :andi, dst: :t1, a: :mem, imm: 0xFF
u a: :t1, imm: -L::TT[:ENV], jmp: %i[nz cipop_blk]
u mem: :ld32, a: :t0, imm: L::E_CXT
u a: :mem, jmp: %i[z cipop_blk]
u mem: :st32, a: :t0, imm: L::E_STACK
u mem: :st32, a: :t0, imm: L::E_CXT
label :cipop_blk                                         # 渡したブロックが strict でなく、その env が 1 つ下の ci の env なら ORPHAN
u mem: :ld32, a: :ci, imm: L::CI_BLK
u dst: :t0, a: :mem, ret: :z
u mem: :ld32, a: :t0, imm: L::P_FLAGS
u dst: :t1, a: :mem
u op: :bfx, a: :t1, imm: 1 << 6 | 8, ret: :nz
u op: :bfx, a: :t1, imm: 1 << 6 | 10, ret: :z
u mem: :ld32, a: :ci, imm: L::CI_U - L::CI_SIZE
u dst: :t2, a: :mem, ret: :z
u mem: :ld32, a: :t2, imm: L::H_FLAGS
u op: :andi, dst: :t3, a: :mem, imm: 0xFF
u a: :t3, imm: -L::TT[:ENV], ret: :nz
u mem: :ld32, a: :t0, imm: L::P_ENV
u op: :sub, a: :mem, b: :t2, ret: :nz
u op: :ori, dst: :t1, a: :t1, imm: L::PROC_ORPHAN
u mem: :st32, a: :t0, imm: L::P_FLAGS, b: :t1, ret: true

# t0 の ci の env を閉じると確保が要るか (env_to_close?)。答えは t0 (0 なら要らない)。t1〜t4 を使う
label :env_to_close
u mem: :ld32, a: :t0, imm: L::CI_U
u dst: :t1, a: :mem, jmp: %i[z env_no]
u mem: :ld32, a: :t1, imm: L::H_FLAGS
u dst: :t2, a: :mem
u op: :andi, dst: :t3, a: :t2, imm: 0xFF
u a: :t3, imm: -L::TT[:ENV], jmp: %i[nz env_no]
u mem: :ld32, a: :t1, imm: L::E_CXT
u a: :mem, jmp: %i[z env_no]
u op: :bfx, a: :t2, imm: 8 << 6 | L::H_FLAGS_SHIFT, ret: :nz # 中身がある (t0 は 0 でない)
u mem: :ld32, a: :ctx, imm: L::CTX_SVARS
u dst: :t3, a: :mem, jmp: %i[z env_scope]
u mem: :ld32, a: :ctx, imm: L::CTX_CIBASE
u op: :sub, dst: :t4, a: :t0, b: :mem
u op: :shr, dst: :t4, a: :t4, imm: 4
u mem: :ld32, a: :t3, b: :t4
u a: :mem, ret: :nz
label :env_scope                                         # svar_scopeless_frame_p
u mem: :ld32, a: :t0, imm: L::CI_PROC
u dst: :t1, a: :mem, jmp: %i[z env_no]
u op: :sub, a: :t1, b: :heap, jmp: %i[ltu env_no]
u mem: :ld32, a: :t1, imm: L::P_FLAGS
u dst: :t2, a: :mem
u op: :andi, a: :t2, imm: 3, jmp: %i[nz env_no]
u op: :bfx, a: :t2, imm: 2 << 6 | 10, ret: :z            # PROC_ENVSET と PROC_SCOPE のどちらも無い
label :env_no
u dst: :t0, ret: true

# --- env とブロック
# opc 段 (GETUPVAR、SETUPVAR) か t0 段 (uvenv_go) 上の upper の env を t1 に (無ければ 0)
label :uvenv_go
u dst: :t1, a: :proc
label :uvenv_up
u a: :t0, jmp: %i[z uvenv_at]
u mem: :ld32, a: :t1, imm: L::P_UPPER
u dst: :t1, a: :mem, ret: :z
u dst: :t0, a: :t0, imm: -1, jmp: :uvenv_up
label :uvenv_at
u mem: :ld32, a: :t1, imm: L::P_FLAGS
u op: :bfx, a: :mem, imm: 1 << 6 | 10, jmp: %i[z uvenv_none]
u mem: :ld32, a: :t1, imm: L::P_ENV
u dst: :t1, a: :mem, ret: true
label :uvenv_none
u dst: :t1, ret: true

{ GETUPVAR: true, SETUPVAR: false }.each do |name, get|
  label name
  u dst: :t0, a: :opc, call: :uvenv_go
  u a: :t1, jmp: [:z, :"#{name}_none"]
  u mem: :ld32, a: :t1, imm: L::H_FLAGS
  u op: :bfx, dst: :t2, a: :mem, imm: 8 << 6 | L::H_FLAGS_SHIFT
  u op: :sub, a: :opb, b: :t2, jmp: [:geu, :"#{name}_none"]
  u mem: :ld32, a: :t1, imm: L::E_STACK
  if get
    u a: :mem, b: :b16, val: %i[rdx alu]
    u val: %i[wrx a], done: true
    label :"#{name}_none"
    u val: %i[wrt a nil], done: true
  else
    u dst: :t2, a: :mem, b: :b16
    u val: %i[rdx a]
    u a: :t2, val: %i[wrx alu]
    u mem: :ld32, a: :t1, imm: L::H_FLAGS
    u op: :bfx, dst: :t2, a: :mem, imm: 3 << 6 | L::H_COLOR_SHIFT
    u a: :t2, imm: -4, jmp: %i[z setupvar_black]
    label :"#{name}_none"
    u done: true
    label :setupvar_black
    u dst: :t7, a: :t1, call: :barrier_obj
    u done: true
  end
end

# OP_BLKPUSH: b = m1:6 r:1 m2:5 kd:1 lv:4
label :BLKPUSH
u op: :bfx, dst: :t3, a: :opb, imm: 6 << 6 | 11
u op: :bfx, dst: :t1, a: :opb, imm: 1 << 6 | 10
u dst: :t3, a: :t3, b: :t1
u op: :bfx, dst: :t1, a: :opb, imm: 5 << 6 | 5
u dst: :t3, a: :t3, b: :t1
u op: :bfx, dst: :t1, a: :opb, imm: 1 << 6 | 4
u dst: :t3, a: :t3, b: :t1, imm: 1                       # 1 + offset
u op: :shl, dst: :t4, a: :t3, imm: 4
u op: :andi, dst: :t0, a: :opb, imm: 0xF, jmp: %i[nz blkpush_up]
u a: :base, b: :t4, val: %i[rdx alu], jmp: :blkpush_go
label :blkpush_up
u dst: :t0, a: :t0, imm: -1, call: :uvenv_go
u a: :t1, jmp: %i[z op_missing]
u mem: :ld32, a: :t1, imm: L::E_CXT
u a: :mem, jmp: %i[nz blkpush_len]
u mem: :ld32, a: :t1, imm: L::E_MID
u a: :mem, jmp: %i[z op_missing]
label :blkpush_len
u mem: :ld32, a: :t1, imm: L::H_FLAGS
u op: :bfx, dst: :t2, a: :mem, imm: 8 << 6 | L::H_FLAGS_SHIFT
u op: :sub, a: :t3, b: :t2, jmp: %i[geu op_missing]
u mem: :ld32, a: :t1, imm: L::E_STACK
u a: :mem, b: :t4, val: %i[rdx alu]
label :blkpush_go
u jmp: %i[xnil op_missing]
u val: %i[wrx a], done: true

# OP_BLKCALL: R[a] の Proc を R[a+1..a+b] で (push_frame :yield と vm_call_proc を 1 度に)
label :BLKCALL
u val: %i[rdx a]
u jmp: %i[xnobj op_missing]
u mem: :ld32, a: :xp, imm: L::H_FLAGS
u op: :andi, dst: :t0, a: :mem, imm: 0xFF
u a: :t0, imm: -L::TT[:PROC], jmp: %i[nz op_missing]
u dst: :w, a: :base, b: :a16
u dst: :n, a: :opb
u dst: :ret_pc, a: :pcn
u dst: :dst
u dst: :sym
u op: :bfx, dst: :t7, a: :xp, imm: 32 << 6
u mem: :ld32, a: :t7, imm: L::P_TCLASS
u dst: :found, a: :mem
u mem: :ld32, a: :t7, imm: L::P_BODY
u dst: :t6, a: :mem
u dst: :t0
u dst: :t4
u dst: :t5
u dst: :link, imm: 0
u jmp: %i[nfw blkcall_level]
u op: :sub, a: :t6, b: :heap, jmp: %i[ltu blkcall_push]
u call: :activation_word
u op: :bfx, dst: :t5, a: :t5, imm: 31 << 6 | 32          # yield は protect しない
u op: :shl, dst: :t5, a: :t5, imm: 32
u dst: :ai, a: :t2
u dst: :t4, **k(L::CINFO_SKIP << 48), jmp: :blkcall_push
label :blkcall_level
u call: :level_check
u a: :t0, jmp: %i[nz call_deep]
label :blkcall_push
u dst: :t0, call: :proc_env
u call: :push
u dst: :fcall, a: :n, imm: 1                             # 残すレジスタ (nargs = b + 1)
label :block_start                                       # fcall 個より上を nregs まで nil にして、フレームを頭から
u dst: :t1, a: :fcall, call: :check_room
u a: :t0, jmp: %i[nz call_extend]
u a: :iseq, unit: :setpc
u dst: :t0, a: :fcall
u mem: :ld16, a: :irep, imm: L::I_NREGS
u op: :sub, dst: :t1, a: :mem, b: :t0, jmp: %i[z cont_enter_go]
u a: :t1, jmp: %i[neg cont_enter_go]
u op: :shl, dst: :t0, a: :t0, imm: 4
u dst: :t0, a: :t0, b: :base, jmp: :cont_enter_nil

# Proc t7 に env があれば、名前 (sym)、入れ物 (found)、self (窓の先頭) を env から。無ければ入れ物は Proc の target_class
label :proc_env
u mem: :ld32, a: :t7, imm: L::P_FLAGS
u op: :bfx, a: :mem, imm: 1 << 6 | 10, jmp: %i[z proc_noenv]
u mem: :ld32, a: :t7, imm: L::P_ENV
u dst: :t3, a: :mem
u mem: :ld32, a: :t3, imm: L::E_MID
u dst: :sym, a: :mem
u mem: :ld32, a: :t3, imm: L::H_CLASS
u dst: :found, a: :mem
u mem: :ld32, a: :t3, imm: L::E_STACK
u a: :mem, val: %i[rdy alu]
u a: :w, val: %i[wry alu], ret: true
label :proc_noenv
u mem: :ld32, a: :t7, imm: L::P_TCLASS
u dst: :found, a: :mem, ret: true

# OP_CALL (Proc#call の irep の中): 今のフレームを R[0] の Proc のフレームに置き換える (vm_call_proc)
label :CALL
u val: %i[rdx self]
u op: :bfx, dst: :t7, a: :xp, imm: 32 << 6
u mem: :ld32, a: :ci, imm: L::CI_ARGC
u dst: :fcall, a: :mem, imm: 2
u mem: :ld32, a: :ci, imm: L::CI_N
u dst: :t6, a: :mem
u op: :bfx, dst: :t1, a: :t6, imm: 1 << 6 | 28           # CI_KW_BIT
u dst: :fcall, a: :fcall, b: :t1
u mem: :ld32, a: :ci, imm: L::CI_MID
u dst: :sym, a: :mem
u dst: :w, a: :base, call: :proc_env
u mem: :st32, a: :ci, imm: L::CI_MID, b: :sym
u mem: :st32, a: :ci, imm: L::CI_U, b: :found
u mem: :st32, a: :ci, imm: L::CI_PROC, b: :t7
u dst: :proc, a: :t7, call: :load_irep
u jmp: %i[fw block_start]                                # firmware の Proc には印を付けない (yield)
u mem: :ld32, a: :ctx, imm: L::CTX_CIBASE                # 下のフレームが firmware なら SKIP (R1)
u op: :sub, a: :mem, b: :ci, jmp: %i[geu block_start]
u mem: :ld32, a: :ci, imm: L::CI_PROC - L::CI_SIZE
u mem: :ld32, a: :mem, imm: L::P_BODY
u op: :sub, a: :mem, b: :heap, jmp: %i[geu block_start]
u op: :bfx, dst: :t1, a: :t6, imm: 8 << 6 | 16
u a: :t1, imm: -L::CINFO_SKIP, jmp: %i[z block_start]
u dst: :t1, imm: L::CINFO_SKIP
u mem: :st8, a: :ci, imm: L::CI_CCI, b: :t1
u mem: :ld32, a: :ci, imm: L::CI_AI
u dst: :t1, a: :mem, jmp: %i[nz call_saved]
u mem: :ld32, **img(:gc_arena_idx)
u dst: :t1, a: :mem, imm: 1
u mem: :st32, a: :ci, imm: L::CI_AI, b: :t1
label :call_saved
u op: :bfx, dst: :ai, a: :t1, imm: 31 << 6
u dst: :ai, a: :ai, imm: -1, jmp: :block_start

{ RETNIL: :nil, RETTRUE: :true, RETFALSE: :false }.each do |name, tag|
  label name
  u unit: :setx, tag: tag, jmp: :return_op
end
label :RETURN_BLK
u mem: :ld32, a: :proc, imm: L::P_FLAGS
u dst: :t0, a: :mem
u op: :bfx, a: :t0, imm: 1 << 6 | 10, jmp: %i[z RETURN]  # PROC_ENVSET
u op: :bfx, a: :t0, imm: 1 << 6 | 8, jmp: %i[z op_missing] # PROC_STRICT でないブロックは罠
u jmp: :RETURN
