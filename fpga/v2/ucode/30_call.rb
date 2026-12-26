# 呼び出し、フレーム、戻り、罠 (ref.rb の send_op、dispatch、call_proc、push_frame、ret、trap_call)
#
# 呼び出しの約束: w 窓の先頭 (受け手の番地)、sym、n (引数の数 | CALL_KW = bit 24)、ret_pc、dst (結果を置く呼んだ側のレジスタ + 1、0 は受け手の所)、
# fcall (0 SEND、1 self へ、2 演算の命令)。link は見つかったメソッドの値 (下 2bit 可視性、bit 2 は名前が __fpga_ で始まる印)

ARGC = 24 << 6     # n の下 24bit (引数の数) を取る bfx
KWBIT = 1 << 6 | 24

# 一番多い形 (引数が 14 個まで、キーワードとブロックが無い、結果は R[a] へ) は、作業のレジスタを使わずに命令の operand から直に進む。
# 途中で合わない物に出会ったら :call_full で始めからやり直す (それまでに書いた物は、やり直しても同じ物)。
# x は受け手、t7 は Proc、mem は {P_BODY, P_FLAGS}
%i[SEND SEND0].each { |name| label name }                # SEND0 の opc は 0
u mem: :ld32, a: :syms, b: :b4, val: %i[rdx a], jmp: %i[cbig SEND_slow]
u dst: :sym, a: :mem
u mem: :ld32, a: :xp, val: %i[wrt n1 nil], jmp: %i[xnobj send_imm] # ブロックの枠を nil に
label :send_look
u a: :mem, unit: :mc_look
u op: :mov, dst: :t7, a: :mc_proc, mem: :ld64, imm: L::P_BODY, jmp: %i[mcodd call_full]
u dst: :w, a: :base, b: :a16
u op: :mov, dst: :found, a: :mc_found, mem: :stc32, imm: L::CI_PC, b: :pcn, jmp: :call_fast
%i[SSEND SSEND0].each { |name| label name }
u mem: :ld32, a: :syms, b: :b4, val: %i[rdx a1], jmp: %i[cbig SSEND_slow]
u dst: :sym, a: :mem, unit: :pt_look, val: %i[rdy a2]    # primitive は名前だけで決まるので、すぐ飛ぶ (引数は x と y に)
u dst: :w, a: :base, b: :a16, table: :prim
u val: %i[rdx self]
u mem: :ld32, a: :xp, val: %i[wrx a], jmp: %i[xnobj ssend_imm]
label :ssend_look
u a: :mem, unit: :mc_look, val: %i[wrt n1 nil]
u op: :mov, dst: :t7, a: :mc_proc, mem: :ld64, imm: L::P_BODY, jmp: %i[mcmiss call_full]
u op: :mov, dst: :found, a: :mc_found, mem: :stc32, imm: L::CI_PC, b: :pcn
label :call_fast
u op: :and, a: :meml, **k(L::PROC_ALIAS | 3), jmp: %i[nz call_attr_fast]
u op: :sub, a: :ci, b: :cifast, jmp: %i[geu call_fast_deep]
u op: :mov, dst: :t6, a: :memh, mem: :ld16, imm: L::I_NREGS, jmp: %i[fw call_fast_fw]
label :call_fast_go
u op: :shl, dst: :t1, a: :mem, imm: 4                    # 新しい窓の上に余りがあるか
u dst: :t1, a: :t1, b: :w
u op: :sub, a: :stlim, b: :t1, jmp: %i[ltu call_fast_low]
label :call_fast_push
u dst: :ci, a: :ci, imm: L::CI_SIZE, unit: :card          # 呼んだ側の枠を控える (CI_PC はもう書いた)
u op: :mov, dst: :irep, a: :t6, mem: :ld64, imm: L::I_ISEQ, unit: :setfw
u mem: :stc, dst: :base, a: :w, b: :memh, imm: L::CI_STACK
u a: :memh, unit: :setpc
u dst: :syms, a: :meml
u mem: :stc, a: :cn, b: :sym, imm: L::CI_N
u mem: :stc, dst: :proc, a: :t7, imm: L::CI_PROC
u mem: :stc, a: :found, b: :opc, imm: L::CI_U
u mem: :st32, a: :ctx, imm: L::CTX_CI, b: :ci
u mem: :ld32, a: :ctx, imm: L::CTX_SVARS                 # cipush: c->svars[ci - c->cibase] = NULL
u mem: :stc, a: :mem, imm: L::CI_CDST, jmp: %i[nz call_fast_svars] # ふつうは 0 なので、そのまま {CI_CDST, CI_CFCALL} の 0 に
label :call_fast_ai
u mem: :stc, imm: L::CI_AI, unit: :plain, jmp: %i[look jumped]
u done: true
label :call_fast_fw                                      # firmware から呼べるのは helper (名前が __fpga_) だけ。ほかは印が要る
u op: :and, a: :mc_val, imm: 4, jmp: %i[z call_full]
u jmp: :call_fast_go
# 余りが少ない時。余り (STACK_RESERVE、CI_RESERVE) は firmware のために空けてあるので、firmware から helper への呼び出しは見ない (call_check と同じ)
label :call_fast_deep
u jmp: %i[nfw call_full]
u op: :and, a: :mc_val, imm: 4, jmp: %i[z call_full]
u op: :mov, dst: :t6, a: :memh, mem: :ld16, imm: L::I_NREGS, jmp: :call_fast_go
label :call_fast_low
u jmp: %i[nfw call_full]
u op: :and, a: :mc_val, imm: 4, jmp: %i[z call_full]
u jmp: :call_fast_push
label :call_fast_svars
u dst: :t1, a: :mem
u mem: :stc, imm: L::CI_CDST
u op: :sub, dst: :t2, a: :ci, b: :cibase
u op: :shr, dst: :t2, a: :t2, imm: 4                     # ci の大きさ 64 を語 4 に
u dst: :t1, a: :t1, b: :t2
u mem: :st32, a: :t1, jmp: :call_fast_ai

# attr_reader で受け手が普通の物なら、iv の表を引くだけ
label :call_attr_fast
u op: :xor, dst: :t2, a: :meml, imm: L::PROC_IVGET
u op: :and, a: :t2, **k(L::PROC_ALIAS | 3), jmp: %i[nz call_full]
u op: :mov, dst: :t1, a: :memh
u op: :mov, a: :opc, jmp: %i[nz call_full]
u mem: :ld8, a: :xp, imm: L::H_FLAGS + 3
u a: :mem, jmp: %i[noiv call_full]
u call: :iv_row
u a: :t0, jmp: %i[z attr_fast_nil]
u a: :t0, imm: L::IV_VAL, val: %i[rdy alu]
u val: %i[wry a], jmp: %i[look jumped]
u done: true
label :attr_fast_nil
u val: %i[wrt a nil], jmp: %i[look jumped]
u done: true

# 全部の形に合う道へ: 呼び出しの約束のレジスタを揃えて引き直す
%i[send ssend].each do |k|          # 即値の受け手のクラスは、組み込みのクラスの表から
  label :"#{k}_imm"
  u op: :shl, dst: :t0, a: :xt, imm: 2
  u mem: :ld32, **img(:core_classes)
  u mem: :ld32, a: :t0, b: :mem, jmp: :"#{k}_look"
end
label :call_full
u dst: :fcall, imm: 1
%w[SSEND SSEND0].each { |n| u(a: :opnum, imm: -Ops::NAMES.index(n), jmp: %i[z call_full_go]) }
u dst: :fcall
label :call_full_go
u dst: :n, a: :opc
u dst: :w, a: :base, b: :a16
u dst: :ret_pc, a: :pcn, jmp: :dispatch0
label :SEND_slow                                         # 引数が 15 個以上 (配列) か、キーワードがある
u dst: :fcall
u dst: :found, jmp: :send_full
label :SSEND_slow
u dst: :fcall, imm: 1
u dst: :found, jmp: :send_self

# --- 引いて呼ぶ
label :dispatch0
u dst: :dst
label :dispatch
u a: :w, val: %i[rdx alu]
u mem: :ld32, a: :xp, jmp: %i[xnobj dispatch_imm]
u dst: :t0, a: :mem
label :dispatch_class
u a: :t0, unit: :mc_look
u dst: :link, a: :mc_val, jmp: %i[mcmiss search]
u dst: :found, a: :mc_found
label :call_entry
u op: :and, a: :link, imm: 3, jmp: %i[nz visibility]
label :call_proc
u op: :and, dst: :t7, a: :link, imm: -8
u mem: :ld32, a: :t7, imm: L::P_FLAGS
u dst: :t1, a: :mem
u op: :bfx, a: :t1, imm: 1 << 6 | 13, jmp: %i[nz call_alias]
u op: :and, dst: :t2, a: :t1, imm: 3, jmp: %i[nz call_attr]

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
u mem: :ld8, a: :yp, imm: L::H_FLAGS + 3
u a: :mem, imm: -L::TT[:PROC], jmp: %i[nz call_noblk]
u op: :bfx, dst: :t0, a: :yp, imm: 32 << 6
label :call_noblk
u jmp: %i[nfw call_level]
# 呼んだ側が firmware: C から VM を点けた (SKIP) か、名前で C の関数を呼んだ (DIRECT)。helper (__fpga_) は C の直接の呼び出しなので印は無い
u op: :sub, a: :t6, b: :heap, jmp: %i[ltu call_fw_fw]
u call: :activation_word
u dst: :ai, a: :t2
u dst: :t4, **k(L::CINFO_SKIP << 16)
u a: :fcall, imm: -3, jmp: %i[neg call_push]             # yield (3) は protect しない、4 はクラスを与えた印も
u op: :bfx, dst: :t5, a: :t5, imm: 31 << 6
label :call_given
u a: :fcall, imm: -4, jmp: %i[nz call_push]
u op: :or, dst: :t4, a: :t4, **k((L::CI_VISIBILITY_BREAK_BIT | L::CI_GIVEN_CLASS_BIT) << 8), jmp: :call_push
label :call_fw_fw
u op: :bfx, a: :link, imm: 1 << 6 | 2, jmp: %i[nz call_push]
u a: :fcall, imm: -3, jmp: %i[nneg call_given]
u call: :activation_word
u dst: :t4, **k(L::CINFO_DIRECT << 16), jmp: :call_push
# ci の深さ (MRB_CALL_LEVEL_MAX)。呼んだ側が Ruby の時だけ見る
label :call_level
u dst: :t1, a: :t0, call: :level_check
u a: :t0, jmp: %i[nz call_deep]
u dst: :t0, a: :t1
label :call_push
u call: :push
u op: :or, dst: :t1, a: :t5, b: :dst                    # 活性化の印も置き場所の指定も、渡したブロックも無ければ、普通の形
u op: :or, a: :t1, b: :t0, unit: :plain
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
label :frame_go                                          # 積んだフレームを頭から (取り出しの行き先は push が変えた)
u a: :resumed, jmp: %i[nz frame_resumed]
label :frame_start
u jmp: %i[look jumped]
u done: true

# attr_reader / attr_writer (attr_fast)。x に受け手、t2 に種類 (2 読み、3 書き)、t7 に Proc
label :call_attr
u op: :sub, dst: :t0, a: :t2, b: :n
u a: :t0, imm: -L::PROC_IVGET, jmp: %i[nz attr_argnum]
u jmp: %i[xnobj attr_trap]
u mem: :ld32, a: :xp, imm: L::H_FLAGS
u dst: :t6, a: :mem
u op: :and, dst: :t0, a: :t6, imm: 0xFF
u dst: :t0, a: :t0, imm: -L::TT[:OBJECT]
u op: :sub, a: :t0, **k(L::TT[:EXCEPTION] - L::TT[:OBJECT] + 1), jmp: %i[geu attr_trap]
u mem: :ld32, a: :t7, imm: L::P_BODY
u dst: :t1, a: :mem, call: :iv_row
u a: :n, jmp: %i[nz attr_write]
u a: :t0, jmp: %i[z attr_nil]
u a: :t0, imm: L::IV_VAL, val: %i[rdy alu]
label :attr_result                                       # y の値を結果の所へ
u a: :dst, jmp: %i[nz attr_dst]
u a: :w, val: %i[wry alu], jmp: :attr_end
label :attr_dst
u op: :shl, dst: :t0, a: :dst, imm: 4
u dst: :t0, a: :t0, imm: -L::VALUE
u a: :t0, b: :base, val: %i[wry alu]
label :attr_end
u dst: :resumed
u jmp: %i[look jumped]
u done: true
label :attr_nil
u unit: :setx, tag: :nil
u a: :dst, jmp: %i[nz attr_nil_dst]
u a: :w, val: %i[wrx alu], jmp: :attr_end
label :attr_nil_dst
u op: :shl, dst: :t0, a: :dst, imm: 4
u dst: :t0, a: :t0, imm: -L::VALUE
u a: :t0, b: :base, val: %i[wrx alu], jmp: :attr_end
label :attr_write
u op: :bfx, a: :t6, imm: 1 << 6 | 11, jmp: %i[nz attr_trap]
u a: :t0, jmp: %i[z attr_trap]
u a: :w, imm: L::VALUE, val: %i[rdy alu]
u a: :t0, imm: L::IV_VAL, val: %i[wry alu]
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
u dst: :t2, a: :t2, imm: -16 * L::VALUE                  # stlim が余計に引いた分
u op: :sub, a: :stlim, b: :t2, jmp: %i[ltu check_room_no]
u op: :sub, a: :cilim, b: :ci, jmp: %i[ltu check_room_no]
u dst: :t0, ret: true
label :check_room_no
u dst: :t0, imm: 1, ret: true

# CI_AI の語 (arena_idx + 1) | protect を t5 に。t2 は arena_idx
label :activation_word
u mem: :ld32, **img(:gc_arena_idx)
u dst: :t2, a: :mem
u dst: :t5, a: :t2, imm: 1
u op: :or, dst: :t5, a: :t5, **k(L::CI_AI_PROTECT), ret: true

# mrb_callinfo を 1 つ積む (write_ci)。来る時: t7 Proc、t6 irep、t0 blk、t4 見出しの {0, cci, vis, cont}、t5 CI_AI の語、found は target_class
label :push
u mem: :stc32, imm: L::CI_PC, b: :ret_pc
u dst: :ci, a: :ci, imm: L::CI_SIZE, unit: :card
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
u op: :shl, dst: :t3, a: :t3, imm: 24
u op: :or, dst: :t4, a: :t4, b: :t3
u mem: :stc, a: :t4, b: :sym, imm: L::CI_N
u mem: :stc, dst: :proc, a: :t7, b: :t0, imm: L::CI_PROC
u mem: :stc, a: :found, b: :t2, imm: L::CI_U
u mem: :stc, a: :dst, imm: L::CI_CDST
u mem: :stc, a: :t5, imm: L::CI_AI
u op: :mov, dst: :irep, a: :t6, mem: :ld64, imm: L::I_ISEQ, unit: :setfw
u mem: :stc, dst: :base, a: :w, b: :memh, imm: L::CI_STACK
u a: :memh, unit: :setpc
u dst: :syms, a: :meml
u mem: :st32, a: :ctx, imm: L::CTX_CI, b: :ci
u mem: :ld32, a: :ctx, imm: L::CTX_SVARS                 # cipush: c->svars[ci - c->cibase] = NULL
u dst: :t1, a: :mem, ret: :z
u op: :sub, dst: :t2, a: :ci, b: :cibase
u op: :shr, dst: :t2, a: :t2, imm: 4                     # ci の大きさ 64 を語 4 に
u dst: :t1, a: :t1, b: :t2
u mem: :st32, a: :t1, ret: true

# --- 探索 (method_owner、method_in)。来る時: t0 クラス、sym。cache に入れて call_entry へ (primitive なら do_prim へ)
label :search
u a: :sym, unit: :pt_look                                # 特権の primitive か
u jmp: %i[prim do_prim]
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
u dst: :t1, a: :mem                                      # 像の中の名前は 4 バイト境界にある
u op: :and, a: :t1, imm: 3, jmp: %i[nz fpga_name_bytes]
u mem: :ld32, a: :t1
u op: :sub, a: :mem, **k("__fp".unpack1("N")), ret: :nz
u mem: :ld32, a: :t1, imm: 4
u op: :shr, dst: :t1, a: :mem, imm: 8
u op: :sub, a: :t1, **k("\0ga_".unpack1("N")), ret: :nz
u dst: :t7, imm: 4, ret: true
label :fpga_name_bytes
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
u mem: :ld32, **img(:core_classes)
u mem: :ld32, a: :t0, b: :mem
u dst: :t0, a: :mem, jmp: :dispatch_class

# --- ENTER。必須の引数だけ (7 個まで) で、数が合い、キーワードが無い形は、並べ直さない
label :ENTER
u op: :and, a: :opa, **k(1 << 23 | 0b11 << 21 | (1 << 18) - 1 & ~1), jmp: %i[nz enter_any] # noblock、m1 の上 2 bit、o、r、m2、k、kd
u mem: :ldc8, imm: L::CI_N
u op: :bfx, dst: :sym, a: :opa, imm: 5 << 6 | 18
u op: :xor, a: :mem, b: :sym, jmp: %i[nz enter_any]
u dst: :t0, a: :sym, imm: 2                               # ブロックの後ろを nlocals まで nil
label :enter_clear
u mem: :ld16, a: :irep, imm: L::I_NLOCALS
u op: :shl, dst: :t1, a: :t0, imm: 4
u op: :sub, a: :mem, b: :t0, unit: :count, jmp: %i[z enter_end]
u op: :sub, a: :t0, b: :mem, jmp: %i[ges enter_end]
u dst: :t0, a: :t1, b: :base
u dst: :t0, a: :t0, imm: -L::VALUE
label :clear_loop                                         # 番地は、足した後の t0
u op: :add, dst: :t0, a: :t0, b: :imm, imm: L::VALUE, val: %i[wrt alu nil], jmp: %i[more clear_loop]
label :enter_end
u done: true

label :enter_any
u op: :bfx, dst: :t0, a: :opa, imm: 1 << 6 | 23           # noblock (&nil)
u op: :bfx, dst: :t1, a: :opa, imm: 6 << 6 | 1            # k と kd
u op: :or, a: :t0, b: :t1, jmp: %i[nz enter_kw]
u mem: :ldc8, imm: L::CI_N
u op: :and, a: :mem, imm: L::CI_KW_BIT, jmp: %i[nz enter_kw]
u mem: :ldc32, imm: L::CI_ARGC
u dst: :n, a: :mem                                        # argc
u op: :bfx, dst: :sym, a: :opa, imm: 5 << 6 | 18          # m1
u op: :bfx, a: :opa, imm: 11 << 6 | 7, jmp: %i[nz enter_args] # o、r、m2
u op: :sub, a: :n, b: :sym, jmp: %i[nz enter_args]
u dst: :t0, a: :sym, imm: 2, jmp: :enter_clear

# 並べ直す道 (enter_args)。n 渡された数、sym m1、found o、dst r、cont2 m2 (後ろの必須)、link m1 + o、w m1 + o + r (後ろの必須を置いたら足す)、
# ret_pc 引数の並びの番地
label :enter_args
u op: :bfx, dst: :found, a: :opa, imm: 5 << 6 | 13
u op: :bfx, dst: :dst, a: :opa, imm: 1 << 6 | 12
u op: :bfx, dst: :cont2, a: :opa, imm: 5 << 6 | 7
u dst: :link, a: :sym, b: :found
u dst: :w, a: :link, b: :dst
u dst: :ret_pc, a: :base, imm: L::VALUE
u op: :shl, dst: :t0, a: :n, imm: 4                       # ブロックは x に
u a: :t0, b: :ret_pc, val: %i[rdx alu]
u mem: :ld32, a: :proc, imm: L::P_FLAGS
u op: :bfx, a: :mem, imm: 1 << 6 | 8, jmp: %i[z enter_loose]
u dst: :t0, a: :sym, b: :cont2                            # strict: 足りないか、*rest が無くて多い
u op: :sub, a: :n, b: :t0, jmp: %i[ltu enter_argc]
u a: :dst, jmp: %i[nz enter_rest]
u dst: :t0, a: :link, b: :cont2
u op: :sub, a: :t0, b: :n, jmp: %i[ltu enter_argc]
u jmp: :enter_rest
label :enter_loose                                        # ブロック: 引数が 1 つの配列なら広げる
u dst: :t0, a: :w, b: :cont2
u op: :sub, a: :t0, **k(2), jmp: %i[ltu enter_rest]
u a: :n, imm: -1, jmp: %i[nz enter_rest]
u a: :ret_pc, val: %i[rdy alu]
u a: :yt, imm: -L::TAG_OBJ, jmp: %i[nz enter_rest]
u mem: :ld32, a: :yp, imm: L::H_FLAGS
u op: :and, dst: :t0, a: :mem, imm: 0xFF
u a: :t0, imm: -L::TT[:ARRAY], jmp: %i[nz enter_rest]
u mem: :ld32, a: :yp, imm: L::A_LEN
u dst: :n, a: :mem
u mem: :ld32, a: :yp, imm: L::A_PTR
u dst: :ret_pc, a: :mem
label :enter_rest                                         # *rest の配列を回路が作れるか。始める前に決める
u a: :dst, jmp: %i[z enter_place]
u op: :sub, dst: :t6, a: :n, b: :link
u op: :sub, dst: :t6, a: :t6, b: :cont2, jmp: %i[nneg enter_rest_n]
u dst: :t6
label :enter_rest_n
u op: :sub, a: :t6, **k(L::A_EMBED + 1), jmp: %i[geu enter_kw]
u call: :alloc_ok
u a: :t0, jmp: %i[nz enter_kw]
u op: :shl, dst: :t7, a: :link, imm: 4
u dst: :t7, a: :t7, b: :ret_pc, call: :new_array
u dst: :dst, a: :t3
label :enter_place                                        # 前の m1 + o 個を R[1] から (足りなければ nil)
u dst: :t2, a: :n
u a: :cont2, jmp: %i[nz enter_post]
label :enter_front                                        # t2 は前に置く引数の数
u dst: :t0, a: :base, imm: L::VALUE
u dst: :t1, a: :link, jmp: %i[z enter_placed]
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
u op: :shl, dst: :t1, a: :cont2, imm: 4                   # 後ろの必須は、もう置いてある
u dst: :t0, a: :t0, b: :t1
u dst: :w, a: :w, b: :cont2
u a: :t0, val: %i[wrx alu]
u dst: :t3, a: :w                                         # ci->n (15 で止まる) と引数の枠の数
u op: :sub, a: :w, **k(15), jmp: %i[ltu enter_n]
u dst: :t3, imm: 15
label :enter_n
u mem: :st8, a: :ci, imm: L::CI_N, b: :t3
u mem: :st32, a: :ci, imm: L::CI_ARGC, b: :w
u op: :sub, dst: :t1, a: :n, b: :sym
u op: :sub, dst: :t1, a: :t1, b: :cont2, jmp: %i[nneg enter_skip] # 渡された省略可能の数だけ、初期値の JMP (3 バイト) を飛ばす
u dst: :t1
label :enter_skip
u op: :sub, a: :found, b: :t1, jmp: %i[ges enter_skip_go]
u dst: :t1, a: :found
label :enter_skip_go
u a: :t1, jmp: %i[z enter_locals]
u op: :shl, dst: :t2, a: :t1, imm: 1
u dst: :t1, a: :t1, b: :t2
u a: :t1, b: :pcn, unit: :setpc
label :enter_locals
u dst: :t0, a: :w, imm: 2, jmp: :enter_clear
# 後ろの必須 m2 個を R[1 + w] から。渡された引数の後ろの t4 個で、残りは nil。同じ stack の中で動くので、行き先が上なら後ろから
label :enter_post
u a: :dst, jmp: %i[nz enter_post_n]                       # *rest が無ければ、余りの引数は捨てる
u dst: :t0, a: :link, b: :cont2
u op: :sub, a: :t2, b: :t0, jmp: %i[ltu enter_post_n]
u dst: :t2, a: :t0
label :enter_post_n
u dst: :t4, a: :cont2
u op: :sub, dst: :t1, a: :t2, b: :sym                     # m1 の後ろに残る数
u op: :sub, a: :t1, b: :cont2, jmp: %i[ges enter_post_go]
u dst: :t4, a: :t1, jmp: %i[nneg enter_post_go]
u dst: :t4
label :enter_post_go
u op: :sub, dst: :t2, a: :t2, b: :t4                      # 前に置く数
u op: :shl, dst: :t5, a: :t2, imm: 4
u dst: :t5, a: :t5, b: :ret_pc                            # 元
u op: :shl, dst: :t6, a: :w, imm: 4
u dst: :t6, a: :t6, b: :base, imm: L::VALUE               # 先
u op: :shl, dst: :t7, a: :t4, imm: 4
u op: :sub, dst: :t0, a: :cont2, b: :t4, jmp: %i[z enter_post_copy]
u dst: :t1, a: :t6, b: :t7
label :enter_post_nil
u a: :t1, val: %i[wrt alu nil]
u dst: :t1, a: :t1, imm: L::VALUE
u dst: :t0, a: :t0, imm: -1, jmp: %i[nz enter_post_nil]
label :enter_post_copy
u a: :t4, jmp: %i[z enter_front]
u op: :sub, a: :t5, b: :t6, jmp: %i[ltu enter_post_down]
label :enter_post_up
u a: :t5, val: %i[rdy alu]
u a: :t6, val: %i[wry alu]
u dst: :t5, a: :t5, imm: L::VALUE
u dst: :t6, a: :t6, imm: L::VALUE
u dst: :t4, a: :t4, imm: -1, jmp: %i[nz enter_post_up]
u jmp: :enter_front
label :enter_post_down
u dst: :t5, a: :t5, b: :t7
u dst: :t6, a: :t6, b: :t7
label :enter_post_back
u dst: :t5, a: :t5, imm: -L::VALUE
u dst: :t6, a: :t6, imm: -L::VALUE
u a: :t5, val: %i[rdy alu]
u a: :t6, val: %i[wry alu]
u dst: :t4, a: :t4, imm: -1, jmp: %i[nz enter_post_back]
u jmp: :enter_front

# 罠 __fpga_op_argc(argc, 必須の数, 上限か -1)
label :enter_argc
u dst: :sym, a: :sym, b: :cont2
u dst: :t3, a: :link, b: :cont2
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
u mem: :ldc32, imm: L::CI_ARGC
u dst: :n, a: :mem
u mem: :ldc8, imm: L::CI_N
u op: :bfx, dst: :t1, a: :mem, imm: 1 << 6 | 4
u dst: :t1, a: :t1, b: :n, imm: 2, call: :trap_window
u dst: :t0, a: :opa
u a: :w, imm: 16, b: :t0, val: %i[wrt alu int]
u a: :w, imm: 32, b: :n, val: %i[wrt alu int]
u dst: :n, imm: 2
u dst: :t0, imm: trap_no(:__fpga_op_enter_kw), jmp: :trap_advance

# --- 戻り
label :RETURN
u val: %i[rdx a], mem: :ld32, a: :irep, imm: L::I_CLEN, jmp: %i[nocard return_far]
label :return_near                                        # 控えから戻る。catch があれば (ensure) 遅い道
u a: :mem, jmp: %i[nz return_far]
u dst: :ci, a: :ci, imm: -L::CI_SIZE, val: %i[wrx self], unit: :back, jmp: %i[fw return_near_fw] # 値は終わった枠の R[0] へ
u mem: :st32, a: :ctx, imm: L::CTX_CI, b: :ci, dst: :base, unit: :fill
u mem: :st32, **img_store(:gc_arena_idx, :ai), dst: :proc, unit: :fill # R3: Ruby のフレームへ戻ったら arena を戻す
u dst: :irep, unit: :fill
u dst: :syms, unit: :fill, done: true
label :return_near_fw
u mem: :st32, a: :ctx, imm: L::CTX_CI, b: :ci, dst: :base, unit: :fill
u dst: :proc, unit: :fill
u dst: :irep, unit: :fill
u dst: :syms, unit: :fill, jmp: %i[fw ret_done]
u mem: :st32, **img_store(:gc_arena_idx, :ai), jmp: %i[look jumped] # C の関数から Ruby へ: RETURN_IF_TASK_STOPPED
u done: true
label :RETSELF
u val: %i[rdx self], jmp: :return_op
# x の値を返す (return_op)。控えが無くても一番多い形 (return_far): env も catch も渡したブロックも無く、一番下のフレームでなく、続き、置き場所、活性化の印が無い。
# 合わなければ :ret_any (まだ何も書いていない)
label :return_op
u mem: :ld32, a: :irep, imm: L::I_CLEN, jmp: %i[nocard return_far]
u jmp: :return_near
label :return_far
u mem: :ldc, imm: L::CI_U
u op: :mov, dst: :t1, a: :memh, mem: :ld8, imm: L::H_FLAGS + 3, jmp: %i[z ret_any]
u a: :mem, imm: -L::TT[:ENV], jmp: %i[z ret_any]
u mem: :ld32, a: :irep, imm: L::I_CLEN
u a: :mem, mem: :ldc, imm: L::CI_PROC, jmp: %i[nz ret_any], op: :mov
u a: :meml, mem: :ldc, imm: L::CI_N, jmp: %i[nz ret_any], op: :mov
u op: :and, dst: :t6, a: :memh, imm: 0xFF
u mem: :ldc, imm: L::CI_CDST
u op: :or, dst: :t6, a: :t6, b: :memh, mem: :ldc, imm: L::CI_AI
u op: :or, a: :t6, b: :memh, jmp: %i[nz ret_odd]
u op: :sub, a: :ci, b: :cibase, jmp: %i[z ret_any]
u dst: :ci, a: :ci, imm: -L::CI_SIZE, unit: :pop
u mem: :st32, a: :ctx, imm: L::CTX_CI, b: :ci
u mem: :ldc, imm: L::CI_STACK
u dst: :base, a: :memh, val: %i[wrx self]                # 値は終わったフレームの R[0] (呼んだ側の R[a]) へ
u a: :meml, unit: :setpc
u mem: :ldc32, imm: L::CI_PROC
u op: :mov, dst: :proc, a: :mem, mem: :ld32, imm: L::P_BODY
u op: :mov, dst: :irep, a: :mem, mem: :ld32, imm: L::I_SYMS, unit: :setfw, jmp: %i[fw ret_from_fw]
u dst: :syms, a: :mem
u mem: :st32, **img_store(:gc_arena_idx, :ai)            # R3: Ruby のフレームへ戻ったら arena を戻す
u done: true
label :ret_from_fw
u dst: :syms, a: :mem
u jmp: %i[fw ret_done]
u mem: :st32, **img_store(:gc_arena_idx, :ai)
u jmp: %i[look jumped]                                     # C の関数から Ruby へ: RETURN_IF_TASK_STOPPED
u done: true

# 罠の戻り (CONT_ADVANCE。値は捨てる): env も catch も無いのは見た。罠はブロックも置き場所の指定も活性化の印も持たないので、呼んだ側の控えがあれば、それで戻る
label :ret_odd
u mem: :ldc8, imm: L::CI_CONT
u a: :mem, imm: -L::CONT_ADVANCE, jmp: %i[nz ret_any]
u mem: :ldc32, imm: L::CI_CFCALL, unit: :plain
u dst: :t1, a: :mem, jmp: %i[nocard ret_any]
u dst: :ci, a: :ci, imm: -L::CI_SIZE, unit: :back
u mem: :st32, a: :ctx, imm: L::CTX_CI, b: :ci, dst: :base, unit: :fill
u dst: :proc, unit: :fill
u dst: :irep, unit: :fill
u dst: :syms, unit: :fill, jmp: %i[fw ret_done]
u a: :t1, jmp: %i[z ret_done]
u mem: :st32, **img_store(:gc_arena_idx, :ai), done: true # R2

label :ret_any
u mem: :ld32, a: :irep, imm: L::I_CLEN
u a: :mem, jmp: %i[nz return_trap]
u dst: :t0, a: :ci, call: :env_to_close
u a: :t0, jmp: %i[nz return_trap]
label :ret_pop                                            # 値 x を返す (ret)
u call: :cipop
u op: :sub, a: :ci, b: :cibase, jmp: %i[z ret_base]
u mem: :ldc32, imm: L::CI_AI
u dst: :t5, a: :mem                                       # 保存した ai
u mem: :ldc32, imm: L::CI_N                               # {n, cci, vis, cont}
u dst: :t6, a: :mem
u mem: :ldc32, imm: L::CI_CDST
u dst: :dst, a: :mem
u dst: :w, a: :base
u dst: :t7, jmp: %i[nfw ret_from_ruby]                    # t7: 終わったフレームが firmware か
u dst: :t7, imm: 1
label :ret_from_ruby
u dst: :ci, a: :ci, imm: -L::CI_SIZE, unit: :pop
u mem: :st32, a: :ctx, imm: L::CTX_CI, b: :ci
u call: :load_frame
u op: :and, dst: :t4, a: :t6, imm: 0xFF                   # cont
u a: :t4, jmp: %i[nz ret_cont]
label :ret_value
u a: :dst, jmp: %i[nz ret_dst]
u a: :w, val: %i[wrx alu], jmp: :ret_ai
label :ret_dst
u op: :shl, dst: :t0, a: :dst, imm: 4
u dst: :t0, a: :t0, imm: -L::VALUE
u a: :t0, b: :base, val: %i[wrx alu]
label :ret_ai
u a: :t5, jmp: %i[nz ret_saved]
u jmp: %i[fw ret_next]
u mem: :st32, **img_store(:gc_arena_idx, :ai)             # R3: Ruby のフレームへ戻ったら arena を戻す
label :ret_next
u mem: :ldc32, imm: L::CI_PC
u a: :mem, unit: :setpc, jmp: %i[fw ret_done]
u a: :t7, jmp: %i[z ret_done]
u jmp: %i[look jumped]                                    # C の関数から Ruby へ: RETURN_IF_TASK_STOPPED
label :ret_done
u done: true
