/-
桁あふれの判定 (C の `mrb_int_{add,sub,mul}_overflow`) = 数学の整数での結果が 64bit の符号付きに入らないこと。
-/
import Std.Tactic.BVDecide
import MrbInt.Basic

namespace MrbInt

theorem toInt_range (a : I64) : -2 ^ 63 ≤ a.toInt ∧ a.toInt < 2 ^ 63 :=
  ⟨BitVec.le_toInt a, BitVec.toInt_lt⟩

theorem toInt_intMin : intMin.toInt = -2 ^ 63 := by decide
theorem toInt_intMax : intMax.toInt = 2 ^ 63 - 1 := by decide

theorem addOverflow_eq_saddOverflow (a b : I64) : addOverflow a b = BitVec.saddOverflow a b := by
  unfold addOverflow; bv_decide

theorem subOverflow_eq_ssubOverflow (a b : I64) : subOverflow a b = BitVec.ssubOverflow a b := by
  unfold subOverflow; bv_decide

/-- 加算の桁あふれの判定 = 数学の和が 64bit に入らない。 -/
theorem addOverflow_iff (a b : I64) : addOverflow a b = true ↔ ¬ InRange (a.toInt + b.toInt) := by
  rw [addOverflow_eq_saddOverflow]
  simp only [BitVec.saddOverflow, InRange, Bool.or_eq_true, decide_eq_true_eq]
  omega

/-- 減算の桁あふれの判定 = 数学の差が 64bit に入らない。 -/
theorem subOverflow_iff (a b : I64) : subOverflow a b = true ↔ ¬ InRange (a.toInt - b.toInt) := by
  rw [subOverflow_eq_ssubOverflow]
  simp only [BitVec.ssubOverflow, InRange, Bool.or_eq_true, decide_eq_true_eq]
  omega

/-! ### 乗算 (C は除算で判定する。数学の積と比べるので `Int` で証明する) -/

private theorem tdiv_lt_iff {m x y : Int} (hm : 0 ≤ m) (hy : 0 < y) : m.tdiv y < x ↔ m < x * y := by
  rw [Int.tdiv_eq_ediv_of_nonneg hm]; exact Int.ediv_lt_iff_lt_mul hy

private theorem lt_neg_tdiv_iff {n x y : Int} (hn : 0 ≤ n) (hy : 0 < y) :
    x < (-n).tdiv y ↔ x * y < -n := by
  rw [Int.neg_tdiv, Int.tdiv_eq_ediv_of_nonneg hn]
  have h := Int.ediv_lt_iff_lt_mul (a := n) (b := -x) hy
  rw [Int.neg_mul] at h
  omega

/-- `mrb_int_mul_overflow` の 4 つの場合分けを `Int` に写したもの = 積が 64bit に入らない。 -/
private theorem mul_cases_iff (x y : Int) (hx : -2 ^ 63 ≤ x ∧ x < 2 ^ 63) (hy : -2 ^ 63 ≤ y ∧ y < 2 ^ 63) :
    ((0 < x ∧ 0 < y ∧ (2 ^ 63 - 1 : Int).tdiv y < x) ∨
     (x < 0 ∧ 0 < y ∧ x < (-2 ^ 63 : Int).tdiv y) ∨
     (0 < x ∧ y < 0 ∧ y < (-2 ^ 63 : Int).tdiv x) ∨
     (x < 0 ∧ y < 0 ∧ (x ≤ -2 ^ 63 ∨ y ≤ -2 ^ 63 ∨ (2 ^ 63 - 1 : Int).tdiv (-y) < -x)))
    ↔ ¬ InRange (x * y) := by
  unfold InRange
  rcases Int.lt_trichotomy x 0 with hx0 | hx0 | hx0 <;> rcases Int.lt_trichotomy y 0 with hy0 | hy0 | hy0
  · -- x < 0, y < 0
    have hp : 0 < x * y := Int.mul_pos_of_neg_of_neg hx0 hy0
    have h1 := tdiv_lt_iff (m := 2 ^ 63 - 1) (x := -x) (y := -y) (by omega) (by omega)
    rw [Int.neg_mul_neg] at h1
    by_cases hxm : x ≤ -2 ^ 63
    · have hxe : x = -2 ^ 63 := by omega
      subst hxe; omega
    · by_cases hym : y ≤ -2 ^ 63
      · have hye : y = -2 ^ 63 := by omega
        subst hye; omega
      · omega
  · subst hy0; simp
  · -- x < 0, 0 < y
    have hp : x * y < 0 := Int.mul_neg_of_neg_of_pos hx0 hy0
    have h1 := lt_neg_tdiv_iff (n := 2 ^ 63) (x := x) (y := y) (by omega) hy0
    omega
  · subst hx0; simp
  · subst hx0; simp
  · subst hx0; simp
  · -- 0 < x, y < 0
    have hp : x * y < 0 := Int.mul_neg_of_pos_of_neg hx0 hy0
    have h1 := lt_neg_tdiv_iff (n := 2 ^ 63) (x := y) (y := x) (by omega) hx0
    rw [Int.mul_comm] at h1
    omega
  · subst hy0; simp
  · -- 0 < x, 0 < y
    have hp : 0 < x * y := Int.mul_pos hx0 hy0
    have h1 := tdiv_lt_iff (m := 2 ^ 63 - 1) (x := x) (y := y) (by omega) hy0
    omega

private theorem toInt_sdiv_of_pos (c b : I64) (hb : 0 < b.toInt) : (c.sdiv b).toInt = c.toInt.tdiv b.toInt := by
  apply BitVec.toInt_sdiv_of_ne_or_ne
  right; intro h; rw [h] at hb; revert hb; decide

private theorem toInt_neg_of_ne (a : I64) (h : a.toInt ≠ -2 ^ 63) : (-a).toInt = -a.toInt := by
  apply BitVec.toInt_neg_of_ne_intMin
  intro e; rw [e] at h; exact h (by decide)

/-- 乗算の桁あふれの判定 = 数学の積が 64bit に入らない。 -/
theorem mulOverflow_iff (a b : I64) : mulOverflow a b = true ↔ ¬ InRange (a.toInt * b.toInt) := by
  have ha := toInt_range a
  have hb := toInt_range b
  rw [← mul_cases_iff _ _ ha hb]
  have z : (0#64).toInt = 0 := by decide
  unfold mulOverflow
  simp only [BitVec.slt_iff_toInt_lt, BitVec.sle_iff_toInt_le, Bool.and_eq_true, Bool.or_eq_true,
    z, toInt_intMin]
  have e1 : 0 < b.toInt → (intMax.sdiv b).toInt = (2 ^ 63 - 1 : Int).tdiv b.toInt := fun h => by
    rw [toInt_sdiv_of_pos _ _ h, toInt_intMax]
  have e2 : 0 < b.toInt → (intMin.sdiv b).toInt = (-2 ^ 63 : Int).tdiv b.toInt := fun h => by
    rw [toInt_sdiv_of_pos _ _ h, toInt_intMin]
  have e3 : 0 < a.toInt → (intMin.sdiv a).toInt = (-2 ^ 63 : Int).tdiv a.toInt := fun h => by
    rw [toInt_sdiv_of_pos _ _ h, toInt_intMin]
  have e4 : a.toInt ≠ -2 ^ 63 → (-a).toInt = -a.toInt := toInt_neg_of_ne a
  have e5 : b.toInt < 0 → b.toInt ≠ -2 ^ 63 →
      (intMax.sdiv (-b)).toInt = (2 ^ 63 - 1 : Int).tdiv (-b.toInt) := fun h h2 => by
    rw [toInt_sdiv_of_pos _ _ (by rw [toInt_neg_of_ne b h2]; omega), toInt_intMax, toInt_neg_of_ne b h2]
  repeat' split
  all_goals simp only [true_iff, false_iff, Bool.false_eq_true]
  all_goals omega

/-! ### 結果の形で: 入れば数学の結果、入らなければ RangeError -/

theorem ofInt_toInt_eq {r : I64} {n : Int} (h : r.toInt = n) : BitVec.ofInt 64 n = r := by
  rw [← h]; exact BitVec.ofInt_toInt

theorem toInt_add_of_inRange (a b : I64) (h : InRange (a.toInt + b.toInt)) :
    (a + b).toInt = a.toInt + b.toInt := by
  apply BitVec.toInt_add_of_not_saddOverflow
  rw [← addOverflow_eq_saddOverflow, addOverflow_iff]; exact fun n => n h

theorem toInt_sub_of_inRange (a b : I64) (h : InRange (a.toInt - b.toInt)) :
    (a - b).toInt = a.toInt - b.toInt := by
  apply BitVec.toInt_sub_of_not_ssubOverflow
  rw [← subOverflow_eq_ssubOverflow, subOverflow_iff]; exact fun n => n h

theorem toInt_mul_of_inRange (a b : I64) (h : InRange (a.toInt * b.toInt)) :
    (a * b).toInt = a.toInt * b.toInt := by
  apply BitVec.toInt_mul_of_not_smulOverflow
  unfold InRange at h
  simp only [BitVec.smulOverflow, Bool.or_eq_true, decide_eq_true_eq]
  omega

/-- `+` (OP_ADD): 数学の和が 64bit に入ればその値、入らなければ RangeError。 -/
theorem intAdd_spec (a b : I64) :
    intAdd a b = if InRange (a.toInt + b.toInt) then .ok (BitVec.ofInt 64 (a.toInt + b.toInt))
                 else .error .rangeError := by
  unfold intAdd
  by_cases h : InRange (a.toInt + b.toInt)
  · have : ¬ addOverflow a b = true := fun o => (addOverflow_iff a b).mp o h
    simp only [this, h, Bool.false_eq_true, ↓reduceIte]
    rw [ofInt_toInt_eq (toInt_add_of_inRange a b h)]
  · simp only [(addOverflow_iff a b).mpr h, h, ↓reduceIte]

/-- `-` (OP_SUB): 数学の差が 64bit に入ればその値、入らなければ RangeError。 -/
theorem intSub_spec (a b : I64) :
    intSub a b = if InRange (a.toInt - b.toInt) then .ok (BitVec.ofInt 64 (a.toInt - b.toInt))
                 else .error .rangeError := by
  unfold intSub
  by_cases h : InRange (a.toInt - b.toInt)
  · have : ¬ subOverflow a b = true := fun o => (subOverflow_iff a b).mp o h
    simp only [this, h, Bool.false_eq_true, ↓reduceIte]
    rw [ofInt_toInt_eq (toInt_sub_of_inRange a b h)]
  · simp only [(subOverflow_iff a b).mpr h, h, ↓reduceIte]

/-- `*` (OP_MUL): 数学の積が 64bit に入ればその値、入らなければ RangeError。 -/
theorem intMul_spec (a b : I64) :
    intMul a b = if InRange (a.toInt * b.toInt) then .ok (BitVec.ofInt 64 (a.toInt * b.toInt))
                 else .error .rangeError := by
  unfold intMul
  by_cases h : InRange (a.toInt * b.toInt)
  · have : ¬ mulOverflow a b = true := fun o => (mulOverflow_iff a b).mp o h
    simp only [this, h, Bool.false_eq_true, ↓reduceIte]
    rw [ofInt_toInt_eq (toInt_mul_of_inRange a b h)]
  · simp only [(mulOverflow_iff a b).mpr h, h, ↓reduceIte]

end MrbInt
