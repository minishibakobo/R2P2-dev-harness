/-
32bit の回路で 64bit の Integer を計算する方式 (下位 32bit、次に上位 32bit と桁上げ) が、
64bit の意味 (MrbInt.Basic) と同じであること。全部 `bv_decide`。
乗算は `MrbInt.HalvesMul`、シフトは `MrbInt.HalvesShift`、除算と剰余は `MrbInt.DivCircuit`。

比較は半分ずつ比べる方式 (上位は符号付き、下位は符号無し) を回路の方式にする。`>` `>=` は `<` `<=` の
左右を入れ替えたもの。今の fpga/rtl/rite_core.sv は 32bit だけで、64bit の ALU はまだ無い。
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

/-- 回路の出力 (値と RangeError の旗) を演算の結果に読む。 -/
def flagResult (r : I64 × Bool) : Result := if r.2 then .error .rangeError else .ok r.1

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

/-- `==` を半分ずつで。 -/
def eqHalves (a b : I64) : Bool :=
  hi a == hi b && lo a == lo b

/-- 32bit × 2 回 + 桁上げの加算 = 64bit の加算。桁あふれの旗も C の判定と同じ。 -/
theorem add64Halves_eq (a b : I64) : add64Halves a b = (a + b, addOverflow a b) := by
  simp only [add64Halves, adc32, join, hi, lo, addOverflow, Prod.mk.injEq]
  constructor <;> bv_decide

/-- 32bit × 2 回 + 借りの減算 = 64bit の減算。桁あふれの旗も C の判定と同じ。 -/
theorem sub64Halves_eq (a b : I64) : sub64Halves a b = (a - b, subOverflow a b) := by
  simp only [sub64Halves, sbb32, join, hi, lo, subOverflow, Prod.mk.injEq]
  constructor <;> bv_decide

/-- 32bit × 2 回の加算 = `+` (OP_ADD)。 -/
theorem add64Halves_result (a b : I64) : flagResult (add64Halves a b) = intAdd a b := by
  rw [add64Halves_eq]; rfl

/-- 32bit × 2 回の減算 = `-` (OP_SUB)。 -/
theorem sub64Halves_result (a b : I64) : flagResult (sub64Halves a b) = intSub a b := by
  rw [sub64Halves_eq]; rfl

/-- 半分ずつの `<` = 64bit の符号付きの `<` (OP_LT)。 -/
theorem ltHalves_eq (a b : I64) : ltHalves a b = intLt a b := by
  unfold ltHalves intLt hi lo; bv_decide

/-- 半分ずつの `<=` = 64bit の符号付きの `<=` (OP_LE)。 -/
theorem leHalves_eq (a b : I64) : leHalves a b = intLe a b := by
  unfold leHalves intLe hi lo; bv_decide

/-- 左右を入れ替えた半分ずつの `<` = 64bit の符号付きの `>` (OP_GT)。 -/
theorem ltHalves_swap_eq (a b : I64) : ltHalves b a = intGt a b := by
  unfold ltHalves intGt hi lo; bv_decide

/-- 左右を入れ替えた半分ずつの `<=` = 64bit の符号付きの `>=` (OP_GE)。 -/
theorem leHalves_swap_eq (a b : I64) : leHalves b a = intGe a b := by
  unfold leHalves intGe hi lo; bv_decide

/-- 半分ずつの `==` = 64bit の `==` (OP_EQ)。 -/
theorem eqHalves_eq (a b : I64) : eqHalves a b = intEq a b := by
  unfold eqHalves intEq hi lo; bv_decide

end MrbInt
