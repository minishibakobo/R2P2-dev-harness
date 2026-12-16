/-
除算と剰余。C は 0 側に丸める `/` `%` の結果を直して floor にする。それが数学の floor の除算
(`Int.fdiv` / `Int.fmod`) と同じであることと、恒等式 `a = b * q + r`、`r` の符号と大きさ。
-/
import Std.Tactic.BVDecide
import MrbInt.Overflow

namespace MrbInt

/-! ### `Int` の上で: 0 側の丸め (tdiv / tmod) を C と同じ直し方で floor にする -/

private theorem tmod_facts (x y : Int) (hy : y ≠ 0) :
    y * x.tdiv y + x.tmod y = x ∧
    (0 ≤ x → 0 ≤ x.tmod y) ∧ (x ≤ 0 → x.tmod y ≤ 0) ∧
    (x.tmod y).natAbs < y.natAbs ∧ (x.tmod y).natAbs ≤ x.natAbs := by
  refine ⟨Int.mul_tdiv_add_tmod x y, fun h => Int.tmod_nonneg y h, fun h => ?_, ?_, ?_⟩
  · have := Int.tmod_nonneg y (a := -x) (by omega)
    rw [Int.neg_tmod] at this; omega
  · rw [Int.natAbs_tmod]; exact Nat.mod_lt _ (by omega)
  · rw [Int.natAbs_tmod]; exact Nat.mod_le _ _

/-- C の直し方 (符号が違って割り切れなければ、商から 1 引き、剰余に除数を足す) = floor。 -/
theorem fdiv_fmod_eq_fix (x y : Int) (hy : y ≠ 0) :
    x.fdiv y = (if ¬(x < 0 ↔ y < 0) ∧ x.tmod y ≠ 0 then x.tdiv y - 1 else x.tdiv y) ∧
    x.fmod y = (if ¬(x < 0 ↔ y < 0) ∧ x.tmod y ≠ 0 then x.tmod y + y else x.tmod y) := by
  obtain ⟨e, hn, hp, hl, _⟩ := tmod_facts x y hy
  rcases Int.lt_or_gt_of_ne hy with hy' | hy'
  · apply (Int.fdiv_fmod_unique' hy').mpr
    split
    · rw [Int.mul_sub, Int.mul_one]; omega
    · omega
  · apply (Int.fdiv_fmod_unique hy').mpr
    split
    · rw [Int.mul_sub, Int.mul_one]; omega
    · omega

/-- floor の除算の恒等式と、剰余の符号 (0 か除数と同じ) と大きさ。 -/
theorem fdiv_fmod_props (x y : Int) (hy : y ≠ 0) :
    x = y * x.fdiv y + x.fmod y ∧
    (x.fmod y = 0 ∨ (0 < x.fmod y ↔ 0 < y)) ∧
    (x.fmod y).natAbs < y.natAbs := by
  have e := Int.mul_fdiv_add_fmod x y
  rcases Int.lt_or_gt_of_ne hy with hy' | hy'
  · have := (Int.fdiv_fmod_unique' (a := x) hy').mp ⟨rfl, rfl⟩
    omega
  · have := (Int.fdiv_fmod_unique (a := x) hy').mp ⟨rfl, rfl⟩
    omega

/-! ### C の写し (BitVec) を `Int` に持ち上げる -/

private theorem ne_zero_toInt {y : I64} (hy : y ≠ 0#64) : y.toInt ≠ 0 := by
  intro h; apply hy; apply BitVec.eq_of_toInt_eq; rw [h]; decide

private theorem toInt_neg_one : (-1#64 : I64).toInt = -1 := by decide

private theorem not_min_neg_one {x y : I64} (h : ¬(x = intMin ∧ y = -1#64)) :
    x.toInt ≠ -2 ^ 63 ∨ y.toInt ≠ -1 := by
  by_cases hx : x.toInt = -2 ^ 63
  · by_cases hy' : y.toInt = -1
    · exfalso; apply h
      exact ⟨BitVec.eq_of_toInt_eq (by rw [hx, toInt_intMin]), BitVec.eq_of_toInt_eq (by rw [hy', toInt_neg_one])⟩
    · exact Or.inr hy'
  · exact Or.inl hx

private theorem toInt_sdiv' {x y : I64} (h : ¬(x = intMin ∧ y = -1#64)) :
    (x.sdiv y).toInt = x.toInt.tdiv y.toInt := by
  apply BitVec.toInt_sdiv_of_ne_or_ne
  by_cases hx : x = intMin
  · right; intro e; exact h ⟨hx, e⟩
  · left; exact hx

/-- `div * y` は桁あふれしない (`x` から剰余を引いたもの)。 -/
private theorem toInt_sdiv_mul {x y : I64} (hy : y ≠ 0#64) (h : ¬(x = intMin ∧ y = -1#64)) :
    (x.sdiv y * y).toInt = x.toInt - x.toInt.tmod y.toInt := by
  obtain ⟨e, hn, hp, _, hle⟩ := tmod_facts x.toInt y.toInt (ne_zero_toInt hy)
  have hx := toInt_range x
  rw [Int.mul_comm] at e
  rw [toInt_mul_of_inRange, toInt_sdiv' h]
  · omega
  · rw [toInt_sdiv' h]; unfold InRange; omega

private theorem xor_slt_zero (x y : I64) : (x ^^^ y).slt 0#64 = (x.slt 0#64 != y.slt 0#64) := by
  bv_decide

private theorem slt_zero_ne (x y : I64) :
    (¬ x.slt 0#64 = y.slt 0#64) ↔ ¬(x.toInt < 0 ↔ y.toInt < 0) := by
  have z : (0#64).toInt = 0 := by decide
  simp only [BitVec.slt_eq_decide, z, decide_eq_decide]

/-- C の「直すか」の条件 (`mrb_div_int` の形) を `Int` で読む。 -/
private theorem fix_cond {x y : I64} (hy : y ≠ 0#64) (h : ¬(x = intMin ∧ y = -1#64)) :
    ((x ^^^ y).slt 0#64 && x != x.sdiv y * y) = true ↔
    (¬(x.toInt < 0 ↔ y.toInt < 0) ∧ x.toInt.tmod y.toInt ≠ 0) := by
  have hm := toInt_sdiv_mul hy h
  rw [xor_slt_zero]
  simp only [Bool.and_eq_true, slt_zero_ne, bne_iff_ne, ne_eq, ← BitVec.toInt_inj, hm]
  omega

/-- `mrb_div_int` = 数学の floor の除算 (0 除算と MIN / -1 を除く)。 -/
theorem toInt_divInt {x y : I64} (hy : y ≠ 0#64) (h : ¬(x = intMin ∧ y = -1#64)) :
    (divInt x y).toInt = x.toInt.fdiv y.toInt := by
  have hy' := ne_zero_toInt hy
  obtain ⟨e, hn, hp, hl, hle⟩ := tmod_facts x.toInt y.toInt hy'
  have hx := toInt_range x
  have hyr := toInt_range y
  have ht := toInt_sdiv' h
  have hd := toInt_range (x.sdiv y)
  have one : (1#64).toInt = 1 := by decide
  rw [(fdiv_fmod_eq_fix _ _ hy').1]
  unfold divInt
  simp only [fix_cond hy h]
  split <;> rename_i c
  · rw [toInt_sub_of_inRange, ht, one]
    rw [ht, one]; unfold InRange
    have : x.toInt.tdiv y.toInt ≠ -2 ^ 63 := by
      intro e2; rw [e2] at e; omega
    rw [ht] at hd; omega
  · exact ht

/-- 剰余の本体 (`int_mod` の後半) = 数学の floor の剰余。 -/
private theorem toInt_mod_fix (a b : I64) (hb : b ≠ 0#64) :
    (if (a.slt 0#64 != b.slt 0#64) && a.srem b != 0#64 then a.srem b + b else a.srem b).toInt
      = a.toInt.fmod b.toInt := by
  have hb' := ne_zero_toInt hb
  obtain ⟨e, hn, hp, hl, hle⟩ := tmod_facts a.toInt b.toInt hb'
  have ha := toInt_range a
  have hbr := toInt_range b
  have z : (0#64).toInt = 0 := by decide
  have hs : (a.srem b).toInt = a.toInt.tmod b.toInt := BitVec.toInt_srem a b
  rw [(fdiv_fmod_eq_fix _ _ hb').2]
  have hc : ((a.slt 0#64 != b.slt 0#64) && a.srem b != 0#64) = true ↔
      (¬(a.toInt < 0 ↔ b.toInt < 0) ∧ a.toInt.tmod b.toInt ≠ 0) := by
    simp only [Bool.and_eq_true, slt_zero_ne, bne_iff_ne, ne_eq, ← BitVec.toInt_inj, hs, z]
  simp only [hc]
  split <;> rename_i c
  · rw [toInt_add_of_inRange, hs]
    rw [hs]; unfold InRange; omega
  · exact hs

/-! ### 結果の形で -/

/-- `/` (OP_DIV、`mrb_div_int_value`): 0 除算は ZeroDivisionError、floor の商が 64bit に入らなければ
(MIN / -1 だけ) RangeError、そうでなければ floor の商。 -/
theorem intDiv_spec (x y : I64) :
    intDiv x y = if y.toInt = 0 then .error .zeroDivision
                 else if InRange (x.toInt.fdiv y.toInt) then .ok (BitVec.ofInt 64 (x.toInt.fdiv y.toInt))
                 else .error .rangeError := by
  unfold intDiv
  by_cases hy : y = 0#64
  · subst hy; simp
  · have hy' := ne_zero_toInt hy
    simp only [beq_iff_eq, hy, hy', ↓reduceIte, Bool.and_eq_true]
    by_cases h : x = intMin ∧ y = -1#64
    · obtain ⟨rfl, rfl⟩ := h
      simp only [and_self, ↓reduceIte]
      decide
    · have ht := toInt_divInt hy h
      have hr := toInt_range (divInt x y)
      rw [ht] at hr
      have hr : InRange (x.toInt.fdiv y.toInt) := hr
      simp only [h, hr, ↓reduceIte, ofInt_toInt_eq ht]

/-- `%` (`int_mod`): 被除数が 0 なら 0 (0 % 0 も 0。C の早い戻り)、0 除算は ZeroDivisionError、
そうでなければ floor の剰余 (MIN % -1 は 0)。 -/
theorem intMod_spec (a b : I64) :
    intMod a b = if a.toInt = 0 then .ok 0#64
                 else if b.toInt = 0 then .error .zeroDivision
                 else .ok (BitVec.ofInt 64 (a.toInt.fmod b.toInt)) := by
  unfold intMod
  by_cases ha : a = 0#64
  · subst ha; simp
  · have ha' := ne_zero_toInt ha
    have h1 : (a == 0#64) = false := by simp [ha]
    by_cases hb : b = 0#64
    · subst hb; simp [ha, ha']
    · have hb' := ne_zero_toInt hb
      have h2 : (b == 0#64) = false := by simp [hb]
      simp only [h1, h2, Bool.false_eq_true, ↓reduceIte, ha', hb']
      by_cases h : a = intMin ∧ b = -1#64
      · obtain ⟨rfl, rfl⟩ := h
        decide
      · have h3 : (a == intMin && b == -1#64) = false := by
          rw [Bool.eq_false_iff]; intro e
          simp only [Bool.and_eq_true, beq_iff_eq] at e; exact h e
        simp only [h3, Bool.false_eq_true, ↓reduceIte]
        have := toInt_mod_fix a b hb
        split at this <;> rename_i c <;> simp only [c, Bool.false_eq_true, ↓reduceIte] <;> rw [ofInt_toInt_eq this]

private theorem toInt_of_intMod_ok {a b r : I64} (hb : b ≠ 0#64) (hr : intMod a b = .ok r) :
    r.toInt = a.toInt.fmod b.toInt := by
  have hb' := ne_zero_toInt hb
  have hbr := toInt_range b
  have p := fdiv_fmod_props a.toInt b.toInt hb'
  rw [intMod_spec] at hr
  by_cases ha0 : a.toInt = 0
  · simp only [ha0, ↓reduceIte] at hr
    injection hr with hr; rw [← hr, ha0]; simp [Int.fmod]
  · simp only [ha0, hb', ↓reduceIte] at hr
    injection hr with hr; rw [← hr, BitVec.toInt_ofInt]
    exact Int.bmod_eq_of_le (by omega) (by omega)

private theorem toInt_of_intDiv_ok {a b q : I64} (hb : b ≠ 0#64) (hq : intDiv a b = .ok q) :
    q.toInt = a.toInt.fdiv b.toInt := by
  have hb' := ne_zero_toInt hb
  rw [intDiv_spec] at hq
  by_cases hin : InRange (a.toInt.fdiv b.toInt)
  · simp only [hb', hin, ↓reduceIte] at hq
    injection hq with hq; rw [← hq, BitVec.toInt_ofInt]
    unfold InRange at hin
    exact Int.bmod_eq_of_le (by omega) (by omega)
  · simp only [hb', hin, ↓reduceIte] at hq; cases hq

/-- floor の除算と剰余の恒等式。`a / b` が `q`、`a % b` が `r` なら
`a = b * q + r`、`r` は 0 か `b` と同じ符号、`|r| < |b|`。 -/
theorem div_mod_identity (a b q r : I64) (hb : b ≠ 0#64)
    (hq : intDiv a b = .ok q) (hr : intMod a b = .ok r) :
    a.toInt = b.toInt * q.toInt + r.toInt ∧
    (r.toInt = 0 ∨ (0 < r.toInt ↔ 0 < b.toInt)) ∧
    r.toInt.natAbs < b.toInt.natAbs := by
  rw [toInt_of_intDiv_ok hb hq, toInt_of_intMod_ok hb hr]
  exact fdiv_fmod_props a.toInt b.toInt (ne_zero_toInt hb)

/-- 剰余だけでも (MIN % -1 を含む): `a % b` が `r` (`b ≠ 0`) なら、`r` は 0 か `b` と同じ符号で
`|r| < |b|`、`b` は `a - r` を割り切る。 -/
theorem mod_sign (a b r : I64) (hb : b ≠ 0#64) (hr : intMod a b = .ok r) :
    (r.toInt = 0 ∨ (0 < r.toInt ↔ 0 < b.toInt)) ∧ r.toInt.natAbs < b.toInt.natAbs ∧
    b.toInt ∣ a.toInt - r.toInt := by
  have p := fdiv_fmod_props a.toInt b.toInt (ne_zero_toInt hb)
  rw [toInt_of_intMod_ok hb hr]
  exact ⟨p.2.1, p.2.2, ⟨a.toInt.fdiv b.toInt, by omega⟩⟩

/-- `divmod` (`intdivmod`) は `/` と `%` の組。例外 (0 除算、MIN / -1) は `/` と同じ。 -/
theorem intDivmod_spec (x y : I64) :
    intDivmod x y = (match intDiv x y with
      | .error e => .error e
      | .ok q => match intMod x y with
        | .error e => .error e
        | .ok r => .ok (q, r)) := by
  by_cases hy : y = 0#64
  · subst hy; simp [intDivmod, intDiv]
  · by_cases h : x = intMin ∧ y = -1#64
    · obtain ⟨rfl, rfl⟩ := h; simp [intDivmod, intDiv]
    · have h2 : (y == 0#64) = false := by simp [hy]
      have h3 : (x == intMin && y == -1#64) = false := by
        rw [Bool.eq_false_iff]; intro e
        simp only [Bool.and_eq_true, beq_iff_eq] at e; exact h e
      have z : (0#64).toInt = 0 := by decide
      have hm := toInt_sdiv_mul hy h
      have hs : (x.srem y).toInt = x.toInt.tmod y.toInt := BitVec.toInt_srem x y
      have hsr := toInt_range (x.srem y)
      have e1 : x - x.sdiv y * y = x.srem y := by
        apply BitVec.eq_of_toInt_eq
        rw [toInt_sub_of_inRange, hm, hs]
        · omega
        · rw [hm]; unfold InRange; omega
      have e2 : (x != x.sdiv y * y) = (x.srem y != 0#64) := by
        rw [Bool.eq_iff_iff]
        simp only [bne_iff_ne, ne_eq, ← BitVec.toInt_inj, hm, hs, z]
        omega
      have e4 : intMod x y = .ok (if (x.slt 0#64 != y.slt 0#64) && x.srem y != 0#64
          then x.srem y + y else x.srem y) := by
        unfold intMod
        by_cases hx : x = 0#64
        · subst hx; simp only [beq_self_eq_true, ↓reduceIte]; congr 1; bv_decide
        · have h1 : (x == 0#64) = false := by simp [hx]
          simp only [h1, h2, h3, Bool.false_eq_true, ↓reduceIte]
          split <;> rfl
      rw [e4]
      simp only [intDivmod, intDiv, divInt, h2, h3, Bool.false_eq_true, ↓reduceIte, e1, e2, xor_slt_zero]
      split <;> rfl

end MrbInt
