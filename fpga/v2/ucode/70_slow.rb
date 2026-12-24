# 呼び出しと書きの、めったに通らない道

# --- write barrier (gc.c)。物 t7 に y の値を入れた後 (mrb_field_write_barrier_value)。t0〜t2 を使う
label :barrier_y
u a: :yt, imm: -L::TAG_OBJ, ret: :nz
u mem: :ld32, a: :t7, imm: L::H_FLAGS
u dst: :t2, a: :mem
u op: :bfx, dst: :t0, a: :t2, imm: 3 << 6 | L::H_COLOR_SHIFT
u a: :t0, imm: -L::GC_BLACK, ret: :nz
u mem: :ld32, a: :yp, imm: L::H_FLAGS
u dst: :t1, a: :mem
u op: :bfx, dst: :t0, a: :t1, imm: 3 << 6 | L::H_COLOR_SHIFT
u op: :andi, a: :t0, imm: L::GC_WHITES, ret: :z
u a: :t0, imm: -L::GC_RED, ret: :z
u mem: :ld32, **img(:gc_state)
u a: :mem, imm: -L::MRB_GC_STATE_MARK, jmp: %i[z barrier_gray]
u mem: :ld32, **img(:gc_generational)
u a: :mem, jmp: %i[nz barrier_gray]
u op: :andi, dst: :t2, a: :t2, imm: ~(7 << L::H_COLOR_SHIFT) # 入れ物を今の白に戻す
u mem: :ld32, **img(:gc_current_white_part)
u op: :shl, dst: :t0, a: :mem, imm: L::H_COLOR_SHIFT
u op: :or, dst: :t2, a: :t2, b: :t0
u mem: :st32, a: :t7, imm: L::H_FLAGS, b: :t2, ret: true
label :barrier_gray                                      # 値を灰色に (GC_GRAY は 0)
u op: :andi, dst: :t1, a: :t1, imm: ~(7 << L::H_COLOR_SHIFT)
u mem: :st32, a: :yp, imm: L::H_FLAGS, b: :t1
u op: :bfx, dst: :t2, a: :yp, imm: 32 << 6
label :gray_push                                         # t2 を gray stack に
u mem: :ld32, **img(:gc_gray_stack_top)
u dst: :t0, a: :mem
u a: :t0, imm: -L::MRB_GRAY_STACK_SIZE, jmp: %i[nneg gray_over]
u op: :shl, dst: :t1, a: :t0, imm: 2
u mem: :st32, a: :t1, imm: L::IMG.fetch(:gc_gray_stack) * L::WORD, b: :t2
u dst: :t0, a: :t0, imm: 1
u mem: :st32, **img_store(:gc_gray_stack_top, :t0), ret: true
label :gray_over
u dst: :t0, imm: 1
u mem: :st32, **img_store(:gc_gray_overflow, :t0), ret: true
# 物 t7 そのものを灰色に戻す (mrb_write_barrier)
label :barrier_obj
u mem: :ld32, a: :t7, imm: L::H_FLAGS
u dst: :t1, a: :mem
u op: :bfx, dst: :t0, a: :t1, imm: 3 << 6 | L::H_COLOR_SHIFT
u a: :t0, imm: -L::GC_BLACK, ret: :nz
u op: :andi, dst: :t1, a: :t1, imm: ~(7 << L::H_COLOR_SHIFT)
u mem: :st32, a: :t7, imm: L::H_FLAGS, b: :t1
u dst: :t2, a: :t7, jmp: :gray_push

# --- 配列に足す。x の物が Array か見て、違えば罠
label :ARYCAT                                            # R[a] に R[a+1] の中身を。どちらも Array で、容量が足りる時だけ
u val: %i[rdy a1]
u val: %i[rdx a]
u a: :yt, imm: -L::TAG_OBJ, jmp: %i[nz op_missing_restore]
u mem: :ld32, a: :yp, imm: L::H_FLAGS
u op: :andi, dst: :t0, a: :mem, imm: 0xFF
u a: :t0, imm: -L::TT[:ARRAY], jmp: %i[nz op_missing_restore]
u mem: :ld32, a: :yp, imm: L::A_LEN
u dst: :t6, a: :mem                                      # 数
u mem: :ld32, a: :yp, imm: L::A_PTR
u dst: :t5, a: :mem, call: :ary_room                     # 元
u a: :t0, jmp: %i[nz op_missing_restore]
u a: :t6, jmp: %i[z arycat_end]
label :arycat_copy
u a: :t5, val: %i[rdy alu]
u a: :t3, val: %i[wry alu]
u dst: :t5, a: :t5, imm: L::VALUE
u dst: :t3, a: :t3, imm: L::VALUE
u dst: :t6, a: :t6, imm: -1, jmp: %i[nz arycat_copy]
label :arycat_end
u mem: :st32, a: :xp, imm: L::A_LEN, b: :t4
u op: :bfx, dst: :t7, a: :xp, imm: 32 << 6, call: :barrier_obj
u jmp: %i[fw arycat_done]
u mem: :st32, **img_store(:gc_arena_idx, :ai)
label :arycat_done
u done: true
label :ARYPUSH                                           # R[a] に R[a+1..a+b] を
u val: %i[rdx a]
u dst: :t6, a: :opb, call: :ary_room
u a: :t0, jmp: %i[nz op_missing]
u mem: :st32, a: :xp, imm: L::A_LEN, b: :t4
u dst: :t5, a: :base, b: :a16, imm: L::VALUE
u op: :bfx, dst: :t7, a: :xp, imm: 32 << 6
u a: :t6, jmp: %i[z arycat_done]
label :arypush_next
u a: :t5, val: %i[rdy alu]
u a: :t3, val: %i[wry alu], call: :barrier_y
u dst: :t5, a: :t5, imm: L::VALUE
u dst: :t3, a: :t3, imm: L::VALUE
u dst: :t6, a: :t6, imm: -1, jmp: %i[nz arypush_next]
u done: true
# x が Array で、t6 個足しても容量に入るなら t0 = 0、t3 は足す所の番地、t4 は足した後の長さ
label :ary_room
u dst: :t0, imm: 1
u a: :xt, imm: -L::TAG_OBJ, ret: :nz
u mem: :ld32, a: :xp, imm: L::H_FLAGS
u op: :andi, dst: :t1, a: :mem, imm: 0xFF
u a: :t1, imm: -L::TT[:ARRAY], ret: :nz
u mem: :ld32, a: :xp, imm: L::A_LEN
u dst: :t3, a: :mem
u dst: :t4, a: :t3, b: :t6
u mem: :ld32, a: :xp, imm: L::A_CAPA
u op: :sub, a: :mem, b: :t4, ret: :ltu
u op: :shl, dst: :t3, a: :t3, imm: 4
u mem: :ld32, a: :xp, imm: L::A_PTR
u dst: :t3, a: :t3, b: :mem
u dst: :t0, ret: true

# --- 呼び出し
# 見つからない: method_missing(:名前, 引数...)。引数とブロックの枠を 1 つずらして前に名前を入れる
label :missing
u mem: :ld32, **img(:hw_syms)
u dst: :t0, a: :mem, imm: Image::HW_SYMS.index("method_missing") * L::WORD
u mem: :ld32, a: :t0
u dst: :t3, a: :mem
u op: :sub, a: :t3, b: :sym, jmp: %i[z missing_none]     # method_missing も無い (像が壊れている)
u op: :bfx, dst: :t0, a: :n, imm: ARGC
u op: :bfx, dst: :t1, a: :n, imm: KWBIT
u dst: :t0, a: :t0, b: :t1, imm: 1                       # ずらす数
u op: :shl, dst: :t1, a: :t0, imm: 4
u dst: :t1, a: :t1, b: :w
label :missing_shift
u a: :t1, val: %i[rdy alu]
u a: :t1, imm: L::VALUE, val: %i[wry alu]
u dst: :t1, a: :t1, imm: -L::VALUE
u dst: :t0, a: :t0, imm: -1, jmp: %i[nz missing_shift]
u a: :w, imm: L::VALUE, b: :sym, val: %i[wrt alu sym]
u dst: :sym, a: :t3
u dst: :n, a: :n, imm: 1
u dst: :fcall, imm: 1, jmp: :dispatch
label :missing_none
u unit: :err, jmp: :missing_none

# 呼び出しの窓の後ろに置く罠の窓: above = a + wlen + 2
label :call_above
u op: :sub, dst: :t1, a: :w, b: :base
u op: :shr, dst: :t1, a: :t1, imm: 4
u op: :bfx, dst: :t2, a: :n, imm: ARGC
u dst: :t1, a: :t1, b: :t2, imm: 2
u op: :bfx, dst: :t2, a: :n, imm: KWBIT
u dst: :t1, a: :t1, b: :t2
u call: :trap_window
u ret: true

# 可視性 (vm.c の L_SENDB_SYM)。self への呼び出しは見ない。演算の命令は、受け手が今の self なら見ない
label :visibility
u op: :andi, dst: :t6, a: :link, imm: 3
u a: :fcall, imm: -1, jmp: %i[z call_proc]
u val: %i[rdy self]
u a: :fcall, imm: -2, jmp: %i[nz vis_look]
u op: :sub, a: :xt, b: :yt, jmp: %i[nz vis_look]
u op: :sub, a: :xp, b: :yp, jmp: %i[z call_proc]
label :vis_look
u a: :t6, imm: -L::VIS_PRIVATE, jmp: %i[z vis_error]
u a: :yt, imm: -L::TAG_OBJ, jmp: %i[nz vis_imm]          # protected: 今の self が見つかったクラスの子か (mrb_obj_is_kind_of)
u mem: :ld32, a: :yp, imm: L::H_CLASS
u dst: :t0, a: :mem, jmp: :vis_kind
label :vis_imm
u op: :shl, dst: :t0, a: :yt, imm: 2
u mem: :ld32, a: :t0, b: :core
u dst: :t0, a: :mem
label :vis_kind
u mem: :ld32, a: :found, imm: L::C_MT
u dst: :t1, a: :mem
label :vis_up
u a: :t0, jmp: %i[z vis_error]
u op: :sub, a: :t0, b: :found, jmp: %i[z call_proc]
u a: :t1, jmp: %i[z vis_super]
u mem: :ld32, a: :t0, imm: L::C_MT
u op: :sub, a: :mem, b: :t1, jmp: %i[z call_proc]
label :vis_super
u mem: :ld32, a: :t0, imm: L::C_SUPER
u dst: :t0, a: :mem, jmp: :vis_up
label :vis_error                                          # 罠 __fpga_vis_error(a, 引数の数, 名前, private か)
u op: :sub, dst: :t0, a: :w, b: :base
u op: :shr, dst: :t5, a: :t0, imm: 4
u call: :call_above
u a: :w, imm: 16, b: :t5, val: %i[wrt alu int]
u op: :bfx, dst: :t5, a: :n, imm: ARGC
u a: :w, imm: 32, b: :t5, val: %i[wrt alu int]
u a: :w, imm: 48, b: :sym, val: %i[wrt alu sym]
u a: :t6, imm: -L::VIS_PRIVATE, jmp: %i[z vis_private]
u a: :w, imm: 64, val: %i[wrt alu false], jmp: :vis_trap
label :vis_private
u a: :w, imm: 64, val: %i[wrt alu true]
label :vis_trap
u dst: :n, imm: 4
u dst: :t0, imm: trap_no(:__fpga_vis_error), jmp: :trap_ret_pc

# 別名の Proc: 元の名前と、元の Proc の見つかったクラスで呼ぶ (MRB_PROC_RESOLVE_ALIAS、ci_set_alias_owner)
label :call_alias
u mem: :ld32, a: :t7, imm: L::P_BODY
u dst: :sym, a: :mem
u mem: :ld32, a: :t7, imm: L::P_UPPER
u dst: :link, a: :mem
u mem: :ld32, a: :t7, imm: L::P_TCLASS
u dst: :t0, a: :mem, jmp: %i[z alias_go]                  # owner
u mem: :ld32, a: :t0, imm: L::H_FLAGS
u dst: :t1, a: :mem
u op: :bfx, a: :t1, imm: 1 << 6 | 31, jmp: %i[z alias_origin]
label :alias_up                                           # MRB_CLASS_ORIGIN
u mem: :ld32, a: :t0, imm: L::C_SUPER
u dst: :t0, a: :mem
u mem: :ld32, a: :t0, imm: L::H_FLAGS
u dst: :t1, a: :mem
u op: :bfx, a: :t1, imm: 1 << 6 | 30, jmp: %i[z alias_up]
label :alias_origin
u op: :andi, dst: :t1, a: :t1, imm: 0xFF
u dst: :t2, a: :t0
u a: :t1, imm: -L::TT[:MODULE], jmp: %i[z alias_module]
u a: :t1, imm: -L::TT[:ICLASS], jmp: %i[nz alias_owner]
u mem: :ld32, a: :t0, imm: L::H_CLASS
u dst: :t2, a: :mem
label :alias_module                                       # 呼ぶクラスの祖先の中の、その module の iclass
u dst: :t3, a: :found
label :alias_look
u a: :t3, jmp: %i[z alias_absent]
u mem: :ld32, a: :t3, imm: L::H_FLAGS
u op: :andi, dst: :t4, a: :mem, imm: 0xFF
u a: :t4, imm: -L::TT[:ICLASS], jmp: %i[nz alias_next]
u mem: :ld32, a: :t3, imm: L::H_CLASS
u op: :sub, a: :mem, b: :t2, jmp: %i[z alias_iclass]
label :alias_next
u mem: :ld32, a: :t3, imm: L::C_SUPER
u dst: :t3, a: :mem, jmp: :alias_look
label :alias_iclass
u dst: :found, a: :t3, jmp: :alias_go
label :alias_absent
u a: :t1, imm: -L::TT[:MODULE], jmp: %i[z alias_go]       # module なら呼ぶクラスのまま
label :alias_owner
u dst: :found, a: :t0
label :alias_go
u call: :fpga_name
u op: :or, dst: :link, a: :link, b: :t7, jmp: :call_proc

# ci の深さが MRB_CALL_LEVEL_MAX に届くか (ci_level)。t0 が 0 でなければ深すぎる
label :level_check
u mem: :ld32, a: :ctx, imm: L::CTX_CIBASE
u op: :sub, dst: :t2, a: :ci, b: :mem
u op: :shr, dst: :t2, a: :t2, imm: 6
u mem: :ld32, a: :ctx, imm: L::CTX_FIB
u dst: :t3, a: :mem, jmp: %i[z level_go]
u mem: :ld32, a: :t3, imm: L::H_FLAGS
u op: :bfx, a: :mem, imm: 1 << 6 | 12, jmp: %i[nz level_go] # FIBER_BORROWED
u mem: :ld32, a: :ctx, imm: L::FIBER_CTX_BASE_LEVEL
u dst: :t2, a: :t2, b: :mem
label :level_go
u dst: :t0
u a: :t2, imm: 1 - L::MRB_CALL_LEVEL_MAX, ret: :neg
u dst: :t0, imm: 1, ret: true
label :call_deep                                          # 罠 __fpga_op_stack_err
u call: :call_above
u dst: :n
u dst: :t0, imm: trap_no(:__fpga_op_stack_err)
label :trap_ret_pc                                        # 次の命令へ進む罠で、戻る所が ret_pc の物
u dst: :fcall
u dst: :link
u dst: :cont2
u dst: :t4, **k(L::CONT_ADVANCE << 32), jmp: :trap_go

# attr: 引数の数が違う罠と、回路で扱えない時の罠 (続きは CONT_VALUE)
label :attr_argnum
u op: :bfx, dst: :t5, a: :n, imm: ARGC
u op: :bfx, dst: :t6, a: :n, imm: KWBIT
u dst: :t5, a: :t5, b: :t6
u dst: :t6, a: :t2, imm: -L::PROC_IVGET                   # 要る数 (読み 0、書き 1)
u call: :call_above
u a: :w, imm: 16, b: :t5, val: %i[wrt alu int]
u a: :w, imm: 32, b: :t6, val: %i[wrt alu int]
u a: :w, imm: 48, b: :t6, val: %i[wrt alu int]
u dst: :n, imm: 3
u dst: :t0, imm: trap_no(:__fpga_raise_argnum), jmp: :trap_ret_pc
label :attr_trap
u mem: :ld32, a: :t7, imm: L::P_BODY
u dst: :t5, a: :mem
u dst: :t0, a: :dst, imm: -1, jmp: %i[nneg attr_trap_dst]
u op: :sub, dst: :t0, a: :w, b: :base
u op: :shr, dst: :t0, a: :t0, imm: 4
label :attr_trap_dst
u op: :shl, dst: :link, a: :t0, imm: 32
u dst: :cont2
u a: :w, imm: L::VALUE, val: %i[rdy alu], call: :call_above
u a: :w, imm: 16, val: %i[wrx alu]
u a: :w, imm: 32, b: :t5, val: %i[wrt alu sym]
u dst: :fcall
u dst: :t4, **k(L::CONT_VALUE << 32)
u a: :n, jmp: %i[nz attr_trap_set]
u dst: :n, imm: 2
u dst: :t0, imm: trap_no(:__fpga_op_ivget), jmp: :trap_go
label :attr_trap_set
u a: :w, imm: 48, val: %i[wry alu]
u dst: :n, imm: 3
u dst: :t0, imm: trap_no(:__fpga_op_ivset), jmp: :trap_go

# --- stack と ci を伸ばす罠 __fpga_op_stack_extend(ctx, 要る値の数, 要る ci の数)。t1 は今の窓からの数、w は罠の窓
label :extend_args
u op: :sub, dst: :t2, a: :base, b: :stbase
u op: :shr, dst: :t2, a: :t2, imm: 4
u dst: :t2, a: :t2, b: :t1, imm: L::STACK_RESERVE
u a: :w, imm: 16, b: :ctx, val: %i[wrt alu int]
u a: :w, imm: 32, b: :t2, val: %i[wrt alu int]
u mem: :ld32, a: :ctx, imm: L::CTX_CIBASE
u op: :sub, dst: :t2, a: :ci, b: :mem
u op: :shr, dst: :t2, a: :t2, imm: 6
u dst: :t2, a: :t2, imm: 1 + L::CI_RESERVE
u a: :w, imm: 48, b: :t2, val: %i[wrt alu int]
u dst: :n, imm: 3
u dst: :t0, imm: trap_no(:__fpga_op_stack_extend), ret: true
label :call_extend                                        # 積んだフレームのため: fcall に残すレジスタの数。続きは CONT_ENTER
u op: :shl, dst: :t2, a: :fcall, imm: 4
u dst: :w, a: :base, b: :t2, call: :extend_args
u op: :shl, dst: :link, a: :fcall, imm: 32
u dst: :cont2
u dst: :fcall
u dst: :ret_pc, a: :iseq
u dst: :t4, **k(L::CONT_ENTER << 32), jmp: :trap_go
label :window_extend                                      # primitive の引数の配列のため (args_check): 伸ばしてからこの命令をやり直す
u dst: :t5, a: :t2
u dst: :t1, call: :trap_window                            # t2 は nregs + 1
u dst: :t1, a: :t2, b: :t5, imm: 3, call: :extend_args
u dst: :ret_pc, a: :pc0, jmp: :trap_ret_pc
label :splat_extend                                       # SEND の配列のため: 続きは CONT_BLKSEND
u dst: :t7, a: :n                                         # 配列の長さ
u op: :shl, dst: :t6, a: :t5, imm: 24
u op: :ori, dst: :n, a: :t6, imm: 15
u op: :sub, dst: :t0, a: :w, b: :base, call: :cont_words
u op: :shr, dst: :t3, a: :link, imm: 32                   # a
u dst: :t1, a: :t3, b: :t5, imm: 3, call: :trap_window
u dst: :t1, a: :t3, b: :t7, imm: 4, call: :extend_args
u dst: :t4, **k(L::CONT_BLKSEND << 32), jmp: :trap_go
