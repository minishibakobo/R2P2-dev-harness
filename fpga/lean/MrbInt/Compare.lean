/-
比較 (OP_LT / OP_LE / OP_GT / OP_GE / OP_EQ) = 数学の整数での比較。
-/
import MrbInt.Lemmas

namespace MrbInt

/-- `<` (OP_LT)。 -/
theorem intLt_spec (a b : I64) : intLt a b = decide (a.toInt < b.toInt) := BitVec.slt_eq_decide

/-- `<=` (OP_LE)。 -/
theorem intLe_spec (a b : I64) : intLe a b = decide (a.toInt ≤ b.toInt) := BitVec.sle_eq_decide

/-- `>` (OP_GT)。 -/
theorem intGt_spec (a b : I64) : intGt a b = decide (a.toInt > b.toInt) := BitVec.slt_eq_decide

/-- `>=` (OP_GE)。 -/
theorem intGe_spec (a b : I64) : intGe a b = decide (a.toInt ≥ b.toInt) := BitVec.sle_eq_decide

/-- `==` (OP_EQ)。 -/
theorem intEq_spec (a b : I64) : intEq a b = decide (a.toInt = b.toInt) := by
  unfold intEq
  rw [Bool.eq_iff_iff, beq_iff_eq, decide_eq_true_iff, BitVec.toInt_inj]

end MrbInt
