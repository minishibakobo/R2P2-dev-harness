/-
乗算を 32bit の回路で: 32×32→64 の符号無しの乗算器を 4 回 (部分積) と、32bit ずつの足し込み。
下位 64bit が `a * b` (切り詰めた積)、上位 64bit (符号の補正の後) が下位の符号拡張でなければ桁あふれ、
が C の写し (`intMul` と `mrb_int_mul_overflow`) と同じであること。

部分積の足し込み (加算だけ) は `bv_decide`。積そのもの (128bit の積 = 数学の積) は SAT では重いので、
`BitVec 128` の環の等式と `toInt` で示す。
-/
import Std.Tactic.BVDecide
import MrbInt.Halves
import MrbInt.Overflow

namespace MrbInt

/-- 32×32→64 の符号無しの乗算器。 -/
def mulu32 (x y : W32) : I64 := x.zeroExtend 64 * y.zeroExtend 64

/-- 4 つの部分積 (`ll` `lh` `hl` `hh`) を 32bit ずつ足し込んで、積の下位 64bit と桁あふれの旗を作る。
`mid` は 2^32 の桁 (32bit の値 3 つの和)。上位 64bit は符号無しの積の上位から、負の側の補正
(`a` が負なら `b` を、`b` が負なら `a` を引く) をしたもの。 -/
def mulCombine (ll lh hl hh a b : I64) : I64 × Bool :=
  let mid : I64 := (hi ll).zeroExtend 64 + (lo lh).zeroExtend 64 + (lo hl).zeroExtend 64
  let low := join (lo mid) (lo ll)
  let upper := hh + (hi lh).zeroExtend 64 + (hi hl).zeroExtend 64 + (hi mid).zeroExtend 64
  let upperS := upper - (if (hi a).msb then b else 0#64) - (if (hi b).msb then a else 0#64)
  (low, upperS != (if (hi low).msb then -1#64 else 0#64))

/-- 64bit の乗算を 32×32→64 の部分積 4 つで。返すのは切り詰めた積と、符号付きの桁あふれ。 -/
def mul64Halves (a b : I64) : I64 × Bool :=
  mulCombine (mulu32 (lo a) (lo b)) (mulu32 (lo a) (hi b)) (mulu32 (hi a) (lo b)) (mulu32 (hi a) (hi b)) a b

/-! ### 足し込み (加算だけ。部分積は自由な変数) -/

/-- 足し込みの中身を 128bit で読んだもの。 -/
private def wide (ll lh hl hh a b : I64) : BitVec 128 :=
  ll.zeroExtend 128 + (lh.zeroExtend 128 + hl.zeroExtend 128) * 0x100000000#128
    + hh.zeroExtend 128 * 0x10000000000000000#128
    - (if a.msb then b.zeroExtend 128 * 0x10000000000000000#128 else 0#128)
    - (if b.msb then a.zeroExtend 128 * 0x10000000000000000#128 else 0#128)

private theorem combine_low (ll lh hl hh a b : I64) :
    (mulCombine ll lh hl hh a b).1 = (wide ll lh hl hh a b).truncate 64 := by
  simp only [mulCombine, wide, join, hi, lo]; bv_decide

private theorem combine_flag (ll lh hl hh a b : I64) :
    (mulCombine ll lh hl hh a b).2 =
      !((-0x8000000000000000#128).sle (wide ll lh hl hh a b)
        && (wide ll lh hl hh a b).sle 0x7fffffffffffffff#128) := by
  simp only [mulCombine, wide, join, hi, lo]; bv_decide

/-! ### 部分積と、値を半分に分ける式 (128bit で) -/

/-- 32×32 の積は 64bit からあふれない。 -/
private theorem zx_mulu32 (x y : W32) : (mulu32 x y).zeroExtend 128 = x.zeroExtend 128 * y.zeroExtend 128 := by
  apply BitVec.eq_of_toNat_eq
  have hx := x.isLt
  have hy := y.isLt
  have hxy : x.toNat * y.toNat < 2 ^ 32 * 2 ^ 32 := Nat.mul_lt_mul'' hx hy
  have x64 : x.toNat % 2 ^ 64 = x.toNat := Nat.mod_eq_of_lt (by omega)
  have y64 : y.toNat % 2 ^ 64 = y.toNat := Nat.mod_eq_of_lt (by omega)
  have x128 : x.toNat % 2 ^ 128 = x.toNat := Nat.mod_eq_of_lt (by omega)
  have y128 : y.toNat % 2 ^ 128 = y.toNat := Nat.mod_eq_of_lt (by omega)
  simp only [mulu32, BitVec.toNat_setWidth, BitVec.toNat_mul, BitVec.zeroExtend, x64, y64, x128, y128]
  omega

private theorem zx_split (a : I64) :
    a.zeroExtend 128 = (hi a).zeroExtend 128 * 0x100000000#128 + (lo a).zeroExtend 128 := by
  unfold hi lo; bv_decide

private theorem sx_split (a : I64) :
    a.signExtend 128 = (hi a).zeroExtend 128 * 0x100000000#128 + (lo a).zeroExtend 128
      - (if a.msb then 0x10000000000000000#128 else 0#128) := by
  unfold hi lo; bv_decide

/-- 部分積の和と符号の補正 = 符号拡張どうしの積 (`BitVec 128` の環の等式。2^64 * 2^64 は 0)。 -/
private theorem wide_ring (ah al bh bl : BitVec 128) (sa sb : Bool) :
    al * bl + (al * bh + ah * bl) * 0x100000000#128 + ah * bh * 0x10000000000000000#128
      - (if sa then (bh * 0x100000000#128 + bl) * 0x10000000000000000#128 else 0#128)
      - (if sb then (ah * 0x100000000#128 + al) * 0x10000000000000000#128 else 0#128)
    = (ah * 0x100000000#128 + al - (if sa then 0x10000000000000000#128 else 0#128))
      * (bh * 0x100000000#128 + bl - (if sb then 0x10000000000000000#128 else 0#128)) := by
  cases sa <;> cases sb <;> simp only [Bool.false_eq_true, ↓reduceIte] <;> grind

/-- 回路が足し込むものを 128bit で読むと、符号拡張どうしの積。 -/
private theorem wide_eq (a b : I64) :
    wide (mulu32 (lo a) (lo b)) (mulu32 (lo a) (hi b)) (mulu32 (hi a) (lo b)) (mulu32 (hi a) (hi b)) a b
      = a.signExtend 128 * b.signExtend 128 := by
  unfold wide
  rw [zx_mulu32, zx_mulu32, zx_mulu32, zx_mulu32, zx_split a, zx_split b, sx_split a, sx_split b]
  exact wide_ring _ _ _ _ _ _

/-- 128bit の積は数学の積そのもの (あふれない)。 -/
private theorem toInt_wide (a b : I64) : (a.signExtend 128 * b.signExtend 128).toInt = a.toInt * b.toInt := by
  have ha := toInt_range a
  have hb := toInt_range b
  have hab : (a.toInt * b.toInt).natAbs ≤ 2 ^ 63 * 2 ^ 63 := by
    rw [Int.natAbs_mul]; exact Nat.mul_le_mul (by omega) (by omega)
  rw [BitVec.toInt_mul, BitVec.toInt_signExtend_of_le (by omega), BitVec.toInt_signExtend_of_le (by omega)]
  exact Int.bmod_eq_of_le (by omega) (by omega)

/-- 32×32→64 の部分積 4 つの乗算 = 64bit の乗算。桁あふれの旗も C の判定と同じ。 -/
theorem mul64Halves_eq (a b : I64) : mul64Halves a b = (a * b, mulOverflow a b) := by
  have hw := wide_eq a b
  have ht := toInt_wide a b
  unfold mul64Halves
  apply Prod.ext
  · have e : ∀ x : I64, (x.signExtend 128).setWidth 64 = x := by intro x; bv_decide
    rw [combine_low, hw, BitVec.truncate, BitVec.setWidth_mul _ _ (by omega), e, e]
  · rw [combine_flag, hw, Bool.eq_iff_iff, mulOverflow_iff]
    have c1 : (-0x8000000000000000#128).toInt = -2 ^ 63 := by decide
    have c2 : (0x7fffffffffffffff#128).toInt = 2 ^ 63 - 1 := by decide
    rw [Bool.not_eq_true', ← Bool.not_eq_true, Bool.and_eq_true, BitVec.sle_iff_toInt_le, BitVec.sle_iff_toInt_le,
      ht, c1, c2]
    unfold InRange; omega

/-- 32×32→64 の部分積 4 つの乗算 = `*` (OP_MUL)。 -/
theorem mul64Halves_result (a b : I64) : flagResult (mul64Halves a b) = intMul a b := by
  rw [mul64Halves_eq]; rfl

end MrbInt
