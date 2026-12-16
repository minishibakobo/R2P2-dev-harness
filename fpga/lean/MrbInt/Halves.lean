/-
32bit の回路で 64bit の Integer を計算する方式 (下位 32bit、次に上位 32bit と桁上げ) が、
64bit の意味 (MrbInt.Basic) と同じであること。全部 `bv_decide`。
-/
import Std.Tactic.BVDecide
import MrbInt.Basic

namespace MrbInt

abbrev W32 := BitVec 32

/-- 下位 32bit。 -/
def lo (a : I64) : W32 := a.extractLsb' 0 32
/-- 上位 32bit。 -/
def hi (a : I64) : W32 := a.extractLsb' 32 32
/-- 上位と下位から 64bit を作る。 -/
def join (h l : W32) : I64 := h ++ l

/-- 32bit の加算器 1 段。桁上げ入り、和、桁上げ出し。 -/
def adc32 (x y : W32) (cin : Bool) : W32 × Bool :=
  let s : BitVec 33 := x.zeroExtend 33 + y.zeroExtend 33 + (BitVec.ofBool cin).zeroExtend 33
  (s.extractLsb' 0 32, s.msb)

/-- 32bit の減算器 1 段。借り入り、差、借り出し。 -/
def sbb32 (x y : W32) (bin : Bool) : W32 × Bool :=
  let d : BitVec 33 := x.zeroExtend 33 - y.zeroExtend 33 - (BitVec.ofBool bin).zeroExtend 33
  (d.extractLsb' 0 32, d.msb)

/-- 64bit の加算を 32bit × 2 回で。返すのは和と、符号付きの桁あふれ (上位の段の符号から作る)。 -/
def add64Halves (a b : I64) : I64 × Bool :=
  let (l, c) := adc32 (lo a) (lo b) false
  let (h, _) := adc32 (hi a) (hi b) c
  (join h l, (hi a).msb == (hi b).msb && h.msb != (hi a).msb)

/-- 64bit の減算を 32bit × 2 回で。返すのは差と、符号付きの桁あふれ。 -/
def sub64Halves (a b : I64) : I64 × Bool :=
  let (l, c) := sbb32 (lo a) (lo b) false
  let (h, _) := sbb32 (hi a) (hi b) c
  (join h l, (hi a).msb != (hi b).msb && h.msb != (hi a).msb)

/-- `<` を半分ずつで。上位は符号付き、下位は符号無しで比べる。 -/
def ltHalves (a b : I64) : Bool :=
  (hi a).slt (hi b) || (hi a == hi b && (lo a).ult (lo b))

/-- `<=` を半分ずつで。 -/
def leHalves (a b : I64) : Bool :=
  (hi a).slt (hi b) || (hi a == hi b && (lo a).ule (lo b))

/-- `<` を減算器の結果から (符号 xor 桁あふれ)。 -/
def ltBySub (a b : I64) : Bool :=
  let (d, v) := sub64Halves a b
  d.msb != v

/-- `<=` を減算器の結果から (`<` か、差が 0)。 -/
def leBySub (a b : I64) : Bool :=
  let (d, v) := sub64Halves a b
  d.msb != v || (lo d == 0#32 && hi d == 0#32)

theorem join_lo_hi (a : I64) : join (hi a) (lo a) = a := by
  unfold join hi lo; bv_decide

/-- 32bit × 2 回 + 桁上げの加算 = 64bit の加算。桁あふれの旗も C の判定と同じ。 -/
theorem add64Halves_eq (a b : I64) : add64Halves a b = (a + b, addOverflow a b) := by
  simp only [add64Halves, adc32, join, hi, lo, addOverflow, Prod.mk.injEq]
  constructor <;> bv_decide

/-- 32bit × 2 回 + 借りの減算 = 64bit の減算。桁あふれの旗も C の判定と同じ。 -/
theorem sub64Halves_eq (a b : I64) : sub64Halves a b = (a - b, subOverflow a b) := by
  simp only [sub64Halves, sbb32, join, hi, lo, subOverflow, Prod.mk.injEq]
  constructor <;> bv_decide

/-- 半分ずつの `<` = 64bit の符号付きの `<` (OP_LT)。 -/
theorem ltHalves_eq (a b : I64) : ltHalves a b = intLt a b := by
  unfold ltHalves intLt hi lo; bv_decide

/-- 半分ずつの `<=` = 64bit の符号付きの `<=` (OP_LE)。 -/
theorem leHalves_eq (a b : I64) : leHalves a b = intLe a b := by
  unfold leHalves intLe hi lo; bv_decide

/-- 減算器から作る `<` = 64bit の符号付きの `<`。 -/
theorem ltBySub_eq (a b : I64) : ltBySub a b = intLt a b := by
  simp only [ltBySub, sub64Halves, sbb32, join, hi, lo, intLt]; bv_decide

/-- 減算器から作る `<=` = 64bit の符号付きの `<=`。 -/
theorem leBySub_eq (a b : I64) : leBySub a b = intLe a b := by
  simp only [leBySub, sub64Halves, sbb32, join, hi, lo, intLe]; bv_decide

end MrbInt
