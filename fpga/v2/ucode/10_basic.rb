# 始まりと、レジスタだけで終わる命令
#
# レジスタの約束: base 今のフレームの R[0] の番地、ci、proc、irep、syms (今のフレーム)、ctx と stbase / stlim / cilim / cibase / cifast (今の context)、
# ai (今の活性化の arena の位置)、heap (像の終わり)。
# t0〜t7 と w (呼び出しの窓の番地)、sym、n (引数の数と CALL_KW)、ret_pc、dst、found、fcall、link は手順の間だけ

# 起動: 今の context の一番上の ci から続ける (番地 0)
label :start
u mem: :ld32, **img(:heap_start)
u dst: :heap, a: :mem
u call: :prim_table
u mem: :ld32, **img(:bop_redefined)                      # 書き直して、回路の控え (bopz) に入れる
u dst: :t0, a: :mem
u mem: :st32, **img_store(:bop_redefined, :t0)
u mem: :ld32, **img(:c)
u dst: :ctx, a: :mem
u call: :load_ctx
u mem: :ld32, a: :ctx, imm: L::CTX_CI
u dst: :ci, a: :mem
u call: :load_frame
u dst: :resumed, call: :activation
u mem: :ldc32, imm: L::CI_PC
u a: :mem, unit: :setpc
u done: true

# 名前 → primitive の番号の表 (回路の中) を、像の表 prims (mtable) から作る
label :prim_table
u mem: :ld32, **img(:prims)
u dst: :t0, a: :mem
u mem: :ld32, a: :t0, imm: L::MT_CAPA
u dst: :t1, a: :mem
u mem: :ld32, a: :t0, imm: L::MT_ROWS
u dst: :t0, a: :mem
label :prim_row
u mem: :ld32, a: :t0
u dst: :t2, a: :mem
u mem: :ld32, a: :t0, imm: 4
u dst: :t3, a: :mem
u op: :sub, a: :t2, **k(L::MT_EMPTY), jmp: %i[z prim_next]
u a: :t2, b: :t3, unit: :pt_fill
label :prim_next
u dst: :t0, a: :t0, imm: L::MT_ENTRY
u dst: :t1, a: :t1, imm: -1, jmp: %i[nz prim_row]
u ret: true

# context の境。stlim と cilim は、呼び出しの余り (STACK_RESERVE、CI_RESERVE) を引いた物で、stlim は速い道のためにさらに 16 個引く。
# cifast は、ci がこれより下なら、積んでも cilim にも深さの上限 (MRB_CALL_LEVEL_MAX) にも届かない所
label :load_ctx
u unit: :flush
u mem: :ld32, a: :ctx, imm: L::CTX_STBASE
u dst: :stbase, a: :mem
u mem: :ld32, a: :ctx, imm: L::CTX_STEND
u dst: :stlim, a: :mem
u op: :sub, a: :stlim, b: :stbase, unit: :wsize
u op: :sub, dst: :stlim, a: :stlim, **k((L::STACK_RESERVE + 16) * L::VALUE)
u mem: :ld32, a: :ctx, imm: L::CTX_CIEND
u dst: :cilim, a: :mem
u op: :sub, dst: :cilim, a: :cilim, **k((L::CI_RESERVE + 1) * L::CI_SIZE)
u mem: :ld32, a: :ctx, imm: L::CTX_CIBASE
u dst: :cibase, a: :mem
u dst: :cifast, a: :cibase, **k((L::MRB_CALL_LEVEL_MAX - 1) * L::CI_SIZE)
u mem: :ld32, a: :ctx, imm: L::CTX_FIB
u dst: :t3, a: :mem, jmp: %i[z ctx_fast]
u mem: :ld32, a: :t3, imm: L::H_FLAGS
u op: :bfx, a: :mem, imm: 1 << 6 | 12, jmp: %i[nz ctx_fast] # FIBER_BORROWED
u mem: :ld32, a: :ctx, imm: L::FIBER_CTX_BASE_LEVEL
u op: :shl, dst: :t3, a: :mem, imm: 6
u op: :sub, dst: :cifast, a: :cifast, b: :t3
label :ctx_fast
u op: :sub, a: :cilim, b: :cifast, ret: :geu
u dst: :cifast, a: :cilim, ret: true

# ci のフレームの proc、irep、syms、base (Ci.new)
label :load_frame
u mem: :ldc, imm: L::CI_STACK
u dst: :base, a: :memh, mem: :ldc32, imm: L::CI_PROC
u dst: :proc, a: :mem
label :load_irep # proc は済み
u mem: :ld32, a: :proc, imm: L::P_BODY
u dst: :irep, a: :mem, unit: :setfw
u mem: :ld32, a: :irep, imm: L::I_SYMS
u dst: :syms, a: :mem, ret: true

label :NOP
u done: true
label :MOVE
u val: %i[rdx b]
u val: %i[wrx a], done: true
label :LOADSELF
u val: %i[rdx self]
u val: %i[wrx a], done: true
label :LOADI8
u a: :opb, val: %i[wrt a int], done: true
label :LOADINEG
u op: :sub, b: :opb, val: %i[wrt a int], done: true
label :LOADI__1
u imm: -1, val: %i[wrt a int], done: true
8.times do |n|
  label :"LOADI_#{n}"
  u imm: n, val: %i[wrt a int], done: true
end
label :LOADI16
u a: :sb, val: %i[wrt a int], done: true
label :LOADI32
u a: :sbc, val: %i[wrt a int], done: true
label :LOADNIL
u val: %i[wrt a nil], done: true
label :LOADTRUE
u val: %i[wrt a true], done: true
label :LOADFALSE
u val: %i[wrt a false], done: true
label :LOADSYM
u mem: :ld32, a: :syms, b: :b4
u a: :mem, val: %i[wrt a sym], done: true

# pool: UNDEF の印は文字列 (nil) か、64bit に収まらない数 (罠)
label :LOADL
u mem: :ld32, a: :irep, imm: L::I_POOL
u a: :mem, b: :b16, val: %i[rdx alu]
u a: :xt, imm: -L::TAG_UNDEF, jmp: %i[z loadl_undef]
u val: %i[wrx a], done: true
label :loadl_undef
u a: :xp, jmp: %i[z loadl_big]
u val: %i[wrt a nil], done: true
label :loadl_big
u dst: :t1, call: :trap_window                           # 罠 __fpga_op_overflow(a, nil)
u dst: :t0, a: :opa
u a: :w, imm: 16, b: :t0, val: %i[wrt alu int]
u a: :w, imm: 32, val: %i[wrt alu nil]
u dst: :n, imm: 2
u dst: :t0, imm: trap_no(:__fpga_op_overflow), jmp: :trap_advance

# --- 飛ぶ命令。Ruby のフレームでは、飛んだ先で task の切り替えを見る
label :JMP
u a: :pcn, b: :sa, unit: :setpc, jmp: %i[look jumped]
u done: true
{ JMPIF: :xfalsy, JMPNOT: :xtruthy, JMPNIL: :xnnil }.each do |name, stay|
  label name
  u val: %i[rdx a]
  u a: :pcn, b: :sb, unit: :setpc, jmpq: [stay, :stay]
  u jmp: %i[look jumped]
  u done: true
end
label :stay
u done: true
# RETURN_IF_TASK_STOPPED (task_check): mrb->task.switching か、context が STOPPED。どちらも 0 と見たら、次に書かれるまで見ない (calm)
label :jumped
u mem: :ld32, **img(:task_switching)
u a: :mem, jmp: %i[nz task_maybe]
u mem: :ld32, a: :ctx, imm: L::CTX_STATUS
u a: :mem, imm: -L::TASK_STOPPED, jmp: %i[z task_maybe]
u unit: :calm, done: true

# --- 整数の演算。整数同士でないか、再定義されたか、桁があふれたら遅い道
label :ADD
u val: %i[rdx a]
u val: %i[rdy a1]
u op: :add, a: :xp, b: :yp, val: %i[wrt a int], jmpd: %i[badadd ADD_slow]
label :SUB
u val: %i[rdx a]
u val: %i[rdy a1]
u op: :sub, a: :xp, b: :yp, val: %i[wrt a int], jmpd: %i[badadd SUB_slow]
{ ADDI: %i[add opb], SUBI: %i[sub opb], ADDILV: %i[add opc], SUBILV: %i[sub opc] }.each do |name, (op, imm)|
  label name
  u val: %i[rdx a]
  u op: op, a: :xp, b: imm, val: %i[wrt a int], jmpd: [:xbadadd, :"#{name}_slow"]
end
{ MUL: 0, DIV: 1 }.each do |name, op| # rite_v2_int の op
  label name
  u val: %i[rdx a]
  u val: %i[rdy a1]
  u jmp: [:badint, :"#{name}_slow"]
  label :"#{name}_go"
  u imm: op, unit: :int
  u jmp: [:int_err, :"#{name}_over"]
  u a: :int_q, val: %i[wrt a int], done: true
end

# 送る名前の番号 (像の表 hw_syms、Image::HW_SYMS の並び) を t0 に
SYM_OF = { ADD: "+", SUB: "-", MUL: "*", DIV: "/", EQ: "==", LT: "<", LE: "<=", GT: ">", GE: ">=", GETIDX: "[]", SETIDX: "[]=" }.freeze
def sym_no(name) = Image::HW_SYMS.index(name) || raise(Ucode::Error, "no symbol #{name}")

# 整数の演算の近道は、どれか 1 つでも再定義されると回路が止める (bopz は語が 0 かだけを見る)。止まった後、この演算の bit (MRB_BOP_*) が
# 立っていなければ、手順で同じ計算をする。演算ごとの bit を回路に持つと約 500 LUT かかるので、再定義がある時だけの数 cycle と引き換えた
BOP = { ADD: 0, SUB: 1, MUL: 2, DIV: 3, LT: 5, LE: 6, GT: 7, GE: 8 }.freeze
# 整数でないか、この演算が再定義されていれば to へ
def int_again(name, to, y: true)
  u a: :xt, imm: -L::TAG_INT, jmp: [:nz, to]
  u a: :yt, imm: -L::TAG_INT, jmp: [:nz, to] if y
  u mem: :ld32, **img(:bop_redefined)
  u op: :and, a: :mem, imm: 1 << BOP.fetch(name), jmp: [:nz, to]
end
# 足し引きをやり直して R[a] へ。符号の合わない桁あふれは t2 & t3 の一番上の bit
def addsub_again(op, y)
  u op: op, dst: :t1, a: :xp, b: y
  u op: :xor, dst: :t2, a: :xp, b: :t1
  op == :add ? u(op: :xor, dst: :t3, a: :t1, b: y) : u(op: :xor, dst: :t3, a: :xp, b: y)
  u op: :and, a: :t2, b: :t3, jmp: %i[neg overflow]
  u a: :t1, val: %i[wrt a int], done: true
end
{ ADD: :add, SUB: :sub }.each do |name, op|
  label :"#{name}_again"
  int_again name, :send_op1
  addsub_again op, :yp
end
{ ADDI: [:ADD, :add, :opb, :imm_send], SUBI: [:SUB, :sub, :opb, :imm_send], ADDILV: [:ADD, :add, :opc, :ilv_send], SUBILV: [:SUB, :sub, :opc, :ilv_send] }.each do |name, (bop, op, y, to)|
  label :"#{name}_again"
  int_again bop, to, y: false
  addsub_again op, y
end
%i[MUL DIV LT GT LE GE].each do |name|
  label :"#{name}_again"
  int_again name, :send_op1
  u jmp: :"#{name}_go"
end

%i[ADD SUB].each do |name|                               # 整数同士なのに来たのは桁あふれ
  label :"#{name}_slow"
  u dst: :t0, imm: sym_no(SYM_OF[name]), jmp: [:badint, :"#{name}_again"]
  u jmp: :overflow
end
%i[MUL DIV].each do |name|
  label :"#{name}_slow"
  u dst: :t0, imm: sym_no(SYM_OF[name]), jmp: :"#{name}_again"
end
label :MUL_over
u dst: :t0, imm: sym_no("*"), jmp: :overflow
label :DIV_over
u dst: :t0, imm: sym_no("/")
u a: :yp, jmp: %i[nz overflow]
u dst: :t1, call: :trap_window                           # 罠 __fpga_op_zerodiv(a)
u dst: :t0, a: :opa
u a: :w, imm: 16, b: :t0, val: %i[wrt alu int]
u dst: :n, imm: 1
u dst: :t0, imm: trap_no(:__fpga_op_zerodiv), jmp: :trap_advance
{ ADDI: "+", SUBI: "-" }.each do |name, sym|
  label :"#{name}_slow"
  u dst: :t0, imm: sym_no(sym), jmp: [:xbadint, :"#{name}_again"]
  u jmp: :overflow
end
label :imm_send                                          # R[a+1] に即値を置いて送る
u a: :opb, val: %i[wrt a1 int], jmp: :send_op1
{ ADDILV: "+", SUBILV: "-" }.each do |name, sym|
  label :"#{name}_slow"
  u dst: :t0, imm: sym_no(sym), jmp: [:xbadint, :"#{name}_again"]
  u jmp: :overflow
end
label :ilv_send                                          # 作業の枠 R[b] から送り、結果を R[a] へ
u val: %i[wrx b]
u a: :opc, val: %i[wrt b1 int]
u dst: :w, a: :base, b: :b16
u dst: :dst, a: :opa, imm: 1, call: :load_opsym
u jmp: :dispatch
# 演算の命令の送り: R[a] に R[a+1] を引数にして (名前の番号は t0)
label :send_op1
u dst: :dst
u dst: :w, a: :base, b: :a16, call: :load_opsym
u jmp: :dispatch
label :load_opsym
u op: :shl, dst: :t0, a: :t0, imm: 2
u mem: :ld32, **img(:hw_syms)
u dst: :t0, a: :t0, b: :mem, mem: :ld32
u dst: :sym, a: :mem
u dst: :ret_pc, a: :pcn
u dst: :fcall, imm: 2
u dst: :n, imm: 1
u a: :w, imm: 32, val: %i[wrt alu nil], ret: true
# 桁あふれの罠 __fpga_op_overflow(a, 演算の名前)。t0 は名前の番号
label :overflow
u op: :shl, dst: :t0, a: :t0, imm: 2
u mem: :ld32, **img(:hw_syms)
u dst: :t0, a: :t0, b: :mem, mem: :ld32
u dst: :t3, a: :mem
u dst: :t1, call: :trap_window
u dst: :t0, a: :opa
u a: :w, imm: 16, b: :t0, val: %i[wrt alu int]
u a: :w, imm: 32, b: :t3, val: %i[wrt alu sym]
u dst: :n, imm: 2
u dst: :t0, imm: trap_no(:__fpga_op_overflow), jmp: :trap_advance

# --- 比較
{ LT: %i[lts xp yp], GT: %i[lts yp xp], LE: %i[ges yp xp], GE: %i[ges xp yp] }.each do |name, (cond, x, y)|
  label name
  u val: %i[rdx a]
  u val: %i[rdy a1]
  u jmp: [:badint, :"#{name}_slow"]
  label :"#{name}_go"
  u op: :sub, a: x, b: y, val: %i[wrb a], done: cond # 条件は値の口が true / false に書き、いつも次の命令へ
  label :"#{name}_slow"
  u dst: :t0, imm: sym_no(SYM_OF[name]), jmp: :"#{name}_again"
end
label :EQ
u val: %i[rdx a]
u val: %i[rdy a1]
u jmp: %i[badint EQ_slow]
u op: :sub, a: :xp, b: :yp, val: %i[wrb a], done: :z
# 整数同士でない ==: 再定義が無く (EQ_MASK、firmware は見ない)、Float でなければ、同じ物と即値は回路で答える
label :EQ_slow
u dst: :t0, imm: sym_no("==")
u jmp: %i[fw eq_same]
u mem: :ld32, **img(:bop_redefined)
u op: :and, a: :mem, **k(1 << 4 | 1 << (L::BOP_COUNT + 4) | 1 << L::BOP_SYMBOL_EQ_SLOT | L::BOP_NIL_TRUE_FALSE_EQ), jmp: %i[nz send_op1]
label :eq_same
u a: :xt, imm: -L::TAG_FLOAT, jmp: %i[z send_op1]
u jmp: %i[xobj eq_object]
u op: :sub, a: :xt, b: :yt, jmp: %i[nz eq_differ]
u op: :sub, a: :xp, b: :yp, jmp: %i[z eq_true]
label :eq_differ
u a: :xt, imm: -L::TAG_SYM, jmp: %i[z eq_false]
u a: :yt, imm: -L::TAG_OBJ, jmp: %i[z send_op1]
u a: :yt, imm: -L::TAG_FLOAT, jmp: %i[z send_op1]
label :eq_false
u val: %i[wrt a false], done: true
label :eq_true
u val: %i[wrt a true], done: true
label :eq_object                                         # 同じ物で、クラスが == を定義していない (CLASS_EQ_DEFINED)
u op: :sub, a: :xt, b: :yt, jmp: %i[nz send_op1]
u op: :sub, a: :xp, b: :yp, jmp: %i[nz send_op1]
u mem: :ld32, a: :xp, imm: L::H_CLASS
u mem: :ld32, a: :mem, imm: L::H_FLAGS
u op: :bfx, a: :mem, imm: 1 << 6 | 28, jmp: %i[nz send_op1]
u jmp: :eq_true

label :prim_missing
u unit: :err, jmp: :prim_missing
