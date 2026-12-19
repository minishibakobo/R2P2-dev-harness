/-
ビット演算 (`Integer#&` `|` `^` `~`)。C の `&` `|` `^` `~` は 2 の補数の 64bit の各 bit の演算で、
結果はいつも 64bit に入る (桁あふれも例外も無い)。core の `Int` にはビット演算が無いので、意味は bit ごとに書く。
`~` は数学の整数でも書ける (`-a - 1`)。
-/
import MrbInt.Lemmas

namespace MrbInt

/-- `&` (`int_and`): 各 bit の論理積。 -/
theorem intAnd_spec (a b : I64) (i : Nat) : (intAnd a b).getLsbD i = (a.getLsbD i && b.getLsbD i) :=
  BitVec.getLsbD_and

/-- `|` (`int_or`): 各 bit の論理和。 -/
theorem intOr_spec (a b : I64) (i : Nat) : (intOr a b).getLsbD i = (a.getLsbD i || b.getLsbD i) :=
  BitVec.getLsbD_or

/-- `^` (`int_xor`): 各 bit の排他的論理和。 -/
theorem intXor_spec (a b : I64) (i : Nat) : (intXor a b).getLsbD i = (a.getLsbD i ^^ b.getLsbD i) :=
  BitVec.getLsbD_xor

/-- `~` (`int_rev`): 数学の整数では `-a - 1`。 -/
theorem intNot_spec (a : I64) : (intNot a).toInt = -a.toInt - 1 := by
  unfold intNot
  have := a.isLt
  rw [BitVec.toInt_eq_toNat_cond, BitVec.toInt_eq_toNat_cond, BitVec.toNat_not]
  split <;> split <;> omega

end MrbInt
