/-
シフト (`Integer#<<` / `Integer#>>`)。幅が負なら逆向き、左に出て 64bit に入らなければ RangeError。
C の `mrb_num_shift` の場合分けが、数学のシフト (`shiftInt`。左は `v * 2^n`、右は floor の `v / 2^n`) と同じであること。
-/
import Std.Tactic.BVDecide
import MrbInt.Lemmas

namespace MrbInt

/-! ### 数学の整数の補題 -/

private theorem shr_eq (m : Int) (n : Nat) : m >>> n = m / 2 ^ n := by
  rw [Int.shiftRight_eq_div_pow, Int.natCast_pow]; rfl

private theorem two_pow_pos (n : Nat) : (0 : Int) < 2 ^ n := Int.pow_pos (by omega)

private theorem two_pow_ge (n : Nat) (h : 64 ≤ n) : (2 : Int) ^ 64 ≤ 2 ^ n := by
  have e : (2 : Int) ^ n = 2 ^ 64 * 2 ^ (n - 64) := by rw [← Int.pow_add]; congr 1; omega
  have := two_pow_pos (n - 64)
  rw [e]; omega

private theorem two_pow_dvd (n : Nat) (h : n ≤ 63) : (2 : Int) ^ n ∣ -2 ^ 63 := by
  apply Int.dvd_neg.mpr
  exact ⟨2 ^ (63 - n), by rw [← Int.pow_add]; congr 1; omega⟩

/-- 64 ビット以上の左シフトは、0 以外なら必ずはみ出す。 -/
private theorem not_inRange_of_big (x : Int) (n : Nat) (hx : x ≠ 0) (hn : 64 ≤ n) : ¬ InRange (x * 2 ^ n) := by
  have hp := two_pow_ge n hn
  unfold InRange
  rcases Int.lt_or_gt_of_ne hx with h | h
  · have := Int.mul_le_mul_of_nonneg_right (a := x) (b := -1) (c := 2 ^ n) (by omega) (by omega)
    rw [Int.neg_mul, Int.one_mul] at this
    omega
  · have := Int.mul_le_mul_of_nonneg_right (a := 1) (b := x) (c := 2 ^ n) (by omega) (by omega)
    rw [Int.one_mul] at this
    omega

/-- C の判定 (正の側): `val > (MRB_INT_MAX >> width)` = 積が上にはみ出す。 -/
private theorem pos_cond (x : Int) (n : Nat) (hx : 0 < x) :
    (2 ^ 63 - 1 : Int) / 2 ^ n < x ↔ ¬ InRange (x * 2 ^ n) := by
  have hp := two_pow_pos n
  have := Int.mul_pos hx hp
  rw [Int.ediv_lt_iff_lt_mul hp]; unfold InRange; omega

/-- C の判定 (負の側): `val < (MRB_INT_MIN >> width)` = 積が下にはみ出す。 -/
private theorem neg_cond (x : Int) (n : Nat) (hx : x < 0) (hn : n ≤ 63) :
    x < (-2 ^ 63 : Int) / 2 ^ n ↔ ¬ InRange (x * 2 ^ n) := by
  have hp := two_pow_pos n
  have := Int.mul_neg_of_neg_of_pos hx hp
  rw [Int.lt_ediv_iff_of_dvd_of_pos hp (two_pow_dvd n hn), Int.mul_comm]; unfold InRange; omega

/-! ### C の写し (BitVec) を数学の整数に持ち上げる -/

private theorem toNat_of_nonneg (w : I64) (h : 0 ≤ w.toInt) : w.toNat = w.toInt.toNat := by
  have := w.isLt
  rw [BitVec.toInt_eq_toNat_cond] at h ⊢
  split at h <;> split <;> omega

private theorem toNat_neg_of_neg (w : I64) (h : w.toInt < 0) : (-w).toNat = (-w.toInt).toNat := by
  have := w.isLt
  rw [BitVec.toInt_eq_toNat_cond] at h ⊢
  rw [BitVec.toNat_neg]
  split at h <;> split <;> omega

/-- 幅が負の `<<` は、`-w` ビットの算術右シフト。幅が -63 以下 (MIN も) なら符号で埋まる (0 か -1)。 -/
private theorem intLshift_neg (v w : I64) (hw : w.slt 0#64 = true) :
    intLshift v w = .ok (v.sshiftRight' (-w)) := by
  have h0 : (w == 0#64) = false := by bv_decide
  unfold intLshift
  simp only [h0, Bool.false_eq_true, ↓reduceIte]
  by_cases hm : w = intMin
  · subst hm
    simp only [beq_self_eq_true, ↓reduceIte]
    congr 1; unfold shiftedOut intMin; bv_decide
  · have h1 : (w == intMin) = false := by simp [hm]
    have hn : numShift v w = some (v.sshiftRight' (-w)) := by
      unfold numShift
      simp only [hw, h1, ↓reduceIte, Bool.false_or, shiftWidthMax]
      split
      · rename_i c
        split <;> rename_i s <;> (congr 1; bv_decide)
      · rfl
    simp only [h1, hn, Bool.false_eq_true, ↓reduceIte]
    split
    · rename_i hv; congr 1
      have hv' : v = 0#64 := by simpa using hv
      subst hv'; bv_decide
    · rfl

private theorem toInt_shiftLeft_of_inRange (v : I64) (n : Nat) (h : InRange (v.toInt * 2 ^ n)) :
    (v <<< n).toInt = v.toInt * 2 ^ n := by
  rw [BitVec.toInt_shiftLeft_eq_toInt_shiftLeft_bmod, Int.shiftLeft_eq]
  unfold InRange at h
  exact Int.bmod_eq_of_le (by omega) (by omega)

/-- `mrb_num_shift` の左シフトの側 (幅 0..63、値は 0 以外) を 1 つの形に。 -/
private theorem numShift_left (v w : I64) (hw : w.slt 0#64 = false) (h63 : shiftWidthMax.slt w = false)
    (hv : v ≠ 0#64) :
    numShift v w =
      if (0#64).slt v then (if (intMax.sshiftRight' w).slt v then none else some (v <<< w))
      else (if v.slt (intMin.sshiftRight' w) then none else some (v <<< w)) := by
  unfold numShift
  simp only [hw, h63, Bool.false_eq_true, ↓reduceIte, Bool.false_or]
  split
  · rfl
  · rename_i hpos
    split
    · rfl
    · rename_i hc
      unfold shiftWidthMax intMin at *
      split <;> rename_i h
      · congr 1; bv_decide
      · rw [mul_one_shiftLeft]

/-- `<<` で幅が 0 以上: 数学の `v * 2^w` が 64bit に入ればその値、入らなければ RangeError。 -/
private theorem intLshift_nonneg (v w : I64) (hw : w.slt 0#64 = false) :
    intLshift v w = if InRange (v.toInt * 2 ^ w.toNat) then .ok (BitVec.ofInt 64 (v.toInt * 2 ^ w.toNat))
                    else .error .rangeError := by
  have hvr := toInt_range v
  unfold intLshift
  by_cases h0 : w = 0#64
  · subst h0
    have : InRange (v.toInt * 2 ^ (0#64).toNat) := by
      simp only [BitVec.toNat_ofNat, Nat.zero_mod, Int.pow_zero, Int.mul_one]; exact hvr
    simp only [beq_self_eq_true, ↓reduceIte, this]
    congr 1; symm; apply ofInt_toInt_eq; simp
  · have h0' : (w == 0#64) = false := by simp [h0]
    have hm : (w == intMin) = false := by unfold intMin; bv_decide
    simp only [h0', hm, Bool.false_eq_true, ↓reduceIte]
    by_cases hv : v = 0#64
    · subst hv
      have : InRange ((0#64).toInt * 2 ^ w.toNat) := by rw [toInt_zero, Int.zero_mul]; unfold InRange; omega
      simp only [beq_self_eq_true, ↓reduceIte, this]
      congr 1; symm; apply ofInt_toInt_eq; rw [toInt_zero, Int.zero_mul]
    · have hv' : (v == 0#64) = false := by simp [hv]
      have hvi := ne_zero_toInt hv
      simp only [hv', Bool.false_eq_true, ↓reduceIte]
      by_cases h63 : shiftWidthMax.slt w = true
      · -- 幅が 64 以上: 必ず RangeError
        have hn : 64 ≤ w.toNat := by
          have : (63#64).toNat < w.toNat := by
            have a : (63#64).ult w = true := by unfold shiftWidthMax at h63; bv_decide
            simpa [BitVec.ult] using a
          simp at this; omega
        have nr := not_inRange_of_big v.toInt w.toNat hvi hn
        have hn : numShift v w = none := by
          unfold numShift; simp only [hw, h63, Bool.false_eq_true, ↓reduceIte, Bool.true_or]
          split <;> rfl
        simp only [hn, nr, ↓reduceIte]
      · have h63' : shiftWidthMax.slt w = false := by simpa using h63
        have hn : w.toNat ≤ 63 := by
          have a : w.ule 63#64 = true := by unfold shiftWidthMax at h63'; bv_decide
          have : w.toNat ≤ (63#64).toNat := by simpa [BitVec.ule] using a
          simpa using this
        rw [numShift_left v w hw h63' hv]
        simp only [BitVec.slt_iff_toInt_lt, toInt_zero, BitVec.toInt_sshiftRight', shr_eq,
          toInt_intMax, toInt_intMin, BitVec.shiftLeft_eq']
        by_cases hp : 0 < v.toInt
        · simp only [hp, ↓reduceIte, pos_cond v.toInt w.toNat hp]
          by_cases hr : InRange (v.toInt * 2 ^ w.toNat)
          · simp only [hr, not_true_eq_false, ↓reduceIte]
            rw [ofInt_toInt_eq (toInt_shiftLeft_of_inRange v w.toNat hr)]
          · simp only [hr, not_false_eq_true, ↓reduceIte]
        · have hneg : v.toInt < 0 := by omega
          simp only [hp, ↓reduceIte, neg_cond v.toInt w.toNat hneg hn]
          by_cases hr : InRange (v.toInt * 2 ^ w.toNat)
          · simp only [hr, not_true_eq_false, ↓reduceIte]
            rw [ofInt_toInt_eq (toInt_shiftLeft_of_inRange v w.toNat hr)]
          · simp only [hr, not_false_eq_true, ↓reduceIte]

/-! ### 結果の形で -/

/-- `<<` (`int_lshift`): 数学のシフト (幅が負なら右) が 64bit に入ればその値、入らなければ RangeError。
右に出る側はいつも入る (幅が MIN でも 0 か -1)。 -/
theorem intLshift_spec (v w : I64) :
    intLshift v w = if InRange (shiftInt v.toInt w.toInt) then .ok (BitVec.ofInt 64 (shiftInt v.toInt w.toInt))
                    else .error .rangeError := by
  by_cases hw : 0 ≤ w.toInt
  · have hs : w.slt 0#64 = false := by
      rw [Bool.eq_false_iff]; intro h; rw [slt_zero_iff] at h; omega
    rw [intLshift_nonneg v w hs]
    simp only [shiftInt, hw, ↓reduceIte, ← toNat_of_nonneg w hw]
  · have hs : w.slt 0#64 = true := (slt_zero_iff w).mpr (by omega)
    have e : (v.sshiftRight' (-w)).toInt = shiftInt v.toInt w.toInt := by
      rw [BitVec.toInt_sshiftRight', shr_eq, toNat_neg_of_neg w (by omega)]
      simp only [shiftInt, hw, ↓reduceIte]
    have hr : InRange (shiftInt v.toInt w.toInt) := by rw [← e]; exact toInt_range _
    rw [intLshift_neg v w hs]
    simp only [hr, ↓reduceIte, ofInt_toInt_eq e]

/-- `>>` は幅の符号を返した `<<` (幅が MIN のときを除く)。 -/
theorem intRshift_eq_intLshift_neg (v w : I64) (hw : w.toInt ≠ -2 ^ 63) :
    intRshift v w = intLshift v (-w) := by
  have hm : w ≠ intMin := fun e => hw ((eq_intMin_iff_toInt w).mp e)
  have h1 : (w == intMin) = false := by simp [hm]
  have n0 : (-w == 0#64) = (w == 0#64) := by bv_decide
  have nm : (-w == intMin) = false := by unfold intMin at *; bv_decide
  unfold intRshift intLshift
  simp only [n0, nm, h1, Bool.false_eq_true, ↓reduceIte]

/-- `>>` (`int_rshift`): 幅が MIN なら値に関わらず RangeError (`0 >> MIN` も)。そうでなければ幅の符号を返した `<<`。 -/
theorem intRshift_spec (v w : I64) :
    intRshift v w = if w.toInt = -2 ^ 63 then .error .rangeError
                    else if InRange (shiftInt v.toInt (-w.toInt))
                      then .ok (BitVec.ofInt 64 (shiftInt v.toInt (-w.toInt)))
                    else .error .rangeError := by
  by_cases hw : w.toInt = -2 ^ 63
  · have : w = intMin := (eq_intMin_iff_toInt w).mpr hw
    subst this
    simp only [toInt_intMin, ↓reduceIte]
    rfl
  · rw [intRshift_eq_intLshift_neg v w hw, intLshift_spec, toInt_neg_of_ne w hw]
    simp only [hw, ↓reduceIte]

/-- `<<` で幅が MIN: 右に全部押し出して、負なら -1、そうでなければ 0 (RangeError ではない)。 -/
theorem intLshift_min (v : I64) : intLshift v intMin = .ok (if v.toInt < 0 then -1#64 else 0#64) := by
  have : intLshift v intMin = .ok (shiftedOut v) := rfl
  rw [this]; unfold shiftedOut
  simp only [slt_zero_iff]

/-- `>>` で幅が MIN: 値に関わらず RangeError。 -/
theorem intRshift_min (v : I64) : intRshift v intMin = .error .rangeError := rfl

end MrbInt
