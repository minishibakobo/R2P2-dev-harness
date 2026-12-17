/-
mruby の Integer (MRB_INT64、MRB_USE_BIGINT 無し) の演算を C から写したもの。

写し元は picoruby 222e523 が submodule で持つ mruby 375c30b (mrbgems/picoruby-mruby/lib/mruby。version.h は 4.1.0 だが
master の途中)。host の oracle (build/picoruby-fpga/bin/picoruby) と同じ tree。定義ごとに
`-- C: <file> <関数か CASE(OP_...)>` で写し元を書く。C の `mrb_int` は `BitVec 64`、
C の符号付きの `/` `%` (0 側に丸める) は `BitVec.sdiv` / `BitVec.srem`、符号付きの `>>` は算術シフト
(`BitVec.sshiftRight'`。C では処理系定義だが、mruby が対象にする処理系は全部こう動く) に写す。
例外は `Except Err I64` の `.error` にする。例外を上げない演算 (比較、ビット演算) は値をそのまま返す。

写していないもの: `-@` と `abs` は mrblib/numeric.rb が `-1 * self` と `self < 0 ? -self : self` に落とすので、
`intMul` と `intLt` に帰着する (別の定義は無い)。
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

-- C: include/mruby/value.h MRB_INT_MIN (MRB_INT64 の側、INT64_MIN)
def intMin : I64 := 0x8000000000000000#64
-- C: include/mruby/value.h MRB_INT_MAX (MRB_INT64 の側、INT64_MAX)
def intMax : I64 := 0x7fffffffffffffff#64

/-- 数学の整数が 64bit の符号付きに入る。 -/
def InRange (n : Int) : Prop := -2 ^ 63 ≤ n ∧ n < 2 ^ 63

instance (n : Int) : Decidable (InRange n) := by unfold InRange; infer_instance

/-- 数学の整数のシフト。幅が 0 以上なら `x * 2^n`、負なら floor の `x / 2^(-n)`。 -/
def shiftInt (x n : Int) : Int := if 0 ≤ n then x * 2 ^ n.toNat else x / 2 ^ (-n).toNat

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

-- C: src/vm.c CASE(OP_ADDI) (OP_MATHI(add))。即値 `b` は 1 byte の符号無しで、`(mrb_int)b` にして OP_ADD と同じ判定
def intAddi (a : I64) (b : BitVec 8) : Result := intAdd a (b.zeroExtend 64)

-- C: src/vm.c CASE(OP_SUBI) (OP_MATHI(sub))
def intSubi (a : I64) (b : BitVec 8) : Result := intSub a (b.zeroExtend 64)

-- C: src/vm.c CASE(OP_ADDILV) (OP_MATHILV(add))。即値 `c` は 1 byte の符号無し。Integer の側は OP_ADDI と同じ
-- (違いは結果を局所変数の register に直に書くことだけ)
def intAddilv (a : I64) (c : BitVec 8) : Result := intAdd a (c.zeroExtend 64)

-- C: src/vm.c CASE(OP_SUBILV) (OP_MATHILV(sub))
def intSubilv (a : I64) (c : BitVec 8) : Result := intSub a (c.zeroExtend 64)

/-! ## 累乗 -/

/-- `**` の結果。指数が負なら Float の側に出る (整数の意味の外)。 -/
inductive PowResult where
  /-- 指数が 0 以上: Integer か、桁あふれの RangeError (`mrb_int_overflow(mrb, "power")`)。 -/
  | int (r : Result)
  /-- 指数が負: `pow((double)base, (double)exp)` の Float (MRB_NO_FLOAT なら RangeError "negative power")。 -/
  | float

-- C: src/numeric.c mrb_int_pow の `for (;;)` (MRB_USE_BIGINT 無し)。2 進の累乗法で、掛けるたびに桁あふれを見る。
-- C の loop は回数を持たない。`exp` は 0 以上 (2^63 未満) で 1 回ごとに半分になるので 64 回で必ず終わる。
-- ここでは構造的な再帰にするために回数の上限 `fuel` を持たせる (`intPow` が 64 を渡す。使い切る行には届かない)
def powLoop : Nat → I64 → I64 → I64 → Result
  | 0, result, _, _ => .ok result
  | fuel + 1, result, base, exp =>
    -- if (exp & 1) { if (mrb_int_mul_overflow(result, base, &result)) mrb_int_overflow(mrb, "power"); }
    match (if exp &&& 1#64 != 0#64 then intMul result base else .ok result) with
    | .error e => .error e
    | .ok result =>
      -- exp >>= 1; if (exp == 0) break;
      let exp := exp.sshiftRight 1
      if exp == 0#64 then .ok result
      else
        -- if (mrb_int_mul_overflow(base, base, &base)) mrb_int_overflow(mrb, "power");
        match intMul base base with
        | .error e => .error e
        | .ok base => powLoop fuel result base exp

-- C: src/numeric.c mrb_int_pow (Integer#**、int_pow が呼ぶ)。MRB_USE_BIGINT 無し、指数は Integer。
-- 指数が負なら Float (`exp < 0` の分岐)、そうでなければ `result = 1` から loop
def intPow (base exp : I64) : PowResult :=
  if exp.slt 0#64 then .float else .int (powLoop 64 1#64 base exp)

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

-- C: src/numeric.c int_mod (Integer#%)。0 除算の検査が先頭 (0 % 0 も ZeroDivisionError)
def intMod (a b : I64) : Result :=
  if b == 0#64 then .error .zeroDivision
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

-- C: src/vm.c CASE(OP_GT) (OP_CMP(>,gt))
def intGt (a b : I64) : Bool := b.slt a

-- C: src/vm.c CASE(OP_GE) (OP_CMP(>=,ge))
def intGe (a b : I64) : Bool := b.sle a

-- C: src/vm.c CASE(OP_EQ)。Integer どうしは mrb_obj_eq (値が同じ) で true、違えば OP_CMP(==,eq) で false。
-- src/numeric.c int_equal (Integer#==) も同じ意味
def intEq (a b : I64) : Bool := a == b

/-! ## ビット演算 (桁あふれも例外も無い) -/

-- C: src/numeric.c int_and (Integer#&、bit_op(x, y, and, &))
def intAnd (a b : I64) : I64 := a &&& b

-- C: src/numeric.c int_or (Integer#|)
def intOr (a b : I64) : I64 := a ||| b

-- C: src/numeric.c int_xor (Integer#^)
def intXor (a b : I64) : I64 := a ^^^ b

-- C: src/numeric.c int_rev (Integer#~)
def intNot (a : I64) : I64 := ~~~a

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

-- C: src/numeric.c int_shifted_out (全部の bit が押し出された残り。負なら -1、そうでなければ 0)
def shiftedOut (val : I64) : I64 := if val.slt 0#64 then -1#64 else 0#64

-- C: src/numeric.c int_lshift (Integer#<<)。幅が MIN なら右に全部押し出す (bigint 無しでは
-- int_narrower_than_count はいつも TRUE なので、RangeError の行には届かない)
def intLshift (val width : I64) : Result :=
  if width == 0#64 then .ok val
  else if width == intMin then .ok (shiftedOut val)
  else if val == 0#64 then .ok val
  else match numShift val width with
    | none => .error .rangeError
    | some v => .ok v

-- C: src/numeric.c int_rshift (Integer#>>)。幅が MIN なら値に関わらず RangeError (`0 >> MIN` も)
def intRshift (val width : I64) : Result :=
  if width == 0#64 then .ok val
  else if width == intMin then .error .rangeError
  else if val == 0#64 then .ok val
  else match numShift val (-width) with
    | none => .error .rangeError
    | some v => .ok v

end MrbInt
