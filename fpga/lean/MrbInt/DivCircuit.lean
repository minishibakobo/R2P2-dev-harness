/-
除算と剰余を回路で: 引き戻し法 (1 回に 1bit、64 回) の符号無しの除算器と、その前後の符号の扱い
(絶対値で割って、符号を戻し、floor に直す)。これが C の写し (`intDiv` / `intMod`) と同じであること。

除算器の 1 歩は 64bit のシフトと減算と比較で、32bit の回路では `MrbInt.Halves` の方式 (32bit × 2 回) で作る。
ここでは 64bit の語のまま書く。証明は loop の不変条件 (`toNat` で `n / 2^i = q * d + r`) と、`Int` の floor の除算。
-/
import Std.Tactic.BVDecide
import MrbInt.DivMod

namespace MrbInt

/-- 引き戻し法の 1 歩。`s` は (商, 剰余)。剰余を 1bit 左に送って被除数の bit `i` を入れ (65bit)、
除数を引けるなら引いて商に 1 を立てる。 -/
def divStep (n d : I64) (i : Nat) (s : I64 × I64) : I64 × I64 :=
  let r : BitVec 65 := (s.2.zeroExtend 65 <<< 1) ||| (BitVec.ofBool (n.getLsbD i)).zeroExtend 65
  if d.zeroExtend 65 ≤ r then ((s.1 <<< 1) ||| 1#64, (r - d.zeroExtend 65).truncate 64)
  else (s.1 <<< 1, r.truncate 64)

/-- bit `i - 1` から bit 0 まで、上から順に `i` 歩。 -/
def udivLoop (n d : I64) : Nat → I64 × I64 → I64 × I64
  | 0, s => s
  | i + 1, s => udivLoop n d i (divStep n d i s)

/-- 引き戻し法の符号無しの除算器 (64 歩)。返すのは (商, 剰余)。 -/
def udivRestoring (n d : I64) : I64 × I64 := udivLoop n d 64 (0#64, 0#64)

/-- 絶対値を符号無しで (MIN は 2^63)。 -/
def absU (x : I64) : I64 := if x.msb then -x else x

/-- floor の商と剰余を、絶対値どうしの符号無しの除算から。符号が違えば商を負にし、剰余は被除数の符号。
符号が違って割り切れなければ、商から 1 引き、剰余に除数を足す (C の `mrb_div_int` と同じ直し方)。 -/
def divmodCircuit (x y : I64) : I64 × I64 :=
  let s := udivRestoring (absU x) (absU y)
  let diff := x.msb != y.msb
  let fix := diff && s.2 != 0#64
  let qt := if diff then -s.1 else s.1
  let rt := if x.msb then -s.2 else s.2
  (if fix then qt - 1#64 else qt, if fix then rt + y else rt)

/-- `/` を回路で。0 除算と MIN / -1 の検査は C と同じ。 -/
def divCircuit (x y : I64) : Result :=
  if y == 0#64 then .error .zeroDivision
  else if x == intMin && y == -1#64 then .error .rangeError
  else .ok (divmodCircuit x y).1

/-- `%` を回路で。MIN % -1 は除算器がそのまま 0 を出すので、特別扱いは要らない。 -/
def modCircuit (x y : I64) : Result :=
  if y == 0#64 then .error .zeroDivision else .ok (divmodCircuit x y).2

/-! ### 引き戻し法の除算器 = 符号無しの除算 -/

private theorem divStep_inv (n d : I64) (i : Nat) (q r : I64)
    (h : n.toNat / 2 ^ (i + 1) = q.toNat * d.toNat + r.toNat) (hr : r.toNat < d.toNat) :
    n.toNat / 2 ^ i = (divStep n d i (q, r)).1.toNat * d.toNat + (divStep n d i (q, r)).2.toNat
      ∧ (divStep n d i (q, r)).2.toNat < d.toNat := by
  have hd := d.isLt
  have hn : n.toNat / 2 ^ i = 2 * (n.toNat / 2 ^ (i + 1)) + (n.getLsbD i).toNat := by
    rw [BitVec.getLsbD, Nat.toNat_testBit, Nat.pow_succ, ← Nat.div_div_eq_div_mul]; omega
  have hb : (n.getLsbD i).toNat ≤ 1 := by cases n.getLsbD i <;> decide
  have er : ((r.zeroExtend 65 <<< 1) ||| (BitVec.ofBool (n.getLsbD i)).zeroExtend 65).toNat
      = 2 * r.toNat + (n.getLsbD i).toNat := by
    have e : (r.zeroExtend 65 <<< 1) ||| (BitVec.ofBool (n.getLsbD i)).zeroExtend 65
        = r.zeroExtend 65 + r.zeroExtend 65 + (BitVec.ofBool (n.getLsbD i)).zeroExtend 65 := by
      cases n.getLsbD i <;> bv_decide
    rw [e]
    simp only [BitVec.toNat_add, BitVec.toNat_setWidth, BitVec.zeroExtend, BitVec.toNat_ofBool]
    omega
  have hmul : (2 * q.toNat + 1) * d.toNat = 2 * (q.toNat * d.toNat) + d.toNat := by
    rw [Nat.add_mul, Nat.mul_assoc, Nat.one_mul]
  have hq1 : q.toNat ≤ q.toNat * d.toNat := Nat.le_mul_of_pos_right _ (by omega)
  have hnlt : n.toNat / 2 ^ i < 2 ^ 64 := Nat.lt_of_le_of_lt (Nat.div_le_self _ _) n.isLt
  have hz : (d.zeroExtend 65).toNat = d.toNat := by
    simp only [BitVec.zeroExtend, BitVec.toNat_setWidth]; omega
  unfold divStep
  simp only [BitVec.le_def, er, hz]
  split <;> rename_i hc
  · have e1 : (q <<< 1 ||| 1#64) = q + q + 1#64 := by bv_decide
    have eq1 : (q <<< 1 ||| 1#64).toNat = 2 * q.toNat + 1 := by
      rw [e1]; simp only [BitVec.toNat_add, BitVec.toNat_ofNat]; omega
    have eq2 : (BitVec.truncate 64 ((r.zeroExtend 65 <<< 1 ||| (BitVec.ofBool (n.getLsbD i)).zeroExtend 65)
        - d.zeroExtend 65)).toNat = 2 * r.toNat + (n.getLsbD i).toNat - d.toNat := by
      simp only [BitVec.truncate, BitVec.toNat_setWidth, BitVec.toNat_sub, er, hz]; omega
    simp only [eq1, eq2, hmul]
    omega
  · have e1 : (q <<< 1) = q + q := by bv_decide
    have hmul2 : (2 * q.toNat) * d.toNat = 2 * (q.toNat * d.toNat) := Nat.mul_assoc _ _ _
    have eq1 : (q <<< 1).toNat = 2 * q.toNat := by
      rw [e1]; simp only [BitVec.toNat_add]; omega
    have eq2 : (BitVec.truncate 64 (r.zeroExtend 65 <<< 1 ||| (BitVec.ofBool (n.getLsbD i)).zeroExtend 65)).toNat
        = 2 * r.toNat + (n.getLsbD i).toNat := by
      simp only [BitVec.truncate, BitVec.toNat_setWidth, er]; omega
    simp only [eq1, eq2, hmul2]
    omega

private theorem udivLoop_inv (n d : I64) : ∀ (i : Nat) (s : I64 × I64),
    n.toNat / 2 ^ i = s.1.toNat * d.toNat + s.2.toNat → s.2.toNat < d.toNat →
    n.toNat = (udivLoop n d i s).1.toNat * d.toNat + (udivLoop n d i s).2.toNat
      ∧ (udivLoop n d i s).2.toNat < d.toNat := by
  intro i
  induction i with
  | zero => intro s h hr; rw [Nat.pow_zero, Nat.div_one] at h; exact ⟨h, hr⟩
  | succ i ih =>
    intro s h hr
    obtain ⟨q, r⟩ := s
    obtain ⟨h1, h2⟩ := divStep_inv n d i q r h hr
    exact ih _ h1 h2

/-- 引き戻し法の除算器は、商と剰余 (符号無し) を出す。 -/
theorem udivRestoring_toNat (n d : I64) (hd : d ≠ 0#64) :
    (udivRestoring n d).1.toNat = n.toNat / d.toNat ∧ (udivRestoring n d).2.toNat = n.toNat % d.toNat := by
  have hd' : 0 < d.toNat := by
    rcases Nat.eq_zero_or_pos d.toNat with h | h
    · exact absurd (BitVec.eq_of_toNat_eq h) hd
    · exact h
  have h0 : n.toNat / 2 ^ 64 = 0 := Nat.div_eq_of_lt n.isLt
  obtain ⟨h1, h2⟩ := udivLoop_inv n d 64 (0#64, 0#64) (by simp [h0]) (by simpa using hd')
  unfold udivRestoring
  generalize (udivLoop n d 64 (0#64, 0#64)).1.toNat = Q at h1
  generalize (udivLoop n d 64 (0#64, 0#64)).2.toNat = R at h1 h2
  have hq : n.toNat / d.toNat = Q := by
    rw [h1, Nat.mul_comm, Nat.mul_add_div hd', Nat.div_eq_of_lt h2, Nat.add_zero]
  have hr : n.toNat % d.toNat = R := by
    rw [h1, Nat.mul_comm, Nat.mul_add_mod, Nat.mod_eq_of_lt h2]
  exact ⟨hq.symm, hr.symm⟩

/-- 引き戻し法の除算器 = 符号無しの除算と剰余 (`BitVec` の `/` と `%`)。 -/
theorem udivRestoring_eq (n d : I64) (hd : d ≠ 0#64) : udivRestoring n d = (n / d, n % d) := by
  obtain ⟨h1, h2⟩ := udivRestoring_toNat n d hd
  apply Prod.ext
  · apply BitVec.eq_of_toNat_eq; rw [h1, BitVec.toNat_udiv]
  · apply BitVec.eq_of_toNat_eq; rw [h2, BitVec.toNat_umod]

/-! ### 符号の扱い = floor の除算 (`Int` で) -/

/-- 絶対値どうしの商 `Q` と剰余 `R` から、符号を戻して floor に直したものが `Int.fdiv` / `Int.fmod`。 -/
private theorem fdiv_fmod_abs (X Y Q R : Int) (hY : Y ≠ 0) (hA : (X.natAbs : Int) = Y.natAbs * Q + R)
    (hR0 : 0 ≤ R) (hR : R < Y.natAbs) :
    X.fdiv Y = (if ¬(X < 0 ↔ Y < 0) ∧ R ≠ 0 then (if (X < 0 ↔ Y < 0) then Q else -Q) - 1
                else (if (X < 0 ↔ Y < 0) then Q else -Q)) ∧
    X.fmod Y = (if ¬(X < 0 ↔ Y < 0) ∧ R ≠ 0 then (if X < 0 then -R else R) + Y
                else (if X < 0 then -R else R)) := by
  rcases Int.lt_or_gt_of_ne hY with hy | hy
  · apply (Int.fdiv_fmod_unique' hy).mpr
    have e : (Y.natAbs : Int) = -Y := by omega
    rw [e] at hA hR
    by_cases hx : X < 0 <;> by_cases hr : R = 0 <;> grind
  · apply (Int.fdiv_fmod_unique hy).mpr
    have e : (Y.natAbs : Int) = Y := by omega
    rw [e] at hA hR
    by_cases hx : X < 0 <;> by_cases hr : R = 0 <;> grind

private theorem toNat_absU (x : I64) : (absU x).toNat = x.toInt.natAbs := by
  have := x.isLt
  unfold absU
  rw [BitVec.msb_eq_toInt]
  by_cases h : x.toInt < 0
  · simp only [h, decide_true, ↓reduceIte, BitVec.toNat_neg]
    rw [BitVec.toInt_eq_toNat_cond] at h ⊢
    split at h <;> split <;> omega
  · simp only [h, decide_false, Bool.false_eq_true, ↓reduceIte]
    rw [BitVec.toInt_eq_toNat_cond] at h ⊢
    split at h <;> split <;> omega

/-- 回路の商と剰余を数学の整数で読むと、floor の商 (MIN / -1 を除く) と floor の剰余。 -/
private theorem divmodCircuit_toInt (x y : I64) (hy : y ≠ 0#64) :
    (¬(x = intMin ∧ y = -1#64) → (divmodCircuit x y).1.toInt = x.toInt.fdiv y.toInt) ∧
    (divmodCircuit x y).2.toInt = x.toInt.fmod y.toInt := by
  have hay : absU y ≠ 0#64 := by unfold absU; bv_decide
  obtain ⟨hq, hr⟩ := udivRestoring_toNat (absU x) (absU y) hay
  rw [toNat_absU, toNat_absU] at hq hr
  have hy' := ne_zero_toInt hy
  have hB : 0 < y.toInt.natAbs := by omega
  have hdm := Nat.div_add_mod x.toInt.natAbs y.toInt.natAbs
  have hlt := Nat.mod_lt x.toInt.natAbs hB
  have hle : x.toInt.natAbs / y.toInt.natAbs ≤ y.toInt.natAbs * (x.toInt.natAbs / y.toInt.natAbs) :=
    Nat.le_mul_of_pos_left _ hB
  have h2 : 2 ≤ y.toInt.natAbs → 2 * (x.toInt.natAbs / y.toInt.natAbs) ≤ x.toInt.natAbs := fun h => by
    have := Nat.mul_le_mul_right (x.toInt.natAbs / y.toInt.natAbs) h
    omega
  have h1 : y.toInt.natAbs = 1 → x.toInt.natAbs / y.toInt.natAbs = x.toInt.natAbs := fun h => by
    rw [h, Nat.div_one]
  have hf := fdiv_fmod_abs x.toInt y.toInt (x.toInt.natAbs / y.toInt.natAbs : Nat) (x.toInt.natAbs % y.toInt.natAbs : Nat)
    hy' (by rw [← Int.natCast_mul, ← Int.natCast_add, hdm]) (by omega) (by omega)
  have hxr := toInt_range x
  have hyr := toInt_range y
  have hm1 : y = -1#64 ↔ y.toInt = -1 := by rw [← BitVec.toInt_inj]; rfl
  rw [hf.1, hf.2]
  unfold divmodCircuit
  simp only
  generalize (udivRestoring (absU x) (absU y)).1 = q at hq
  generalize (udivRestoring (absU x) (absU y)).2 = r at hr
  generalize x.toInt.natAbs / y.toInt.natAbs = Q at *
  generalize x.toInt.natAbs % y.toInt.natAbs = R at *
  have hr0 : (r != 0#64) = decide (R ≠ 0) := by
    rw [Bool.eq_iff_iff]; simp only [bne_iff_ne, ne_eq, decide_eq_true_eq, ← BitVec.toNat_inj, hr, BitVec.toNat_ofNat]
  simp only [BitVec.msb_eq_toInt, hr0, eq_intMin_iff_toInt, hm1]
  have hq64 := q.isLt
  have hr64 := r.isLt
  have hy64 := y.isLt
  by_cases hx : x.toInt < 0 <;> by_cases hyn : y.toInt < 0 <;> by_cases hR : R = 0 <;>
    simp [hx, hyn, hR] <;>
    simp only [BitVec.toInt_eq_toNat_cond, BitVec.toNat_neg, Int.bmod_def] at * <;> omega

/-! ### 結果の形で -/

/-- 回路の `/` = `intDiv` (0 除算、MIN / -1 の RangeError、floor の商)。 -/
theorem divCircuit_eq (x y : I64) : divCircuit x y = intDiv x y := by
  rw [intDiv_spec]
  unfold divCircuit
  by_cases hy : y = 0#64
  · subst hy; simp
  · have hy' := ne_zero_toInt hy
    have h0 : (y == 0#64) = false := by simp [hy]
    simp only [h0, hy', Bool.false_eq_true, ↓reduceIte]
    by_cases h : x = intMin ∧ y = -1#64
    · obtain ⟨rfl, rfl⟩ := h
      rfl
    · have h3 : (x == intMin && y == -1#64) = false := by
        rw [Bool.eq_false_iff]; intro e
        simp only [Bool.and_eq_true, beq_iff_eq] at e; exact h e
      have ht := (divmodCircuit_toInt x y hy).1 h
      have hr : InRange (x.toInt.fdiv y.toInt) := by rw [← ht]; exact toInt_range _
      simp only [h3, hr, Bool.false_eq_true, ↓reduceIte, ofInt_toInt_eq ht]

/-- 回路の `%` = `intMod` (0 除算、floor の剰余。MIN % -1 は 0)。 -/
theorem modCircuit_eq (x y : I64) : modCircuit x y = intMod x y := by
  rw [intMod_spec]
  unfold modCircuit
  by_cases hy : y = 0#64
  · subst hy; simp
  · have hy' := ne_zero_toInt hy
    have h0 : (y == 0#64) = false := by simp [hy]
    simp only [h0, hy', Bool.false_eq_true, ↓reduceIte, ofInt_toInt_eq (divmodCircuit_toInt x y hy).2]

/-- 回路の商と剰余の組 = `divmod` (`intDivmod`)。 -/
theorem divmodCircuit_eq (x y : I64) :
    intDivmod x y = (match divCircuit x y with
      | .error e => .error e
      | .ok q => match modCircuit x y with
        | .error e => .error e
        | .ok r => .ok (q, r)) := by
  rw [divCircuit_eq, modCircuit_eq, intDivmod_spec]
  cases intDiv x y <;> cases intMod x y <;> rfl

end MrbInt
