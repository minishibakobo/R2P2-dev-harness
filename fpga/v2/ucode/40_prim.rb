# 特権の primitive (ref.rb の prim_call)。窓 w の受け手の所が結果の置き場、引数は w + 16 から。
# 入口では x に 1 つ目、y に 2 つ目の引数 (無ければごみ)、引数の数は opc。速い道 (30_call.rb の SSEND) は名前の表から直接ここへ来る。firmware しか呼ばないので、終わりに task の切り替えは見ない

label :do_prim
u jmp: %i[cbig prim_missing]                             # primitive は引数の配列やキーワードでは呼ばない
u a: :w, imm: 16, val: %i[rdx alu]
u a: :w, imm: 32, val: %i[rdy alu]
u table: :prim                                           # 番号は、引いたばかりの名前の表 (pt_look) から

label :prim_nil
u a: :w, val: %i[wrt alu nil], done: true
label :prim_int                                          # t1 を Integer で
u a: :w, b: :t1, val: %i[wrt alu int], done: true

{ __fpga_ld8: :ld8, __fpga_ld32: :ld32 }.each do |name, mem|
  label name
  u op: :sub, a: :xp, **k(L::MMIO_BASE), jmp: %i[geu prim_mmio]
  u mem: mem, a: :xp
  u a: :w, b: :mem, val: %i[wrt alu int], done: true
end
{ __fpga_st8: :st8, __fpga_st32: :st32 }.each do |name, mem|
  label name
  u op: :sub, a: :xp, **k(L::MMIO_BASE), jmp: %i[geu prim_mmio]
  u mem: mem, a: :xp, b: :yp, jmp: :prim_nil
end
label :prim_mmio
u unit: :err, jmp: :prim_mmio

label :__fpga_ldv
u a: :xp, val: %i[rdy alu]
u a: :w, val: %i[wry alu], done: true
label :__fpga_stv
u a: :xp, val: %i[wry alu], jmp: :prim_nil
%i[__fpga_addr __fpga_int].each { |name| label name }
u a: :w, b: :xp, val: %i[wrt alu int], done: true
label :__fpga_obj
u a: :w, b: :xp, val: %i[wrt alu obj], done: true
label :__fpga_tag
u a: :w, b: :xt, val: %i[wrt alu int], done: true
label :__fpga_mkval
u a: :w, b: :yp, val: %i[wrg alu], done: true
label :__fpga_hi
u op: :bfx, dst: :t1, a: :xp, imm: 32 << 6 | 32, jmp: :prim_int
label :__fpga_lo
u op: :bfx, dst: :t1, a: :xp, imm: 32 << 6, jmp: :prim_int
%i[and or xor].each do |op|
  label :"__fpga_#{op}"
  u op: op, dst: :t1, a: :xp, b: :yp, jmp: :prim_int
end
label :__fpga_shl
u dst: :t2, a: :yp, jmp: %i[nneg prim_left]
u op: :sub, dst: :t2, b: :t2
label :prim_right
u op: :sar, dst: :t1, a: :xp, b: :t2, jmp: :prim_int
label :__fpga_shr
u dst: :t2, a: :yp, jmp: %i[nneg prim_right]
u op: :sub, dst: :t2, b: :t2
label :prim_left
u op: :shl, dst: :t1, a: :xp, b: :t2, jmp: :prim_int
label :__fpga_clz
u op: :clz, dst: :t1, a: :xp, jmp: :prim_int
# C の % (符号は割られる数)。rite_v2_int の剰余 は floor なので、符号が違えば割る数を引く
label :__fpga_rem
u imm: 2, unit: :int
u dst: :t1, a: :int_q, jmp: %i[z prim_int]
u op: :xor, a: :t1, b: :xp, jmp: %i[nneg prim_int]
u op: :sub, dst: :t1, a: :t1, b: :yp, jmp: :prim_int

# 記憶の写し (dst, src, n): 重なっていても正しい (memmove)
label :__fpga_copy
u dst: :t0, a: :xp                                       # dst
u dst: :t1, a: :yp                                       # src
u a: :w, imm: 48, val: %i[rdy alu]
u dst: :t2, a: :yp, jmp: %i[z prim_nil]                  # n
u a: :t2, jmp: %i[neg prim_nil]
u op: :sub, dst: :t3, a: :t1, b: :stbase                 # 元が今の stack なら、中身は窓にある (env を閉じる、stack を伸ばす)
u op: :sub, dst: :t4, a: :stlim, b: :stbase
u dst: :t4, a: :t4, **k((L::STACK_RESERVE + 16) * L::VALUE)
u op: :sub, a: :t3, b: :t4, jmp: %i[ltu copy_stack]
label :copy_raw
u op: :sub, dst: :t3, a: :t0, b: :t1
u op: :sub, a: :t3, b: :t2, jmp: %i[ltu copy_back]       # src <= dst < src + n: 後ろから
label :copy_words                                        # 両方が 8 バイトに揃っている間は 8 バイトずつ
u op: :or, dst: :t3, a: :t0, b: :t1
u op: :and, a: :t3, imm: 7, jmp: %i[nz copy_byte]
label :copy_word
u a: :t2, imm: -8, jmp: %i[neg copy_tail]
u mem: :ld64, a: :t1
u mem: :st64, a: :t0, b: :mem
u dst: :t0, a: :t0, imm: 8
u dst: :t1, a: :t1, imm: 8
u dst: :t2, a: :t2, imm: -8, jmp: :copy_word
label :copy_tail
u a: :t2, jmp: %i[z prim_nil]
label :copy_byte
u mem: :ld8, a: :t1
u mem: :st8, a: :t0, b: :mem
u dst: :t0, a: :t0, imm: 1
u dst: :t1, a: :t1, imm: 1
u dst: :t2, a: :t2, imm: -1, jmp: %i[nz copy_byte]
u jmp: :prim_nil
label :copy_stack                                        # 値として写す (16 バイトずつでなければ、窓を空にしてから普通に)
u op: :or, dst: :t3, a: :t3, b: :t2
u op: :and, a: :t3, imm: 15, jmp: %i[nz copy_flush]
label :copy_value
u a: :t1, val: %i[rdy alu]
u a: :t0, val: %i[wry alu]
u dst: :t0, a: :t0, imm: 16
u dst: :t1, a: :t1, imm: 16
u dst: :t2, a: :t2, imm: -16, jmp: %i[nz copy_value]
u jmp: :prim_nil
label :copy_flush
u unit: :flush, jmp: :copy_raw
label :copy_back
u dst: :t0, a: :t0, b: :t2
u dst: :t1, a: :t1, b: :t2
label :copy_back_byte
u mem: :ld8, a: :t1, imm: -1
u mem: :st8, a: :t0, imm: -1, b: :mem
u dst: :t0, a: :t0, imm: -1
u dst: :t1, a: :t1, imm: -1
u dst: :t2, a: :t2, imm: -1, jmp: %i[nz copy_back_byte]
u jmp: :prim_nil

# 記憶を 1 バイトで埋める (dst, byte, n)
label :__fpga_fill
u dst: :t0, a: :xp
u op: :and, dst: :t1, a: :yp, imm: 0xFF
[8, 16, 32].each do |n|
  u op: :shl, dst: :t3, a: :t1, imm: n
  u op: :or, dst: :t1, a: :t1, b: :t3
end
u a: :w, imm: 48, val: %i[rdy alu]
u dst: :t2, a: :yp, jmp: %i[z prim_nil]
u a: :t2, jmp: %i[neg prim_nil]
u op: :sub, dst: :t3, a: :t0, b: :stbase                 # 今の stack なら (GC が使っていない所を nil に)、窓の中の物も
u op: :sub, dst: :t4, a: :stlim, b: :stbase
u dst: :t4, a: :t4, **k((L::STACK_RESERVE + 16) * L::VALUE)
u op: :sub, a: :t3, b: :t4, jmp: %i[ltu fill_flush]
label :fill_byte                                         # 8 バイトに揃うまでと、終わりの半端は 1 バイトずつ
u op: :and, a: :t0, imm: 7, jmp: %i[z fill_word]
label :fill_one
u mem: :st8, a: :t0, b: :t1
u dst: :t0, a: :t0, imm: 1
u dst: :t2, a: :t2, imm: -1, jmp: %i[nz fill_byte]
u jmp: :prim_nil
label :fill_word
u a: :t2, imm: -8, jmp: %i[neg fill_one]
u mem: :st64, a: :t0, b: :t1
u dst: :t0, a: :t0, imm: 8
u dst: :t2, a: :t2, imm: -8, jmp: %i[nz fill_word]
u jmp: :prim_nil

label :fill_flush
u unit: :flush, jmp: :fill_byte

label :__fpga_putc
u a: :xp, unit: :putc, jmp: :prim_nil
label :__fpga_mcache_clear
u unit: :mc_clear, jmp: :prim_nil
label :__fpga_mcache_clear_id
u a: :xp, unit: :mc_clear_id, jmp: :prim_nil
label :__fpga_halt
u unit: :halt, jmp: :__fpga_halt

label :__fpga_class_of
u jmp: %i[xnobj class_of_imm]
u mem: :ld32, a: :xp, imm: L::H_CLASS
u a: :w, b: :mem, val: %i[wrt alu obj], done: true
label :class_of_imm
u op: :shl, dst: :t0, a: :xt, imm: 2, jmp: :prim_core
label :__fpga_core
u op: :shl, dst: :t0, a: :xp, imm: 2
label :prim_core
u mem: :ld32, **img(:core_classes)
u mem: :ld32, a: :t0, b: :mem
u a: :w, b: :mem, val: %i[wrt alu obj], done: true
label :__fpga_image
u op: :shl, dst: :t0, a: :xp, imm: 2
u mem: :ld32, a: :t0
u a: :w, b: :mem, val: %i[wrt alu int], done: true

# 罠を起こしたフレーム (一番近い罠のフレームの 1 つ下) の ci を t7 に (trapped)
label :trapped
u dst: :t7, a: :ci
label :trapped_look
u mem: :ld8, a: :t7, imm: L::CI_CONT
u dst: :t7, a: :t7, imm: -L::CI_SIZE
u dst: :t6, a: :mem, jmp: %i[z trapped_look]             # CONT_NONE
u a: :t6, imm: -L::CONT_BOOT, jmp: %i[z trapped_look]
u a: :t6, imm: -L::CONT_RUN, jmp: %i[z trapped_look]
u ret: true

label :__fpga_reg
u call: :trapped
u op: :shl, dst: :t0, a: :xp, imm: 4
u mem: :ld32, a: :t7, imm: L::CI_STACK
u a: :mem, b: :t0, val: %i[rdy alu]
u a: :w, val: %i[wry alu], done: true
label :__fpga_setreg
u call: :trapped
u op: :shl, dst: :t0, a: :xp, imm: 4
u mem: :ld32, a: :t7, imm: L::CI_STACK
u a: :mem, b: :t0, val: %i[wry alu], jmp: :prim_nil
label :__fpga_ci
u call: :trapped
u dst: :t1, a: :t7, jmp: :prim_int
label :__fpga_mid
u call: :trapped
u mem: :ld32, a: :t7, imm: L::CI_MID
u a: :w, b: :mem, val: %i[wrt alu sym], done: true
label :__fpga_proc
u call: :trapped
u mem: :ld32, a: :t7, imm: L::CI_PROC
u dst: :t1, a: :mem, jmp: :prim_int
label :__fpga_irep
u call: :trapped
u mem: :ld32, a: :t7, imm: L::CI_PROC
u mem: :ld32, a: :mem, imm: L::P_BODY
u dst: :t1, a: :mem, jmp: :prim_int
label :__fpga_tclass
u call: :trapped
u mem: :ld32, a: :t7, imm: L::CI_U
u dst: :t1, a: :mem
u mem: :ld32, a: :t1, imm: L::H_FLAGS
u op: :and, dst: :t0, a: :mem, imm: 0xFF
u a: :t0, imm: -L::TT[:ENV], jmp: %i[nz tclass_go]
u mem: :ld32, a: :t1, imm: L::H_CLASS
u dst: :t1, a: :mem
label :tclass_go
u a: :w, b: :t1, val: %i[wrt alu obj], done: true

# 枠を 1 つ (obj_alloc)。速い道の条件 (obj_alloc_fast?) に合わなければ罠 __fpga_obj_alloc_core
label :__fpga_obj_alloc
u call: :alloc_ok
u a: :t0, jmp: %i[nz alloc_trap]
u op: :and, dst: :t1, a: :xp, imm: 0xFF
u dst: :t2, a: :yp, call: :alloc
u dst: :t1, a: :t3, jmp: :prim_int
# t0 が 0 なら速い道に乗る: stress が無く、負債が 0 を越えず、空いた枠があり、arena に 2 つ空きがある
label :alloc_ok
u mem: :ld32, **img(:gc_stress)
u dst: :t0, a: :mem, ret: :nz                            # stress の像は罠で (ref は数える。回路では使わない)
u dst: :t0, imm: 1
u mem: :ld32, **img(:gc_debt)                            # gc_debt は 2 語 (64bit の境界に揃わない)
u op: :shl, dst: :t4, a: :mem, imm: 32
u mem: :ld32, **img(:gc_debt_lo)
u op: :or, dst: :t4, a: :t4, b: :mem
u a: :t4, imm: 1, jmp: %i[z alloc_ok2]
u a: :t4, imm: 1, ret: :nneg
label :alloc_ok2
u mem: :ld32, **img(:gc_free_heaps)
u a: :mem, ret: :z
u mem: :ld32, **img(:gc_arena_idx)
u dst: :t4, a: :mem, imm: 2
u mem: :ld32, **img(:gc_arena_capa)
u op: :sub, a: :mem, b: :t4, ret: :ltu
u dst: :t0, ret: true
# t1 型、t2 クラス → t3 枠の番地。負債を数え、freelist から外し、live を数え、arena に積み、0 で埋めて見出しを書く
label :alloc
u mem: :ld32, **img(:gc_debt)
u op: :shl, dst: :t4, a: :mem, imm: 32
u mem: :ld32, **img(:gc_debt_lo)
u op: :or, dst: :t4, a: :t4, b: :mem
u dst: :t4, a: :t4, imm: 1
u mem: :st32, **img_store(:gc_debt_lo, :t4)
u op: :shr, dst: :t4, a: :t4, imm: 32
u mem: :st32, **img_store(:gc_debt, :t4)
u mem: :ld32, **img(:gc_free_heaps)
u dst: :t5, a: :mem                                      # page
u mem: :ld32, a: :t5, imm: L::HP_FREELIST
u dst: :t3, a: :mem
u mem: :ld32, a: :t3, imm: L::FREE_NEXT
u dst: :t4, a: :mem
u mem: :st32, a: :t5, imm: L::HP_FREELIST, b: :t4
u a: :t4, jmp: %i[nz alloc_live]
u mem: :ld32, a: :t5, imm: L::HP_FREE_NEXT
u dst: :t4, a: :mem
u mem: :st32, **img_store(:gc_free_heaps, :t4)
label :alloc_live
u mem: :ld32, **img(:gc_live)
u dst: :t4, a: :mem, imm: 1
u mem: :st32, **img_store(:gc_live, :t4)
u mem: :ld32, **img(:gc_arena_idx)
u dst: :t4, a: :mem
u op: :shl, dst: :t5, a: :t4, imm: 2
u mem: :ld32, **img(:gc_arena)
u dst: :t5, a: :t5, b: :mem
u mem: :st32, a: :t5, b: :t3
u dst: :t4, a: :t4, imm: 1
u mem: :st32, **img_store(:gc_arena_idx, :t4)
u mem: :ld32, **img(:gc_current_white_part)
u op: :shl, dst: :t4, a: :mem, imm: L::H_COLOR_SHIFT
u op: :or, dst: :t4, a: :t4, b: :t1
u op: :shl, dst: :t5, a: :t2, imm: 32
u op: :or, dst: :t4, a: :t4, b: :t5
u mem: :st64, a: :t3, imm: L::H_CLASS, b: :t4
(8...L::SLOT).step(8) { |at| u(mem: :st64, a: :t3, imm: at) }
u ret: true

# 番地 t7 から並ぶ t6 個 (A_EMBED まで) の配列を作る → t3 (new_array_fast)。速い道の条件は見てある
label :new_array
u mem: :ld32, **img(:core_classes)
u mem: :ld32, a: :mem, imm: L::CORE_ARRAY * L::WORD
u dst: :t2, a: :mem
u dst: :t1, imm: L::TT[:ARRAY], call: :alloc
u a: :t6, ret: :z
u op: :shl, dst: :t4, a: :t6, imm: 32
u op: :or, dst: :t4, a: :t4, imm: L::A_EMBED
u mem: :st64, a: :t3, imm: L::A_LEN, b: :t4
u dst: :t4, a: :t3, imm: L::A_EMBED_AT
u mem: :st32, a: :t3, imm: L::A_PTR, b: :t4
u a: :t7, val: %i[rdy alu]
u a: :t4, val: %i[wry alu]
u a: :t6, imm: -1, ret: :z
u a: :t7, imm: L::VALUE, val: %i[rdy alu]
u a: :t4, imm: L::VALUE, val: %i[wry alu], ret: true
{ ARRAY: %i[opb a16], ARRAY2: %i[opc b16] }.each do |name, (count, from)|
  label name
  u op: :sub, a: count, **k(L::A_EMBED + 1), jmp: %i[geu op_missing_restore]
  u call: :alloc_ok
  u a: :t0, jmp: %i[nz op_missing_restore]
  u dst: :t6, a: count
  u dst: :t7, a: :base, b: from, call: :new_array
  u a: :t3, val: %i[wrt a obj], jmp: %i[fw array_done]
  u mem: :st32, **img_store(:gc_arena_idx, :ai)
  u done: true
end
label :array_done
u done: true

# --- 巻き戻し。閉じると確保の要る env があれば罠 __fpga_unwind_close
{ __fpga_unwind: false, __fpga_unwind_ret: true }.each do |name, with_value|
  label name
  u dst: :t7, a: :xp                                     # 戻る ci
  u dst: :t6, a: :xp, imm: with_value ? 0 : L::CI_SIZE   # 見る一番下の ci
  u mem: :ld32, a: :ctx, imm: L::CTX_CI
  u dst: :t5, a: :mem
  label :"#{name}_env"
  u op: :sub, a: :t5, b: :t6, jmp: [:ltu, :"#{name}_pop"]
  u dst: :t0, a: :t5, call: :env_to_close
  u a: :t0, jmp: %i[nz unwind_trap]
  u dst: :t5, a: :t5, imm: -L::CI_SIZE, jmp: :"#{name}_env"
  label :"#{name}_pop"                                   # pop_to: 上の ci を cipop して ci を今のフレームに
  u op: :sub, a: :ci, b: :t7, jmp: [:z, :"#{name}_at"]
  u call: :cipop
  u dst: :ci, a: :ci, imm: -L::CI_SIZE, jmp: :"#{name}_pop"
  label :"#{name}_at"
  u mem: :st32, a: :ctx, imm: L::CTX_CI, b: :ci
  if with_value
    u call: :load_frame
    u call: :activation
    u a: :w, imm: 32, val: %i[rdx alu], jmp: :ret_pop    # 値は、降ろしたフレームの窓にまだある
  else
    u call: :load_frame
    u call: :activation
    u mem: :ld32, a: :irep, imm: L::I_ISEQ
    u a: :mem, b: :yp, unit: :setpc, jmp: %i[fw unwind_done]
    u mem: :st32, **img_store(:gc_arena_idx, :ai)
    label :unwind_done
    u done: true
  end
end
# 罠を呼ぶ窓: x、y、w の受け手から数えた primitive の窓の後ろ (above = a + n + 2)
label :prim_above                                        # t1 に above、link に a (今のフレームの何番目のレジスタか)
u op: :sub, dst: :link, a: :w, b: :base
u op: :shr, dst: :link, a: :link, imm: 4
u dst: :t1, a: :link, b: :opc, imm: 2
u call: :trap_window
u ret: true
label :unwind_trap
u call: :prim_above
u dst: :link
u dst: :cont2
u a: :w, imm: 16, val: %i[wrx alu]
u a: :w, imm: 32, val: %i[wry alu]
# 3 つ目: 値を返すか (見る一番下の ci が、戻る ci と同じなら値を返す方)
u op: :sub, a: :t7, b: :t6, jmp: %i[z unwind_kind_ret]
u a: :w, imm: 48, val: %i[wrt alu false], jmp: :unwind_trap_go
label :unwind_kind_ret
u a: :w, imm: 48, val: %i[wrt alu true]
label :unwind_trap_go
u dst: :n, imm: 3
u dst: :fcall
u dst: :ret_pc, a: :pcn
u dst: :t4, imm: L::CONT_ADVANCE
u dst: :t0, imm: trap_no(:__fpga_unwind_close), jmp: :trap_go
label :alloc_trap
u call: :prim_above
u op: :shl, dst: :link, a: :link, imm: 32
u dst: :cont2
u a: :w, imm: 16, val: %i[wrx alu]
u a: :w, imm: 32, val: %i[wry alu]
u dst: :n, imm: 2
u dst: :fcall
u dst: :ret_pc, a: :pcn
u dst: :t4, imm: L::CONT_VALUE
u dst: :t0, imm: trap_no(:__fpga_obj_alloc_core), jmp: :trap_go
