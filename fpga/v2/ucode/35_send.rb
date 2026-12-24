# SEND の全部の形 (send_op、send_kw): ブロックつき、キーワード、15 個以上の引数 (配列)。30_call.rb の約束のほかに:
# t5 は kdict があるか、found はブロックがあるか、t6 はブロックの枠の番地

label :SENDB
u dst: :fcall
u dst: :found, imm: 1, jmp: :send_full
label :SSENDB
u dst: :fcall, imm: 1
u dst: :found, imm: 1
label :send_self
u val: %i[rdx self]
u val: %i[wrx a]
label :send_full
u dst: :w, a: :base, b: :a16
u mem: :ld32, a: :irep, imm: L::I_SYMS
u mem: :ld32, a: :mem, b: :b4
u dst: :sym, a: :mem
u dst: :ret_pc, a: :pcn
u op: :andi, dst: :n, a: :opc, imm: 15
u op: :bfx, dst: :t5, a: :opc, imm: 4 << 6 | 4, jmp: %i[z send_kw]
u a: :t5, imm: -15, jmp: %i[nz send_kwpack]
u dst: :t5, imm: 1
label :send_kw                                           # n は引数の数 (15 は配列)
u dst: :t6, a: :n
u a: :n, imm: -15, jmp: %i[nz send_kw_blk]
u dst: :t6, imm: 1
label :send_kw_blk
u dst: :t6, a: :t6, b: :t5, imm: 1
u op: :shl, dst: :t6, a: :t6, imm: 4
u dst: :t6, a: :t6, b: :w
u a: :found, jmp: %i[nz send_blk]
u a: :t6, val: %i[wrt alu nil], jmp: :send_blk_ok
label :send_blk                                          # nil でも Proc でもなければ to_proc (罠)
u a: :t6, val: %i[rdx alu]
u jmp: %i[xnil send_blk_ok]
u jmp: %i[xnobj send_blk_trap]
u mem: :ld32, a: :xp, imm: L::H_FLAGS
u op: :andi, dst: :t0, a: :mem, imm: 0xFF
u a: :t0, imm: -L::TT[:PROC], jmp: %i[nz send_blk_trap]
label :send_blk_ok
u a: :n, imm: -15, jmp: %i[z send_splat]
label :send_go
u op: :shl, dst: :t5, a: :t5, imm: 24
u op: :or, dst: :n, a: :n, b: :t5, jmp: :dispatch0

# 配列 R[a+1] を窓に広げる。後ろの kdict (t6、t7) とブロック (t2、t3) は退けてから置き直す
label :send_splat
u a: :w, imm: 16, val: %i[rdx alu]
u mem: :ld32, a: :xp, imm: L::A_LEN
u dst: :n, a: :mem
u op: :shl, dst: :t1, a: :n, imm: 4                      # spread_check: a + len + 4 と余り
u dst: :t1, a: :t1, b: :w
u dst: :t1, a: :t1, **k((4 + L::STACK_RESERVE) * L::VALUE)
u op: :sub, a: :stend, b: :t1, jmp: %i[ltu splat_extend]
u dst: :t1, a: :ci, **k((L::CI_RESERVE + 1) * L::CI_SIZE)
u op: :sub, a: :ciend, b: :t1, jmp: %i[ltu splat_extend]
u mem: :ld32, a: :xp, imm: L::A_PTR
u dst: :t1, a: :mem
u op: :shl, dst: :t3, a: :t5, imm: 4
u dst: :t3, a: :t3, b: :w
u a: :t3, imm: 32, val: %i[rdy alu]
u dst: :t2, a: :yt
u dst: :t3, a: :yp
u a: :w, imm: 32, val: %i[rdy alu]
u dst: :t6, a: :yt
u dst: :t7, a: :yp
u dst: :t0, a: :w, imm: 16
u dst: :t4, a: :n, jmp: %i[z splat_tail]
label :splat_copy
u a: :t1, val: %i[rdy alu]
u a: :t0, val: %i[wry alu]
u dst: :t1, a: :t1, imm: 16
u dst: :t0, a: :t0, imm: 16
u dst: :t4, a: :t4, imm: -1, jmp: %i[nz splat_copy]
label :splat_tail
u a: :t5, jmp: %i[z splat_block]
u a: :t6, unit: :setx, tag: :nil                         # wrg は tag を x の値から取る
u a: :t0, b: :t7, val: %i[wrg alu]
u dst: :t0, a: :t0, imm: 16
label :splat_block
u a: :t2, unit: :setx, tag: :nil
u a: :t0, b: :t3, val: %i[wrg alu], jmp: :send_go

# 続きの語: link に {a, n}、cont2 に {名前, 戻る pc (iseq の中)}。来る時 t0 は a * 16
label :cont_words
u op: :shr, dst: :t0, a: :t0, imm: 4
u op: :shl, dst: :link, a: :t0, imm: 32
u op: :or, dst: :link, a: :link, b: :n
u op: :shl, dst: :cont2, a: :sym, imm: 32
u op: :sub, dst: :t0, a: :ret_pc, b: :iseq
u op: :or, dst: :cont2, a: :cont2, b: :t0, ret: true
# 罠 __fpga_op_ensure_block(枠の番号)。続きは CONT_BLKSEND
label :send_blk_trap
u op: :sub, dst: :t0, a: :t6, b: :base
u op: :shr, dst: :t3, a: :t0, imm: 4
u op: :shl, dst: :t5, a: :t5, imm: 24
u op: :or, dst: :n, a: :n, b: :t5                        # 続きの n
u op: :sub, dst: :t0, a: :w, b: :base, call: :cont_words
u dst: :t1, a: :t3, imm: 1, call: :trap_window
u a: :w, imm: 16, b: :t3, val: %i[wrt alu int]
u dst: :n, imm: 1
u dst: :t4, **k(L::CONT_BLKSEND << 32)
u dst: :t0, imm: trap_no(:__fpga_op_ensure_block), jmp: :trap_go
# 罠 __fpga_op_kwpack(a, n, nk, ブロックがあるか)。続きは CONT_KWSEND
label :send_kwpack
u dst: :t6, a: :n
u a: :n, imm: -15, jmp: %i[nz kwpack_go]
u dst: :t6, imm: 1
label :kwpack_go
u op: :shl, dst: :t1, a: :t5, imm: 1
u dst: :t1, a: :t1, b: :t6, imm: 2
u dst: :t1, a: :t1, b: :opa, call: :trap_window
u a: :w, imm: 16, b: :opa, val: %i[wrt alu int]
u a: :w, imm: 32, b: :n, val: %i[wrt alu int]
u a: :w, imm: 48, b: :t5, val: %i[wrt alu int]
u a: :found, jmp: %i[z kwpack_noblk]
u a: :w, imm: 64, val: %i[wrt alu true], jmp: :kwpack_cont
label :kwpack_noblk
u a: :w, imm: 64, val: %i[wrt alu false]
label :kwpack_cont
u dst: :t0, a: :a16, call: :cont_words
u dst: :n, imm: 4
u dst: :t4, **k(L::CONT_KWSEND << 32)
u dst: :t0, imm: trap_no(:__fpga_op_kwpack), jmp: :trap_go

# ブロックを Proc に、キーワードを Hash にした後の SEND (resume_trap)
label :cont_send
u a: :t5, jmp: %i[nz cont_other]
u mem: :ld32, a: :ci, imm: L::CI_SIZE + L::CI_CA
u op: :shl, dst: :t0, a: :mem, imm: 4
u dst: :w, a: :base, b: :t0
u mem: :ld32, a: :ci, imm: L::CI_SIZE + L::CI_CN
u dst: :t0, a: :mem
u mem: :ld32, a: :ci, imm: L::CI_SIZE + L::CI_CSYM
u dst: :sym, a: :mem
u mem: :ld32, a: :ci, imm: L::CI_SIZE + L::CI_CRET
u dst: :ret_pc, a: :mem, b: :iseq
u mem: :ld32, a: :ci, imm: L::CI_SIZE + L::CI_CFCALL
u dst: :fcall, a: :mem
u op: :andi, dst: :n, a: :t0, imm: 0xFF
u dst: :found, imm: 1
u dst: :resumed, imm: 1
u a: :ret_pc, unit: :setpc
u op: :bfx, dst: :t5, a: :t0, imm: 1 << 6 | 24
u a: :t4, imm: -L::CONT_KWSEND, jmp: %i[nz send_kw]
u dst: :t5, imm: 1, jmp: :send_kw
# 罠の続きの SEND が Ruby のフレームを積んだ: 罠の戻り (R3) の arena の戻しが、ここで起きる
label :frame_resumed
u dst: :resumed, jmp: %i[fw frame_start]
u mem: :st32, **img_store(:gc_arena_idx, :ai)
u jmp: :frame_start
