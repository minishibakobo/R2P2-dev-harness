# firmware から Ruby (とほかの firmware の def) を呼ぶ primitive: __fpga_sendv、__fpga_invoke、__fpga_run

# 今のフレームの窓の上 (R[nregs]) に {受け手, 引数..., kdict, ブロック} を並べる (ref の window)。
# 来る時: w は primitive の窓 (受け手 w + 16、引数の配列 w + 48、ブロック w + 64)、n はその引数の数、t3 は kdict の枠の位置 (0 は無し)。
# 戻る時: w は新しい窓、n は引数の数 | CALL_KW、dst は primitive の結果の置き場 (レジスタ + 1)、ret_pc
label :prim_window
u op: :sub, dst: :t0, a: :w, b: :base
u op: :shr, dst: :t0, a: :t0, imm: 4
u dst: :dst, a: :t0, imm: 1
u dst: :ret_pc, a: :pcn
u dst: :t6, a: :w                                        # 元の窓
u mem: :ld16, a: :irep, imm: L::I_NREGS
u op: :shl, dst: :t1, a: :mem, imm: 4
u dst: :w, a: :base, b: :t1
u dst: :t2
u a: :t6, imm: 48, val: %i[rdx alu]
u jmp: %i[xnobj window_recv]
u mem: :ld32, a: :xp, imm: L::A_LEN
u dst: :t2, a: :mem
u op: :shl, dst: :t1, a: :t2, imm: 4                     # 広げる前に、窓と余りが入るか (args_check)
u dst: :t1, a: :t1, b: :w
u dst: :t1, a: :t1, **k((4 + L::STACK_RESERVE) * L::VALUE)
u op: :sub, a: :stend, b: :t1, jmp: %i[ltu window_extend]
u dst: :t1, a: :ci, **k((L::CI_RESERVE + 1) * L::CI_SIZE)
u op: :sub, a: :ciend, b: :t1, jmp: %i[ltu window_extend]
u mem: :ld32, a: :xp, imm: L::A_PTR
u dst: :t1, a: :mem
label :window_recv
u a: :t6, imm: 16, val: %i[rdy alu]
u a: :w, val: %i[wry alu]
u dst: :t0, a: :w, imm: L::VALUE
u dst: :t4, a: :t2, jmp: %i[z window_kw]
label :window_args
u a: :t1, val: %i[rdy alu]
u a: :t0, val: %i[wry alu]
u dst: :t1, a: :t1, imm: L::VALUE
u dst: :t0, a: :t0, imm: L::VALUE
u dst: :t4, a: :t4, imm: -1, jmp: %i[nz window_args]
label :window_kw
u a: :t3, jmp: %i[z window_blk]
u a: :t6, b: :t3, val: %i[rdy alu]
u a: :yt, imm: -L::TAG_OBJ, jmp: %i[nz window_blk]
u a: :t0, val: %i[wry alu]
u dst: :t0, a: :t0, imm: L::VALUE
u op: :or, dst: :t2, a: :t2, **k(1 << 24)
label :window_blk
u a: :n, imm: -4, jmp: %i[neg window_noblk]
u a: :t6, imm: 64, val: %i[rdy alu]
u a: :t0, val: %i[wry alu]
u dst: :n, a: :t2, ret: true
label :window_noblk
u a: :t0, val: %i[wrt alu nil]
u dst: :n, a: :t2, ret: true

# __fpga_sendv(受け手, 名前, 引数の配列, ブロック, fcall, kdict): 名前で引いて呼ぶ
label :__fpga_sendv
u a: :w, imm: 32, val: %i[rdy alu]
u op: :bfx, dst: :sym, a: :yp, imm: 32 << 6
u dst: :fcall
u dst: :t3
u a: :n, imm: -5, jmp: %i[neg sendv_go]
u a: :w, imm: 80, val: %i[rdx alu]
u jmp: %i[xfalsy sendv_kw]
u dst: :fcall, imm: 1
label :sendv_kw
u a: :n, imm: -6, jmp: %i[neg sendv_go]
u dst: :t3, imm: 96
label :sendv_go
u call: :prim_window
u jmp: :dispatch

# __fpga_invoke(受け手, Proc, 引数の配列, ブロック, mid, tclass, kdict, クラスを与えた印)
label :__fpga_invoke
u a: :w, imm: 32, val: %i[rdy alu]
u op: :andi, dst: :link, a: :yp, imm: -4                 # 可視性の bit は見ない
u op: :bfx, dst: :link, a: :link, imm: 32 << 6
u mem: :ld32, a: :ci, imm: L::CI_MID                     # mid が無ければ今のフレームの名前
u dst: :sym, a: :mem
u dst: :fcall
u dst: :found
u dst: :t3
u a: :n, imm: -5, jmp: %i[neg invoke_go]
u a: :w, imm: 80, val: %i[rdx alu]
u a: :xt, imm: -L::TAG_SYM, jmp: %i[nz invoke_tclass]
u dst: :sym, a: :xp
label :invoke_tclass
u a: :n, imm: -6, jmp: %i[neg invoke_go]
u a: :w, imm: 96, val: %i[rdx alu]
u jmp: %i[xnobj invoke_kdict]
u mem: :ld32, a: :link, imm: L::P_FLAGS
u op: :andi, a: :mem, imm: 3, jmp: %i[nz invoke_kdict]   # 与えるクラスは irep の Proc だけ
u dst: :found, a: :xp
label :invoke_kdict
u a: :n, imm: -7, jmp: %i[neg invoke_go]
u dst: :t3, imm: 112
u a: :n, imm: -8, jmp: %i[neg invoke_go]
u a: :w, imm: 128, val: %i[rdx alu]
u jmp: %i[xfalsy invoke_go]
u dst: :fcall, imm: 3                                    # yield_with_attr
u a: :found, jmp: %i[z invoke_go]
u dst: :fcall, imm: 4                                    # クラスを与えたフレームの印も
label :invoke_go
u call: :prim_window
u a: :found, jmp: %i[nz invoke_named]
u mem: :ld32, a: :link, imm: L::P_TCLASS
u dst: :found, a: :mem
label :invoke_named                                      # firmware の Proc なら、名前が __fpga_ で始まるかの印を付ける
u mem: :ld32, a: :link, imm: L::P_BODY
u op: :sub, a: :mem, b: :heap, jmp: %i[geu invoke_call]
u call: :fpga_name
u op: :or, dst: :link, a: :link, b: :t7
label :invoke_call
u a: :w, val: %i[rdx alu], jmp: :call_proc               # 受け手 (attr の道が x を見る)
