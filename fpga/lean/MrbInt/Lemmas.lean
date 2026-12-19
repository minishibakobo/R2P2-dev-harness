/-
証明が共有する補題。`BitVec 64` の値を数学の整数 (`toInt`) で読むためのもの。C の写しはここに置かない。
-/
import MrbInt.Basic

namespace MrbInt

theorem toInt_zero : (0#64).toInt = 0 := by decide
theorem toInt_one : (1#64).toInt = 1 := by decide
theorem toInt_intMin : intMin.toInt = -2 ^ 63 := by decide
theorem toInt_intMax : intMax.toInt = 2 ^ 63 - 1 := by decide

/-- 64bit の値は数学の整数として 64bit の符号付きの範囲にある。 -/
theorem toInt_range (a : I64) : -2 ^ 63 ≤ a.toInt ∧ a.toInt < 2 ^ 63 :=
  ⟨BitVec.le_toInt a, BitVec.toInt_lt⟩

theorem eq_zero_iff_toInt (a : I64) : a = 0#64 ↔ a.toInt = 0 := by
  rw [← BitVec.toInt_inj, toInt_zero]

theorem eq_intMin_iff_toInt (a : I64) : a = intMin ↔ a.toInt = -2 ^ 63 := by
  rw [← BitVec.toInt_inj, toInt_intMin]

theorem ne_zero_toInt {a : I64} (h : a ≠ 0#64) : a.toInt ≠ 0 :=
  fun e => h ((eq_zero_iff_toInt a).mpr e)

/-- 数学の値が `n` の 64bit の値は `ofInt 64 n`。 -/
theorem ofInt_toInt_eq {r : I64} {n : Int} (h : r.toInt = n) : BitVec.ofInt 64 n = r := by
  rw [← h]; exact BitVec.ofInt_toInt

/-- 範囲に入る数学の整数は、64bit にしても値が変わらない。 -/
theorem toInt_ofInt_of_inRange {n : Int} (h : InRange n) : (BitVec.ofInt 64 n).toInt = n := by
  unfold InRange at h
  rw [BitVec.toInt_ofInt]
  exact Int.bmod_eq_of_le (by omega) (by omega)

theorem slt_zero_iff (a : I64) : a.slt 0#64 = true ↔ a.toInt < 0 := by
  rw [BitVec.slt_iff_toInt_lt, toInt_zero]

/-- `-a` の数学の値 (MIN 以外)。 -/
theorem toInt_neg_of_ne (a : I64) (h : a.toInt ≠ -2 ^ 63) : (-a).toInt = -a.toInt :=
  BitVec.toInt_neg_of_ne_intMin (fun e => h (by rw [e]; decide))

/-- 2 の累乗を掛けるのは左シフト (`mrb_num_shift` の負の側の `val * ((mrb_int)1 << width)`)。 -/
theorem mul_one_shiftLeft (v w : I64) : v * (1#64 <<< w) = v <<< w := by
  rw [BitVec.shiftLeft_eq' (x := 1#64), ← BitVec.twoPow_eq, BitVec.mul_twoPow_eq_shiftLeft]; rfl

end MrbInt
