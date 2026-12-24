# 呼び出し、フレーム、戻り、罠 (ref.rb の send_op、dispatch、call_proc、push_frame、ret、trap_call)
#
# 呼び出しの約束: w 窓の先頭 (受け手の番地)、sym、n (引数の数 | CALL_KW = bit 24)、ret_pc、dst (結果を置く呼んだ側のレジスタ + 1、0 は受け手の所)、
# fcall (0 SEND、1 self へ、2 演算の命令)。link は見つかったメソッドの値 (下 2bit 可視性、bit 2 は名前が __fpga_ で始まる印)

ARGC = 24 << 6     # n の下 24bit (引数の数) を取る bfx
KWBIT = 1 << 6 | 24

{ SEND: 0, SEND0: 0, SSEND: 1, SSEND0: 1 }.each do |name, self_call|
  label name
  if name.end_with?("0")
    u dst: :n
  else
    u op: :sub, a: :opc, **k(15), jmp: [:geu, :"#{name}_slow"]
    u dst: :n, a: :opc
  end
  u dst: :w, a: :base, b: :a16
  u op: :shl, dst: :t0, a: :n, imm: 4
  if self_call == 1
    u val: %i[rdx self]
    u val: %i[wrx a]
  end
  u dst: :t0, a: :t0, b: :w
  u a: :t0, imm: 16, val: %i[wrt alu nil]                # ブロックの枠
  u mem: :ld32, a: :irep, imm: L::I_SYMS
  u mem: :ld32, a: :mem, b: :b4
  u dst: :sym, a: :mem
  u dst: :fcall, imm: self_call
  u dst: :ret_pc, a: :pcn, jmp: :dispatch0
  next if name.end_with?("0")
  label :"#{name}_slow"                                  # 引数が 15 個以上 (配列) か、キーワードがある
  u dst: :fcall, imm: self_call
  u dst: :found, jmp: self_call == 1 ? :send_self : :send_full
end

# --- 引いて呼ぶ
label :dispatch0
u dst: :dst
label :dispatch
u a: :w, val: %i[rdx alu]
u jmp: %i[xnobj dispatch_imm]
u mem: :ld32, a: :xp, imm: L::H_CLASS
u dst: :t0, a: :mem
label :dispatch_class
u a: :t0, b: :sym, unit: :mc_look
u jmp: %i[mcmiss search]
u dst: :found, a: :mc_found, jmp: %i[z do_prim]
u dst: :link, a: :mc_val
label :call_entry
u op: :andi, a: :link, imm: 3, jmp: %i[nz visibility]
label :call_proc
u op: :andi, dst: :t7, a: :link, imm: -8
u mem: :ld32, a: :t7, imm: L::P_FLAGS
u dst: :t1, a: :mem
u op: :bfx, a: :t1, imm: 1 << 6 | 13, jmp: %i[nz call_alias]
u op: :andi, dst: :t2, a: :t1, imm: 3, jmp: %i[nz call_attr]

# --- フレームを積む (kind :call、via :send)
u mem: :ld32, a: :t7, imm: L::P_BODY
u dst: :t6, a: :mem
u op: :bfx, dst: :t1, a: :n, imm: ARGC                   # ブロックの枠の番地
u op: :bfx, dst: :t2, a: :n, imm: KWBIT
u dst: :t1, a: :t1, b: :t2, imm: 1
u op: :shl, dst: :t1, a: :t1, imm: 4
u a: :t1, b: :w, val: %i[rdy alu]
u dst: :t0
u dst: :t4
u dst: :t5
u a: :yt, imm: -L::TAG_OBJ, jmp: %i[nz call_noblk]
u mem: :ld32, a: :yp, imm: L::H_FLAGS
u op: :andi, dst: :t2, a: :mem, imm: 0xFF
u a: :t2, imm: -L::TT[:PROC], jmp: %i[nz call_noblk]
u op: :bfx, dst: :t0, a: :yp, imm: 32 << 6
label :call_noblk
u jmp: %i[nfw call_level]
# 呼んだ側が firmware: C から VM を点けた (SKIP) か、名前で C の関数を呼んだ (DIRECT)。helper (__fpga_) は C の直接の呼び出しなので印は無い
u op: :sub, a: :t6, b: :heap, jmp: %i[ltu call_fw_fw]
u call: :activation_word
u dst: :ai, a: :t2
u dst: :t4, **k(L::CINFO_SKIP << 48)
u a: :fcall, imm: -3, jmp: %i[neg call_push]             # yield (3) は protect しない、4 はクラスを与えた印も
u op: :shl, dst: :t5, a: :t5, imm: 1
u op: :shr, dst: :t5, a: :t5, imm: 1
label :call_given
u a: :fcall, imm: -4, jmp: %i[nz call_push]
u op: :or, dst: :t4, a: :t4, **k((L::CI_VISIBILITY_BREAK_BIT | L::CI_GIVEN_CLASS_BIT) << 40), jmp: :call_push
label :call_fw_fw
u op: :bfx, a: :link, imm: 1 << 6 | 2, jmp: %i[nz call_push]
u a: :fcall, imm: -3, jmp: %i[nneg call_given]
u call: :activation_word
u dst: :t4, **k(L::CINFO_DIRECT << 48), jmp: :call_push
# ci の深さ (MRB_CALL_LEVEL_MAX)。呼んだ側が Ruby の時だけ見る
label :call_level
u dst: :t1, a: :t0, call: :level_check
u a: :t0, jmp: %i[nz call_deep]
u dst: :t0, a: :t1
label :call_push
u call: :push
# 余りの検査 (frame_check): helper のほかは、窓の上に STACK_RESERVE と CI_RESERVE が要る
u jmp: %i[nfw call_check]
u op: :bfx, a: :link, imm: 1 << 6 | 2, jmp: %i[nz frame_go]
label :call_check
u op: :bfx, dst: :t1, a: :n, imm: ARGC
u op: :bfx, dst: :t2, a: :n, imm: KWBIT
u dst: :t1, a: :t1, b: :t2, imm: 2                       # keep: 残すレジスタの数
u dst: :fcall, a: :t1
u call: :check_room
u a: :t0, jmp: %i[nz call_extend]
label :frame_go                                          # 積んだフレームを頭から
u a: :resumed, jmp: %i[nz frame_resumed]
label :frame_start
u a: :iseq, unit: :setpc, jmp: %i[nfw jumped]
u done: true

# attr_reader / attr_writer (attr_fast)。x に受け手、t2 に種類 (2 読み、3 書き)、t7 に Proc
label :call_attr
u op: :sub, dst: :t0, a: :t2, b: :n
u a: :t0, imm: -L::PROC_IVGET, jmp: %i[nz attr_argnum]
u jmp: %i[xnobj attr_trap]
u mem: :ld32, a: :xp, imm: L::H_FLAGS
u dst: :t6, a: :mem
u op: :andi, dst: :t0, a: :t6, imm: 0xFF
u dst: :t0, a: :t0, imm: -L::TT[:OBJECT]
u op: :sub, a: :t0, **k(L::TT[:EXCEPTION] - L::TT[:OBJECT] + 1), jmp: %i[geu attr_trap]
u mem: :ld32, a: :t7, imm: L::P_BODY
u dst: :t1, a: :mem, call: :iv_row
u a: :n, jmp: %i[nz attr_write]
u a: :t0, jmp: %i[z attr_nil]
u a: :t0, imm: 4, val: %i[rdy alu]
label :attr_result                                       # y の値を結果の所へ
u a: :dst, jmp: %i[nz attr_dst]
u a: :w, val: %i[wry alu], jmp: :attr_end
label :attr_dst
u op: :shl, dst: :t0, a: :dst, imm: 4
u a: :t0, b: :base, imm: -L::VALUE, val: %i[wry alu]
label :attr_end
u dst: :resumed
u jmp: %i[nfw jumped]
u done: true
label :attr_nil
u unit: :setx, tag: :nil
u a: :dst, jmp: %i[nz attr_nil_dst]
u a: :w, val: %i[wrx alu], jmp: :attr_end
label :attr_nil_dst
u op: :shl, dst: :t0, a: :dst, imm: 4
u a: :t0, b: :base, imm: -L::VALUE, val: %i[wrx alu], jmp: :attr_end
label :attr_write
u op: :bfx, a: :t6, imm: 1 << 6 | 11, jmp: %i[nz attr_trap]
u a: :t0, jmp: %i[z attr_trap]
u a: :w, imm: L::VALUE, val: %i[rdy alu]
u a: :t0, imm: 4, val: %i[wry alu]
u dst: :t7, a: :xp, call: :barrier_y
u jmp: :attr_result

# 今のフレームに max(nregs, t1) 個と余りが入るか。t0 が 0 なら入る。t1 は max になる
label :check_room
u mem: :ld16, a: :irep, imm: L::I_NREGS
u dst: :t2, a: :mem
u op: :sub, a: :t1, b: :t2, jmp: %i[geu check_room2]
u dst: :t1, a: :t2
label :check_room2
u op: :shl, dst: :t2, a: :t1, imm: 4
u dst: :t2, a: :t2, b: :base
u dst: :t2, a: :t2, **k(L::STACK_RESERVE * L::VALUE)
u op: :sub, a: :stend, b: :t2, jmp: %i[ltu check_room_no]
u dst: :t2, a: :ci, **k((L::CI_RESERVE + 1) * L::CI_SIZE)
u op: :sub, a: :ciend, b: :t2, jmp: %i[ltu check_room_no]
u dst: :t0, ret: true
label :check_room_no
u dst: :t0, imm: 1, ret: true

# CI_AI の語 (上の 32bit に (arena_idx + 1) | protect)。t2 は arena_idx
label :activation_word
u mem: :ld32, **img(:gc_arena_idx)
u dst: :t2, a: :mem
u dst: :t5, a: :t2, imm: 1
u op: :or, dst: :t5, a: :t5, **k(L::CI_AI_PROTECT)
u op: :shl, dst: :t5, a: :t5, imm: 32, ret: true

# mrb_callinfo を 1 つ積む (write_ci)。来る時: t7 Proc、t6 irep、t0 blk、t4 見出しの {0, cci, vis, cont} << 32、t5 CI_AI の語、found は target_class
label :push
u mem: :st32, a: :ci, imm: L::CI_PC, b: :ret_pc
u dst: :ci, a: :ci, imm: L::CI_SIZE
u op: :bfx, dst: :t2, a: :n, imm: ARGC
u dst: :t3, a: :t2
u op: :sub, a: :n, **k(15), jmp: %i[ltu push_n]
u op: :sub, a: :t2, **k(15), jmp: %i[ltu push_kw]
u dst: :t3, imm: 15
label :push_kw
u op: :bfx, dst: :t1, a: :n, imm: KWBIT
u op: :shl, dst: :t1, a: :t1, imm: 4
u op: :or, dst: :t3, a: :t3, b: :t1
label :push_n
u op: :shl, dst: :t3, a: :t3, imm: 56
u op: :or, dst: :t4, a: :t4, b: :t3
u op: :or, dst: :t4, a: :t4, b: :sym
u mem: :st64, a: :ci, imm: L::CI_N, b: :t4
u op: :shl, dst: :t1, a: :t7, imm: 32
u op: :or, dst: :t1, a: :t1, b: :t0
u mem: :st64, a: :ci, imm: L::CI_PROC, b: :t1
u mem: :ld32, a: :t6, imm: L::I_ISEQ
u dst: :iseq, a: :mem
u op: :shl, dst: :t1, a: :w, imm: 32
u op: :or, dst: :t1, a: :t1, b: :iseq
u mem: :st64, a: :ci, imm: L::CI_STACK, b: :t1
u op: :shl, dst: :t1, a: :found, imm: 32
u op: :or, dst: :t1, a: :t1, b: :t2
u mem: :st64, a: :ci, imm: L::CI_U, b: :t1
u mem: :st64, a: :ci, imm: L::CI_CA
u mem: :st64, a: :ci, imm: L::CI_CSYM
u op: :shl, dst: :t1, a: :dst, imm: 32
u mem: :st64, a: :ci, imm: L::CI_CDST, b: :t1
u mem: :st64, a: :ci, imm: L::CI_AI, b: :t5
u mem: :st32, a: :ctx, imm: L::CTX_CI, b: :ci
u dst: :proc, a: :t7
u dst: :base, a: :w
u dst: :irep, a: :t6
u op: :sub, a: :t6, b: :heap, unit: :setfw
u mem: :ld32, a: :ctx, imm: L::CTX_SVARS                 # cipush: c->svars[ci - c->cibase] = NULL
u dst: :t1, a: :mem, ret: :z
u mem: :ld32, a: :ctx, imm: L::CTX_CIBASE
u op: :sub, dst: :t2, a: :ci, b: :mem
u op: :shr, dst: :t2, a: :t2, imm: 4                     # ci の大きさ 64 を語 4 に
u dst: :t1, a: :t1, b: :t2
u mem: :st32, a: :t1, ret: true

# --- 探索 (method_owner、method_in)。来る時: t0 クラス、sym。cache に入れて call_entry か do_prim へ
label :search
u mem: :ld32, **img(:prims)                              # 特権の primitive か
u dst: :t2, a: :mem, call: :table_get
u a: :t4, jmp: %i[z search_fpga]
u a: :t3, unit: :mc_fill                                 # found が 0 の行は primitive
u dst: :t0, a: :t3, jmp: :prim_go
label :search_fpga                                       # 名前が __fpga_ で始まるか: t7 に印 (4 か 0)
u call: :fpga_name
label :search_from
u dst: :found, a: :t0
u a: :t7, jmp: %i[z search_class]                        # helper を self へ: Object の子でなければ Object の表から
u a: :fcall, imm: -1, jmp: %i[nz search_class]
u mem: :ld32, **img(:object_class)
u dst: :t1, a: :mem
label :search_below
u op: :sub, a: :found, b: :t1, jmp: %i[z search_reset]
u mem: :ld32, a: :found, imm: L::C_SUPER
u dst: :found, a: :mem, jmp: %i[nz search_below]
u dst: :found, a: :t1, jmp: :search_class
label :search_reset
u dst: :found, a: :t0
label :search_class
u mem: :ld32, a: :found, imm: L::C_MT
u dst: :t2, a: :mem, jmp: %i[z search_rom]
u call: :table_get
u a: :t4, jmp: %i[nz search_hit]
label :search_rom
u mem: :ld32, a: :found, imm: L::C_ROM
u dst: :t2, a: :mem, jmp: %i[z search_super]
u call: :table_get
u a: :t4, jmp: %i[z search_super]
label :search_hit
u a: :t3, jmp: %i[z missing]                             # undef
u a: :t3, imm: -L::MT_REMOVED, jmp: %i[nz search_found]
label :search_super
u mem: :ld32, a: :found, imm: L::C_SUPER
u dst: :found, a: :mem, jmp: %i[nz search_class]
u jmp: :missing
label :search_found
u op: :or, dst: :link, a: :t3, b: :t7
u a: :link, b: :found, unit: :mc_fill, jmp: :call_entry

# sym の名前が __fpga_ で始まれば t7 は 4、でなければ 0 (fpga_sym?)。t1 を使う
label :fpga_name
u op: :shl, dst: :t1, a: :sym, imm: 3
u dst: :t7
u mem: :ld32, **img(:symtbl)
u dst: :t1, a: :t1, b: :mem
u mem: :ld32, a: :t1, imm: 4
u a: :mem, imm: -7, ret: :neg
u mem: :ld32, a: :t1
u dst: :t1, a: :mem
"__fpga_".each_byte.with_index do |c, i|
  u mem: :ld8, a: :t1, imm: i
  u a: :mem, imm: -c, ret: :nz
end
u dst: :t7, imm: 4, ret: true

# 表 t2 (mtable) を sym で引く: t4 が 0 なら無い、t3 が値
label :table_get
u mem: :ld32, a: :t2, imm: L::MT_CAPA
u dst: :t5, a: :mem, imm: -1
u mem: :ld32, a: :t2, imm: L::MT_ROWS
u dst: :t2, a: :mem
u op: :and, dst: :t4, a: :sym, b: :t5
label :table_probe
u op: :shl, dst: :t3, a: :t4, imm: 3
u dst: :t3, a: :t3, b: :t2, mem: :ld32
u op: :sub, a: :mem, b: :sym, jmp: %i[z table_found]
u op: :sub, a: :mem, **k(L::MT_EMPTY), jmp: %i[z table_none]
u dst: :t4, a: :t4, imm: 1
u op: :and, dst: :t4, a: :t4, b: :t5, jmp: :table_probe
label :table_none
u dst: :t4, ret: true
label :table_found
u mem: :ld32, a: :t3, imm: 4
u dst: :t4, imm: 1
u dst: :t3, a: :mem, ret: true

# 即値の受け手: 組み込みのクラスの表
label :dispatch_imm
u op: :shl, dst: :t0, a: :xt, imm: 2
u mem: :ld32, a: :t0, b: :core
u dst: :t0, a: :mem, jmp: :dispatch_class

# --- ENTER。引数の数だけで決まる一番多い形は、並べ直さない
label :ENTER
u op: :bfx, dst: :t0, a: :opa, imm: 1 << 6 | 23           # noblock (&nil)
u op: :bfx, dst: :t1, a: :opa, imm: 6 << 6 | 1            # k と kd
u op: :or, a: :t0, b: :t1, jmp: %i[nz enter_kw]
u mem: :ld8, a: :ci, imm: L::CI_N
u op: :andi, a: :mem, imm: L::CI_KW_BIT, jmp: %i[nz enter_kw]
u mem: :ld32, a: :ci, imm: L::CI_ARGC
u dst: :n, a: :mem                                        # argc
u op: :bfx, dst: :sym, a: :opa, imm: 5 << 6 | 18          # m1
u op: :bfx, a: :opa, imm: 11 << 6 | 7, jmp: %i[nz enter_args] # o、r、m2
u op: :sub, a: :n, b: :sym, jmp: %i[nz enter_args]
u dst: :t0, a: :sym, imm: 2                               # ブロックの後ろを nlocals まで nil
label :enter_clear
u mem: :ld16, a: :irep, imm: L::I_NLOCALS
u op: :sub, dst: :t1, a: :mem, b: :t0, jmp: %i[z enter_end]
u a: :t1, jmp: %i[neg enter_end]
u op: :shl, dst: :t0, a: :t0, imm: 4
u dst: :t0, a: :t0, b: :base
label :clear_loop
u a: :t0, val: %i[wrt alu nil]
u dst: :t0, a: :t0, imm: L::VALUE
u dst: :t1, a: :t1, imm: -1, jmp: %i[nz clear_loop]
label :enter_end
u done: true

# 並べ直す道 (enter_args)。n 渡された数、sym m1、found o、dst r、link m1 + o、w 置いた後の引数の枠の数、ret_pc 引数の並びの番地
label :enter_args
u op: :bfx, dst: :found, a: :opa, imm: 5 << 6 | 13
u op: :bfx, dst: :dst, a: :opa, imm: 1 << 6 | 12
u op: :bfx, a: :opa, imm: 5 << 6 | 7, jmp: %i[nz enter_post]
u dst: :link, a: :sym, b: :found
u dst: :w, a: :link, b: :dst
u dst: :ret_pc, a: :base, imm: L::VALUE
u op: :shl, dst: :t0, a: :n, imm: 4                       # ブロックは x に
u a: :t0, b: :ret_pc, val: %i[rdx alu]
u mem: :ld32, a: :proc, imm: L::P_FLAGS
u op: :bfx, a: :mem, imm: 1 << 6 | 8, jmp: %i[z enter_loose]
u op: :sub, a: :n, b: :sym, jmp: %i[ltu enter_argc]       # strict: 足りないか、*rest が無くて多い
u a: :dst, jmp: %i[nz enter_rest]
u op: :sub, a: :link, b: :n, jmp: %i[ltu enter_argc]
u jmp: :enter_rest
label :enter_loose                                        # ブロック: 引数が 1 つの配列なら広げる
u op: :sub, a: :w, **k(2), jmp: %i[ltu enter_rest]
u a: :n, imm: -1, jmp: %i[nz enter_rest]
u a: :ret_pc, val: %i[rdy alu]
u a: :yt, imm: -L::TAG_OBJ, jmp: %i[nz enter_rest]
u mem: :ld32, a: :yp, imm: L::H_FLAGS
u op: :andi, dst: :t0, a: :mem, imm: 0xFF
u a: :t0, imm: -L::TT[:ARRAY], jmp: %i[nz enter_rest]
u mem: :ld32, a: :yp, imm: L::A_LEN
u dst: :n, a: :mem
u mem: :ld32, a: :yp, imm: L::A_PTR
u dst: :ret_pc, a: :mem
label :enter_rest                                         # *rest の配列を回路が作れるか。始める前に決める
u a: :dst, jmp: %i[z enter_place]
u op: :sub, dst: :t6, a: :n, b: :link, jmp: %i[ges enter_rest_n]
u dst: :t6
label :enter_rest_n
u op: :sub, a: :t6, **k(L::A_EMBED + 1), jmp: %i[geu enter_kw]
u call: :alloc_ok
u a: :t0, jmp: %i[nz enter_kw]
u op: :shl, dst: :t7, a: :link, imm: 4
u dst: :t7, a: :t7, b: :ret_pc, call: :new_array
u dst: :dst, a: :t3
label :enter_place                                        # 前の m1 + o 個を R[1] から (足りなければ nil)
u dst: :t0, a: :base, imm: L::VALUE
u dst: :t1, a: :link, jmp: %i[z enter_placed]
u dst: :t2, a: :n
label :enter_copy
u a: :t2, jmp: %i[z enter_nil]
u a: :ret_pc, val: %i[rdy alu]
u a: :t0, val: %i[wry alu]
u dst: :ret_pc, a: :ret_pc, imm: L::VALUE
u dst: :t2, a: :t2, imm: -1
u dst: :t0, a: :t0, imm: L::VALUE
u dst: :t1, a: :t1, imm: -1, jmp: %i[nz enter_copy]
u jmp: :enter_placed
label :enter_nil
u a: :t0, val: %i[wrt alu nil]
u dst: :t0, a: :t0, imm: L::VALUE
u dst: :t1, a: :t1, imm: -1, jmp: %i[nz enter_nil]
label :enter_placed
u op: :sub, a: :w, b: :link, jmp: %i[z enter_block]
u a: :t0, b: :dst, val: %i[wrt alu obj]
u dst: :t0, a: :t0, imm: L::VALUE
label :enter_block
u a: :t0, val: %i[wrx alu]
u dst: :t3, a: :w                                         # ci->n (15 で止まる) と引数の枠の数
u op: :sub, a: :w, **k(15), jmp: %i[ltu enter_n]
u dst: :t3, imm: 15
label :enter_n
u mem: :st8, a: :ci, imm: L::CI_N, b: :t3
u mem: :st32, a: :ci, imm: L::CI_ARGC, b: :w
u op: :sub, dst: :t1, a: :n, b: :sym, jmp: %i[ges enter_skip] # 渡された省略可能の数だけ、初期値の JMP (3 バイト) を飛ばす
u dst: :t1
label :enter_skip
u op: :sub, a: :found, b: :t1, jmp: %i[ges enter_skip_go]
u dst: :t1, a: :found
label :enter_skip_go
u a: :t1, jmp: %i[z enter_locals]
u op: :shl, dst: :t2, a: :t1, imm: 1
u dst: :t1, a: :t1, b: :t2
u a: :pcn, b: :t1, unit: :setpc
label :enter_locals
u dst: :t0, a: :w, imm: 2, jmp: :enter_clear
label :enter_post
u unit: :err, jmp: :enter_post

# 罠 __fpga_op_argc(argc, 必須の数, 上限か -1)
label :enter_argc
u dst: :t3, a: :link
u a: :dst, jmp: %i[z enter_argc_go]
u dst: :t3, imm: -1
label :enter_argc_go
u dst: :t1, a: :n, imm: 2, call: :trap_window
u a: :w, imm: 16, b: :n, val: %i[wrt alu int]
u a: :w, imm: 32, b: :sym, val: %i[wrt alu int]
u a: :w, imm: 48, b: :t3, val: %i[wrt alu int]
u dst: :n, imm: 3
u dst: :t0, imm: trap_no(:__fpga_op_argc), jmp: :trap_advance
# 罠 __fpga_op_enter_kw(aspec, argc)
label :enter_kw
u mem: :ld32, a: :ci, imm: L::CI_ARGC
u dst: :n, a: :mem
u mem: :ld8, a: :ci, imm: L::CI_N
u op: :bfx, dst: :t1, a: :mem, imm: 1 << 6 | 4
u dst: :t1, a: :t1, b: :n, imm: 2, call: :trap_window
u a: :w, imm: 16, b: :opa, val: %i[wrt alu int]
u a: :w, imm: 32, b: :n, val: %i[wrt alu int]
u dst: :n, imm: 2
u dst: :t0, imm: trap_no(:__fpga_op_enter_kw), jmp: :trap_advance

# --- 戻り
label :RETURN
u val: %i[rdx a], jmp: :return_op
label :RETSELF
u val: %i[rdx self], jmp: :return_op
# x の値を返す (return_op)。catch があるか、閉じると確保の要る env があれば罠
label :return_op
u mem: :ld32, a: :irep, imm: L::I_CLEN
u a: :mem, jmp: %i[nz return_trap]
u dst: :t0, a: :ci, call: :env_to_close
u a: :t0, jmp: %i[nz return_trap]
label :ret_pop                                            # 値 x を返す (ret)
u call: :cipop
u mem: :ld32, a: :ctx, imm: L::CTX_CIBASE
u op: :sub, a: :ci, b: :mem, jmp: %i[z ret_base]
u mem: :ld32, a: :ci, imm: L::CI_AI
u dst: :t5, a: :mem                                       # 保存した ai
u mem: :ld32, a: :ci, imm: L::CI_N                        # {n, cci, vis, cont}
u dst: :t6, a: :mem
u mem: :ld32, a: :ci, imm: L::CI_CDST
u dst: :dst, a: :mem
u dst: :w, a: :base
u dst: :t7, jmp: %i[nfw ret_from_ruby]                    # t7: 終わったフレームが firmware か
u dst: :t7, imm: 1
label :ret_from_ruby
u dst: :ci, a: :ci, imm: -L::CI_SIZE
u mem: :st32, a: :ctx, imm: L::CTX_CI, b: :ci
u call: :load_frame
u op: :andi, dst: :t4, a: :t6, imm: 0xFF                  # cont
u a: :t4, jmp: %i[nz ret_cont]
label :ret_value
u a: :dst, jmp: %i[nz ret_dst]
u a: :w, val: %i[wrx alu], jmp: :ret_ai
label :ret_dst
u op: :shl, dst: :t0, a: :dst, imm: 4
u a: :t0, b: :base, imm: -L::VALUE, val: %i[wrx alu]
label :ret_ai
u a: :t5, jmp: %i[nz ret_saved]
u jmp: %i[fw ret_next]
u mem: :st32, **img_store(:gc_arena_idx, :ai)             # R3: Ruby のフレームへ戻ったら arena を戻す
label :ret_next
u mem: :ld32, a: :ci, imm: L::CI_PC
u a: :mem, unit: :setpc, jmp: %i[fw ret_done]
u a: :t7, jmp: %i[nz jumped]                              # C の関数から Ruby へ: RETURN_IF_TASK_STOPPED
label :ret_done
u done: true

%i[ret_base].each do |name|
  label name
  u unit: :err, jmp: name
end
