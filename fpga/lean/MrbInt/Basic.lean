/-
mruby 4.1.1 の Integer (MRB_INT64、MRB_USE_BIGINT 無し) の演算を C から写したもの。

写し元は定義ごとに `-- C: <file> <関数か CASE(OP_...)>` で書く。C の `mrb_int` は `BitVec 64`、
C の符号付きの `/` `%` (0 側に丸める) は `BitVec.sdiv` / `BitVec.srem`、符号付きの `>>` は算術シフト
(`BitVec.sshiftRight'`。C では処理系定義だが、mruby が対象にする処理系は全部こう動く) に写す。
例外は `Except Err I64` の `.error` にする。
-/
namespace MrbInt

/-- C の `mrb_int` (MRB_INT64)。 -/
abbrev I64 := BitVec 64

/-- 整数の演算が上げる例外。 -/
inductive Err where
  /-- `mrb_int_overflow` (E_RANGE_ERROR)。 -/
  | rangeError
  /-- `mrb_int_zerodiv` (E_ZERODIV_ERROR)。 -/
  | zeroDivision
  deriving DecidableEq, Repr

/-- 演算の結果。値か例外。 -/
abbrev Result := Except Err I64

instance : DecidableEq Result := fun a b =>
  match a, b with
  | .ok x, .ok y => if h : x = y then isTrue (by rw [h]) else isFalse (by intro e; cases e; exact h rfl)
  | .error x, .error y => if h : x = y then isTrue (by rw [h]) else isFalse (by intro e; cases e; exact h rfl)
  | .ok _, .error _ => isFalse (by intro e; cases e)
  | .error _, .ok _ => isFalse (by intro e; cases e)

-- C: include/mruby.h MRB_INT_MIN
def intMin : I64 := 0x8000000000000000#64
-- C: include/mruby.h MRB_INT_MAX
def intMax : I64 := 0x7fffffffffffffff#64

/-- 数学の整数が 64bit の符号付きに入る。 -/
def InRange (n : Int) : Prop := -2 ^ 63 ≤ n ∧ n < 2 ^ 63

instance (n : Int) : Decidable (InRange n) := by unfold InRange; infer_instance

/-! ## 加減乗 -/

-- C: include/mruby/numeric.h mrb_int_add_overflow (#else の側。__builtin_add_overflow の側は数学の意味そのもの)
def addOverflow (a b : I64) : Bool :=
  let z := a + b
  ((a ^^^ z) &&& (b ^^^ z)) &&& 0x8000000000000000#64 != 0#64

-- C: include/mruby/numeric.h mrb_int_sub_overflow (#else の側)
def subOverflow (a b : I64) : Bool :=
  let z := a - b
  ((a ^^^ z) &&& (~~~b ^^^ z)) &&& 0x8000000000000000#64 != 0#64

-- C: include/mruby/numeric.h mrb_int_mul_overflow (#else の側、MRB_INT64)
def mulOverflow (a b : I64) : Bool :=
  if (0#64).slt a && (0#64).slt b && (intMax.sdiv b).slt a then true
  else if a.slt 0#64 && (0#64).slt b && a.slt (intMin.sdiv b) then true
  else if (0#64).slt a && b.slt 0#64 && b.slt (intMin.sdiv a) then true
  else if a.slt 0#64 && b.slt 0#64 && (a.sle intMin || b.sle intMin || (intMax.sdiv (-b)).slt (-a)) then true
  else false

-- C: src/vm.c CASE(OP_ADD) (OP_MATH(add)、L_INT_OVERFLOW)。src/numeric.c mrb_int_add も同じ意味
def intAdd (a b : I64) : Result :=
  if addOverflow a b then .error .rangeError else .ok (a + b)

-- C: src/vm.c CASE(OP_SUB) (OP_MATH(sub))。src/numeric.c mrb_int_sub も同じ意味
def intSub (a b : I64) : Result :=
  if subOverflow a b then .error .rangeError else .ok (a - b)

-- C: src/vm.c CASE(OP_MUL) (OP_MATH(mul))。src/numeric.c mrb_int_mul も同じ意味
def intMul (a b : I64) : Result :=
  if mulOverflow a b then .error .rangeError else .ok (a * b)

/-! ## 除算と剰余 (floor 側に丸める) -/

-- C: src/numeric.c mrb_div_int
def divInt (x y : I64) : I64 :=
  let div := x.sdiv y
  if (x ^^^ y).slt 0#64 && x != div * y then div - 1#64 else div

-- C: src/numeric.c mrb_div_int_value (src/vm.c CASE(OP_DIV) の vm_op_div と int_div が呼ぶ)
def intDiv (x y : I64) : Result :=
  if y == 0#64 then .error .zeroDivision
  else if x == intMin && y == -1#64 then .error .rangeError
  else .ok (divInt x y)

-- C: src/numeric.c int_mod (Integer#%)。a == 0 の早い戻りが 0 除算の検査より先にある (0 % 0 は 0)
def intMod (a b : I64) : Result :=
  if a == 0#64 then .ok a
  else if b == 0#64 then .error .zeroDivision
  else if a == intMin && b == -1#64 then .ok 0#64
  else
    let mod := a.srem b
    if (a.slt 0#64) != (b.slt 0#64) && mod != 0#64 then .ok (mod + b) else .ok mod

-- C: src/numeric.c intdivmod (Integer#divmod)。商と剰余の組
def intDivmod (x y : I64) : Except Err (I64 × I64) :=
  if y == 0#64 then .error .zeroDivision
  else if x == intMin && y == -1#64 then .error .rangeError
  else
    let div := x.sdiv y
    let mod := x - div * y
    if (x ^^^ y).slt 0#64 && x != div * y then .ok (div - 1#64, mod + y) else .ok (div, mod)

/-! ## 比較 -/

-- C: src/vm.c CASE(OP_LT) (OP_CMP(<,lt))
def intLt (a b : I64) : Bool := a.slt b

-- C: src/vm.c CASE(OP_LE) (OP_CMP(<=,le))
def intLe (a b : I64) : Bool := a.sle b

/-! ## シフト -/

-- C: src/numeric.c NUMERIC_SHIFT_WIDTH_MAX
def shiftWidthMax : I64 := 63#64

-- C: src/numeric.c mrb_num_shift (FALSE は none)。val == 0 は呼ぶ側が先に除いている
def numShift (val width : I64) : Option I64 :=
  if width.slt 0#64 then
    if width == intMin || shiftWidthMax.sle (-width) then
      if val.slt 0#64 then some (-1#64) else some 0#64
    else some (val.sshiftRight' (-width))
  else if (0#64).slt val then
    if shiftWidthMax.slt width || (intMax.sshiftRight' width).slt val then none
    else some (val <<< width)
  else
    if shiftWidthMax.slt width || val.slt (intMin.sshiftRight' width) then none
    else if width == shiftWidthMax then some intMin
    else some (val * (1#64 <<< width))

-- C: src/numeric.c int_lshift (Integer#<<)
def intLshift (val width : I64) : Result :=
  if width == 0#64 then .ok val
  else if width == intMin then .error .rangeError
  else if val == 0#64 then .ok val
  else match numShift val width with
    | none => .error .rangeError
    | some v => .ok v

-- C: src/numeric.c int_rshift (Integer#>>)
def intRshift (val width : I64) : Result :=
  if width == 0#64 then .ok val
  else if width == intMin then .error .rangeError
  else if val == 0#64 then .ok val
  else match numShift val (-width) with
    | none => .error .rangeError
    | some v => .ok v

end MrbInt
