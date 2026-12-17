/-
累乗 (`Integer#**`、`mrb_int_pow`)。2 進の累乗法の途中で桁あふれを見る C の loop が、
「数学の `base ^ exp` が 64bit に入ればその値、入らなければ RangeError」と同じであること。
-/
import Std.Tactic.BVDecide
import MrbInt.Overflow

namespace MrbInt

/-! ### 数学の整数の補題 -/

/-- 入らない値に 1 以上を掛けても入らない。 -/
private theorem not_inRange_mul (p s : Int) (hp : ¬ InRange p) (hs : 1 ≤ s) : ¬ InRange (p * s) := by
  unfold InRange at *
  rcases Int.lt_or_le p 0 with h | h
  · have := Int.mul_le_mul_of_nonpos_left (a := p) (b := s) (c := 1) (by omega) hs
    rw [Int.mul_one] at this
    omega
  · have := Int.mul_le_mul_of_nonneg_left (a := 1) (b := s) (c := p) hs h
    rw [Int.mul_one] at this
    omega

/-- 平方が入らなければ、平方は 2^63 より大きい (2^63 は平方数でない)。 -/
private theorem sq_gt (b : Int) (h : ¬ InRange (b * b)) : 2 ^ 63 < b * b := by
  unfold InRange at h
  rw [← Int.natAbs_mul_self'] at h ⊢
  rcases Int.lt_or_le (b.natAbs : Int) 3037000500 with hb | hb
  · have h1 : (b.natAbs : Int) * b.natAbs ≤ 3037000499 * 3037000499 :=
      Int.mul_le_mul (by omega) (by omega) (by omega) (by omega)
    have h0 : (0 : Int) ≤ b.natAbs * b.natAbs := Int.mul_nonneg (by omega) (by omega)
    omega
  · have h1 : (3037000500 : Int) * 3037000500 ≤ (b.natAbs : Int) * b.natAbs :=
      Int.mul_le_mul hb hb (by omega) (by omega)
    omega

private theorem sq_pos (b : Int) (hb : b ≠ 0) : 0 < b * b := by
  rw [← Int.natAbs_mul_self']
  exact Int.mul_pos (by omega) (by omega)

private theorem pow_pos_of_ne (c : Int) (hc : 0 < c) (n : Nat) : 1 ≤ c ^ n := by
  have : 0 < c ^ n := Int.pow_pos hc
  omega

/-- 平方が入らないとき、0 以外に平方の 1 乗以上を掛けたものは入らない。 -/
private theorem not_inRange_mul_sq (r b : Int) (q : Nat) (hr : r ≠ 0) (hb : ¬ InRange (b * b)) (hq : q ≠ 0) :
    ¬ InRange (r * (b * b) ^ q) := by
  have hs := sq_gt b hb
  obtain ⟨k, rfl⟩ : ∃ k, q = k + 1 := ⟨q - 1, by omega⟩
  have hk := pow_pos_of_ne (b * b) (by omega) k
  have h1 : 2 ^ 63 < (b * b) ^ (k + 1) := by
    rw [Int.pow_succ (b * b) k]
    have := Int.mul_le_mul_of_nonneg_right (a := 1) (b := (b * b) ^ k) (c := b * b) hk (by omega)
    omega
  unfold InRange
  rcases Int.lt_or_gt_of_ne hr with h | h
  · have := Int.mul_le_mul_of_nonneg_right (a := r) (b := -1) (c := (b * b) ^ (k + 1)) (by omega) (by omega)
    rw [Int.neg_mul, Int.one_mul] at this
    omega
  · have := Int.mul_le_mul_of_nonneg_right (a := 1) (b := r) (c := (b * b) ^ (k + 1)) (by omega) (by omega)
    rw [Int.one_mul] at this
    omega

/-! ### 指数の bit を読む -/

private theorem exp_bit (e : I64) : (e &&& 1#64 != 0#64) = decide (e.toNat % 2 = 1) := by
  have h : (e &&& 1#64).toNat = e.toNat % 2 := by
    rw [BitVec.toNat_and]; exact Nat.and_one_is_mod _
  rw [Bool.eq_iff_iff]
  simp only [bne_iff_ne, ne_eq, decide_eq_true_eq, ← BitVec.toNat_inj, h, BitVec.toNat_ofNat]
  omega

private theorem exp_half (e : I64) (h : e.msb = false) :
    (e.sshiftRight 1).toNat = e.toNat / 2 ∧ (e.sshiftRight 1).msb = false := by
  have e1 : e.sshiftRight 1 = e >>> 1 := by bv_decide
  rw [e1]
  refine ⟨by rw [BitVec.toNat_ushiftRight, Nat.shiftRight_eq_div_pow], by bv_decide⟩

/-! ### loop の不変条件 -/

/-- `powLoop` は、`result * base ^ exp` が入ればその値、入らなければ RangeError。
`result` は 0 でない (0 になるのは `base` が 0 のときだけ)。 -/
private theorem powLoop_spec (fuel : Nat) : ∀ (r b e : I64), e.msb = false → e.toNat < 2 ^ fuel →
    (r.toInt ≠ 0 ∨ b.toInt = 0) →
    powLoop fuel r b e =
      if InRange (r.toInt * b.toInt ^ e.toNat) then .ok (BitVec.ofInt 64 (r.toInt * b.toInt ^ e.toNat))
      else .error .rangeError := by
  induction fuel with
  | zero =>
    intro r b e _ he _
    have : e.toNat = 0 := by omega
    have hr : InRange r.toInt := toInt_range r
    simp only [powLoop, this, Int.pow_zero, Int.mul_one, hr, ↓reduceIte, BitVec.ofInt_toInt]
  | succ fuel ih =>
    intro r b e hm he hrb
    obtain ⟨hq, hqm⟩ := exp_half e hm
    have hsplit : e.toNat = 2 * (e.toNat / 2) + e.toNat % 2 := by omega
    have hpow : b.toInt ^ e.toNat = b.toInt ^ (e.toNat % 2) * (b.toInt * b.toInt) ^ (e.toNat / 2) := by
      rw [Int.mul_pow, ← Int.pow_add, ← Int.pow_add]; congr 1; omega
    have hstage : (if e &&& 1#64 != 0#64 then intMul r b else .ok r) =
        if InRange (r.toInt * b.toInt ^ (e.toNat % 2))
        then .ok (BitVec.ofInt 64 (r.toInt * b.toInt ^ (e.toNat % 2))) else .error .rangeError := by
      rw [exp_bit]
      by_cases hbit : e.toNat % 2 = 1
      · simp only [hbit, decide_true, ↓reduceIte, Int.pow_one]; exact intMul_spec r b
      · have h0 : e.toNat % 2 = 0 := by omega
        have hr : InRange r.toInt := toInt_range r
        simp only [h0, Int.pow_zero, Int.mul_one, hr, ↓reduceIte, BitVec.ofInt_toInt]
        simp
    have hp0 : b.toInt ≠ 0 → r.toInt * b.toInt ^ (e.toNat % 2) ≠ 0 := fun hb =>
      Int.mul_ne_zero (by omega) (Int.pow_ne_zero hb)
    have hpr : b.toInt = 0 → InRange (r.toInt * b.toInt ^ (e.toNat % 2)) := fun hb => by
      rcases Nat.mod_two_eq_zero_or_one e.toNat with h | h
      · rw [h, Int.pow_zero, Int.mul_one]; exact toInt_range r
      · rw [h, hb, Int.pow_one, Int.mul_zero]; unfold InRange; omega
    have hz : (e.sshiftRight 1 == 0#64) = decide (e.toNat / 2 = 0) := by
      rw [Bool.eq_iff_iff]
      simp only [beq_iff_eq, decide_eq_true_eq, ← BitVec.toNat_inj, hq, BitVec.toNat_ofNat]
    rw [hpow, ← Int.mul_assoc]
    simp only [powLoop, hstage, hz]
    generalize r.toInt * b.toInt ^ (e.toNat % 2) = p at hp0 hpr
    by_cases hp : InRange p
    · simp only [hp, ↓reduceIte]
      by_cases hq0 : e.toNat / 2 = 0
      · simp only [hq0, decide_true, ↓reduceIte, Int.pow_zero, Int.mul_one, hp]
      · simp only [hq0, decide_false, Bool.false_eq_true, ↓reduceIte, intMul_spec b b]
        by_cases hs : InRange (b.toInt * b.toInt)
        · simp only [hs, ↓reduceIte]
          rw [ih _ _ _ hqm (by omega), toInt_ofInt_of_inRange hp, toInt_ofInt_of_inRange hs, hq]
          rw [toInt_ofInt_of_inRange hp, toInt_ofInt_of_inRange hs]
          by_cases hb : b.toInt = 0
          · right; rw [hb]; rfl
          · left; exact hp0 hb
        · have hb : b.toInt ≠ 0 := by
            intro hb; apply hs; rw [hb]; unfold InRange; omega
          simp only [hs, ↓reduceIte, not_inRange_mul_sq p b.toInt _ (hp0 hb) hs hq0]
    · have hb : b.toInt ≠ 0 := fun hb => hp (hpr hb)
      have h1 := pow_pos_of_ne (b.toInt * b.toInt) (by
        have := sq_pos b.toInt hb; omega) (e.toNat / 2)
      simp only [hp, ↓reduceIte, not_inRange_mul p _ hp h1]

/-- `**` (`mrb_int_pow`): 指数が負なら Float の側。0 以上なら、数学の `base ^ exp` が 64bit に入ればその値、
入らなければ RangeError (途中の桁あふれは、最後の値が入らないときにだけ起きる)。 -/
theorem intPow_spec (b e : I64) :
    intPow b e = if e.toInt < 0 then .float
                 else .int (if InRange (b.toInt ^ e.toInt.toNat) then .ok (BitVec.ofInt 64 (b.toInt ^ e.toInt.toNat))
                            else .error .rangeError) := by
  unfold intPow
  by_cases he : e.toInt < 0
  · simp only [(slt_zero_iff e).mpr he, he, ↓reduceIte]
  · have hs : e.slt 0#64 = false := by
      rw [Bool.eq_false_iff]; exact fun h => he ((slt_zero_iff e).mp h)
    have hm : e.msb = false := by
      rw [Bool.eq_false_iff]; intro h; rw [BitVec.msb_eq_decide] at h
      exact he (BitVec.toInt_neg_iff.mpr (by simp at h; omega))
    have hn : e.toInt.toNat = e.toNat := by
      rw [BitVec.toInt_eq_toNat_of_msb hm]; rfl
    simp only [hs, he, Bool.false_eq_true, ↓reduceIte, hn]
    rw [powLoop_spec 64 1#64 b e hm e.isLt (Or.inl (by decide)), toInt_one, Int.one_mul]

/-- 指数 0 は底に関わらず 1 (`0 ** 0` も)。 -/
theorem intPow_zero (b : I64) : intPow b 0#64 = .int (.ok 1#64) := by
  have h1 : InRange 1 := by unfold InRange; omega
  rw [intPow_spec]; simp [h1]

end MrbInt
