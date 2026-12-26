# 物を読み書きする命令: iv、配列の添字

# R[self] の iv の行を探す (iv_row)。来る時: x に self (物)、t1 に sym。答え: t0 に行の番地 (無ければ 0)
label :iv_row
u mem: :ld32, a: :xp, imm: L::IV
u op: :mov, dst: :t2, a: :mem, mem: :ld32, imm: L::MT_CAPA, jmp: %i[z iv_none]
u op: :ivrow, dst: :t0, a: :t1, b: :mem                # 1 つ目の行で当たることが多い
u mem: :ld32, a: :t2, imm: L::MT_ROWS
u dst: :t0, a: :t0, b: :mem, mem: :ld32
u op: :sub, a: :mem, b: :t1, ret: :z
u op: :sub, a: :mem, **k(L::MT_EMPTY), jmp: %i[z iv_none]
u mem: :ld32, a: :t2, imm: L::MT_CAPA                  # 外れたら、次の行から順に
u dst: :t3, a: :mem, imm: -1                           # 行の数 - 1
u mem: :ld32, a: :t2, imm: L::MT_ROWS
u dst: :t2, a: :mem
u op: :and, dst: :t4, a: :t1, b: :t3
u dst: :t4, a: :t4, imm: 1
u op: :and, dst: :t4, a: :t4, b: :t3
label :iv_probe
u op: :shl, dst: :t0, a: :t4, imm: 3                   # 行は 24 バイト (IV_ENTRY)
u op: :shl, dst: :t5, a: :t4, imm: 4
u dst: :t0, a: :t0, b: :t5
u dst: :t0, a: :t0, b: :t2, mem: :ld32
u op: :sub, a: :mem, b: :t1, ret: :z
u op: :sub, a: :mem, **k(L::MT_EMPTY), jmp: %i[z iv_none]
u dst: :t4, a: :t4, imm: 1
u op: :and, dst: :t4, a: :t4, b: :t3, jmp: :iv_probe   # 表は 3/4 までしか埋まらないので、空の行で必ず止まる
label :iv_none
u dst: :t0, ret: true

# x の物が枠に iv の表を持つ型か (obj_iv_p: OBJECT〜EXCEPTION)。違えば :op_missing へ。t6 に見出しの語
label :iv_type
u mem: :ld32, a: :syms, b: :b4, jmp: %i[xnobj op_missing]
u dst: :t1, a: :mem
u mem: :ld32, a: :xp, imm: L::H_FLAGS
u a: :mem, jmp: %i[noiv op_missing]
u dst: :t6, a: :mem, ret: true

# 定数の cache。外れたら罠 (firmware が探して入れる)
label :GETCONST
u mem: :ld32, a: :syms, b: :b4
u op: :shr, dst: :t0, a: :irep, imm: 3
u dst: :t1, a: :mem
u dst: :t0, a: :t0, b: :t1
u op: :bfx, dst: :t0, a: :t0, imm: (L::CONST_CACHE_SIZE - 1).bit_length << 6
u op: :shl, dst: :t0, a: :t0, imm: 5                     # CONST_CACHE_ROW
u dst: :t0, a: :t0, **img(:const_cache)
u mem: :ld64, a: :t0
u op: :sub, a: :irep, b: :memh, jmp: %i[nz op_missing]
u op: :sub, a: :meml, b: :t1, jmp: %i[nz op_missing]
u a: :t0, imm: 8, val: %i[rdy alu]
u val: %i[wry a], done: true

label :GETIV
u mem: :ld32, a: :syms, b: :b4, val: %i[rdx self]
u dst: :t1, a: :mem, jmp: %i[xnobj op_missing]
u mem: :ld8, a: :xp, imm: L::H_FLAGS + 3
u a: :mem, jmp: %i[noiv op_missing]
u call: :iv_row
u a: :t0, jmp: %i[z getiv_nil]
u a: :t0, imm: L::IV_VAL, val: %i[rdy alu]
u val: %i[wry a], done: true
label :getiv_nil
u val: %i[wrt a nil], done: true

label :SETIV
u val: %i[rdx self], call: :iv_type
u op: :bfx, a: :t6, imm: 1 << 6 | 11, jmp: %i[nz op_missing]    # H_FROZEN
u call: :iv_row
u a: :t0, jmp: %i[z op_missing]                                 # 新しい名前は表を伸ばすので罠
u val: %i[rdy a]
u a: :t0, imm: L::IV_VAL, val: %i[wry alu]
u dst: :t7, a: :xp, call: :barrier_y
u done: true

# R[a] = R[a][R[a+1]]、GETIDX0 は R[a] = R[b][0]。Array そのもの (idx_class[0]) と整数は回路で、Hash と String そのものは罠、ほかは [] を送る
label :GETIDX0
u val: %i[rdx b]
u dst: :t7                                        # 添字
u jmp: %i[xnobj idx0_send]
u dst: :t6, jmp: :idx_look                               # t6: 0 なら GETIDX0
label :GETIDX                                            # Array そのものと、0 以上で長さの中の整数は、ここだけで終わる
u val: %i[rdx a], mem: :ld32, **img(:idx_class)
u dst: :t2, a: :mem, val: %i[rdy a1]
u mem: :ld32, a: :xp, imm: L::H_CLASS, jmp: %i[xnobj idx_send]
u op: :sub, a: :mem, b: :t2, jmp: %i[nz idx_any]
u a: :yt, imm: -L::TAG_INT, jmp: %i[nz idx_any]
u mem: :ld32, a: :xp, imm: L::A_LEN
u op: :shl, dst: :t0, a: :yp, imm: 4
u op: :sub, a: :yp, b: :mem, jmp: %i[geu idx_any]        # 負の添字もここに
u mem: :ld32, a: :xp, imm: L::A_PTR
u a: :mem, b: :t0, val: %i[rdy alu]
u val: %i[wry a], done: true
label :idx_any
u dst: :t6, imm: 1
u dst: :t7, a: :yp
label :idx_look
u mem: :ld32, a: :xp, imm: L::H_CLASS
u dst: :t0, a: :mem
u mem: :ld32, a: :xp, imm: L::H_FLAGS
u op: :and, dst: :t1, a: :mem, imm: 0xFF
u a: :t1, imm: -L::TT[:ARRAY], jmp: %i[nz idx_other]
u mem: :ld32, **img(:idx_class)
u op: :sub, a: :mem, b: :t0, jmp: %i[nz idx_send_any]
u a: :t6, jmp: %i[z idx_array]
u a: :yt, imm: -L::TAG_INT, jmp: %i[nz idx_send]
label :idx_array
u mem: :ld32, a: :xp, imm: L::A_LEN
u dst: :t1, a: :mem
u dst: :t0, a: :t7, jmp: %i[nneg idx_pos]
u dst: :t0, a: :t0, b: :t1, jmp: %i[neg getiv_nil]
label :idx_pos
u op: :sub, a: :t0, b: :t1, jmp: %i[ges getiv_nil]
u op: :shl, dst: :t0, a: :t0, imm: 4
u mem: :ld32, a: :xp, imm: L::A_PTR
u a: :mem, b: :t0, val: %i[rdy alu]
u val: %i[wry a], done: true
label :idx_other
u dst: :t2, imm: 1 * 4
u a: :t1, imm: -L::TT[:HASH], jmp: %i[z idx_builtin]
u a: :t1, imm: -L::TT[:STRING], jmp: %i[nz idx_send_any]
u dst: :t2, imm: 2 * 4                                   # String は、添字が整数、String、Range の時だけ
u a: :t6, jmp: %i[z idx_builtin]
u a: :yt, imm: -L::TAG_INT, jmp: %i[z idx_builtin]
u a: :yt, imm: -L::TAG_OBJ, jmp: %i[nz idx_send]
u mem: :ld32, a: :yp, imm: L::H_FLAGS
u op: :and, dst: :t1, a: :mem, imm: 0xFF
u a: :t1, imm: -L::TT[:STRING], jmp: %i[z idx_builtin]
u a: :t1, imm: -L::TT[:RANGE], jmp: %i[nz idx_send]
label :idx_builtin                                       # そのクラスそのもの (idx_class[t2 / 4]) なら罠
u dst: :t2, a: :t2, **img(:idx_class)
u mem: :ld32, a: :t2
u op: :sub, a: :mem, b: :t0, jmp: %i[z op_missing]
label :idx_send_any
u a: :t6, jmp: %i[nz idx_send]
label :idx0_send
u val: %i[wrx a]
u val: %i[wrt a1 int]
label :idx_send
u dst: :t0, imm: sym_no("[]"), jmp: :send_op1

# R[a][R[a+1]] = R[a+2]、R[a] = R[a+2]。Array そのものと整数で、今ある要素の中で、frozen でなければ回路で
label :SETIDX
u val: %i[rdx a]
u val: %i[rdy a1]
u jmp: %i[xnobj setidx_send]
u mem: :ld32, a: :xp, imm: L::H_CLASS
u dst: :t0, a: :mem
u mem: :ld32, a: :xp, imm: L::H_FLAGS
u dst: :t6, a: :mem
u op: :and, dst: :t1, a: :t6, imm: 0xFF
u a: :t1, imm: -L::TT[:ARRAY], jmp: %i[nz setidx_other]
u dst: :t2, imm: 3 * 4
u dst: :t2, a: :t2, **img(:idx_class)
u mem: :ld32, a: :t2
u op: :sub, a: :mem, b: :t0, jmp: %i[nz setidx_send]
u a: :yt, imm: -L::TAG_INT, jmp: %i[nz setidx_send]
u op: :bfx, a: :t6, imm: 1 << 6 | 11, jmp: %i[nz op_missing]
u mem: :ld32, a: :xp, imm: L::A_LEN
u dst: :t1, a: :mem
u dst: :t0, a: :yp, jmp: %i[nneg setidx_pos]
u dst: :t0, a: :t0, b: :t1, jmp: %i[neg op_missing]
label :setidx_pos
u op: :sub, a: :t0, b: :t1, jmp: %i[ges op_missing]
u op: :shl, dst: :t0, a: :t0, imm: 4
u mem: :ld32, a: :xp, imm: L::A_PTR
u dst: :t0, a: :mem, b: :t0
u val: %i[rdy a2]
u a: :t0, val: %i[wry alu]
u dst: :t7, a: :xp, call: :barrier_y
u val: %i[wry a], done: true
label :setidx_other
u dst: :t2, imm: 4 * 4
u a: :t1, imm: -L::TT[:HASH], jmp: %i[z setidx_builtin]
u a: :t1, imm: -L::TT[:STRING], jmp: %i[nz setidx_send]
u dst: :t2, imm: 5 * 4                                   # String は、入れる物が String で、添字が整数、String、Range の時だけ
u dst: :t3, a: :yt
u dst: :t4, a: :yp
u val: %i[rdy a2]
u a: :yt, imm: -L::TAG_OBJ, jmp: %i[nz setidx_send]
u mem: :ld32, a: :yp, imm: L::H_FLAGS
u op: :and, dst: :t1, a: :mem, imm: 0xFF
u a: :t1, imm: -L::TT[:STRING], jmp: %i[nz setidx_send]
u a: :t3, imm: -L::TAG_INT, jmp: %i[z setidx_builtin]
u a: :t3, imm: -L::TAG_OBJ, jmp: %i[nz setidx_send]
u mem: :ld32, a: :t4, imm: L::H_FLAGS
u op: :and, dst: :t1, a: :mem, imm: 0xFF
u a: :t1, imm: -L::TT[:STRING], jmp: %i[z setidx_builtin]
u a: :t1, imm: -L::TT[:RANGE], jmp: %i[nz setidx_send]
label :setidx_builtin
u dst: :t2, a: :t2, **img(:idx_class)
u mem: :ld32, a: :t2
u op: :sub, a: :mem, b: :t0, jmp: %i[z op_missing]
label :setidx_send
u mem: :ld32, **img(:hw_syms)
u dst: :t0, a: :mem, imm: sym_no("[]=") * 4
u mem: :ld32, a: :t0
u dst: :sym, a: :mem
u dst: :w, a: :base, b: :a16
u a: :w, imm: 48, val: %i[wrt alu nil]
u dst: :n, imm: 2
u dst: :ret_pc, a: :pcn
u dst: :fcall, imm: 2, jmp: :dispatch0
