/-
シフトを 32bit の回路で: 32bit のシフタ (幅 0..31) を半分ずつに使う 64bit のシフトと、幅の読み方 (負なら逆向き、
大きさが 64 以上か)、左に出たときの桁あふれの判定 (シフトして戻すと元に戻らない) が、C の写し
(`intLshift` / `intRshift`) と同じであること。全部 `bv_decide`。
-/
import Std.Tactic.BVDecide
import MrbInt.Halves
import MrbInt.Lemmas

namespace MrbInt

/-- 64bit の左シフト (幅 0..63) を半分ずつで。32bit のシフタに渡す幅はどれも 0..31。 -/
def shl64Halves (a : I64) (n : BitVec 6) : I64 :=
  let k : W32 := (n.extractLsb' 0 5).zeroExtend 32
  if n.msb then join (lo a <<< k) 0#32
  else join ((hi a <<< k) ||| ((lo a >>> 1) >>> (31#32 - k))) (lo a <<< k)

/-- 64bit の算術右シフト (幅 0..63) を半分ずつで。 -/
def sar64Halves (a : I64) (n : BitVec 6) : I64 :=
  let k : W32 := (n.extractLsb' 0 5).zeroExtend 32
  if n.msb then join ((hi a).sshiftRight' 31#32) ((hi a).sshiftRight' k)
  else join ((hi a).sshiftRight' k) ((lo a >>> k) ||| ((hi a <<< 1) <<< (31#32 - k)))

/-- `<<` (`right = false`) と `>>` (`right = true`) を半分ずつで。返すのは値と RangeError の旗。
幅は符号 (上位の半分の最上位 bit) で向きを決め、大きさが 63 以下かを上位の半分と下位の上 26bit で見る。
左に出すときは、シフトしてから同じ幅だけ算術右シフトで戻し、元の値に戻らなければ桁あふれ。 -/
def shift64Halves (right : Bool) (val width : I64) : I64 × Bool :=
  let wh := hi width
  let wl := lo width
  let neg := wh.msb
  let n : BitVec 6 := if neg then (0#32 - wl).extractLsb' 0 6 else wl.extractLsb' 0 6
  let small :=
    if neg then wh == 0xffffffff#32 && wl.extractLsb' 6 26 == 0x3ffffff#26 && wl.extractLsb' 0 6 != 0#6
    else wh == 0#32 && wl.extractLsb' 6 26 == 0#26
  let isMin := wh == 0x80000000#32 && wl == 0#32
  let left := right == neg
  let s := shl64Halves val n
  (if left then s else if small then sar64Halves val n else if (hi val).msb then -1#64 else 0#64,
   left && ((right && isMin) || (!eqHalves val 0#64 && (!small || !eqHalves (sar64Halves s n) val))))

/-- 半分ずつの左シフト = 64bit の左シフト。 -/
theorem shl64Halves_eq (a : I64) (n : BitVec 6) : shl64Halves a n = a <<< n := by
  unfold shl64Halves join hi lo; bv_decide

/-- 半分ずつの算術右シフト = 64bit の算術右シフト。 -/
theorem sar64Halves_eq (a : I64) (n : BitVec 6) : sar64Halves a n = a.sshiftRight' n := by
  unfold sar64Halves join hi lo; bv_decide

/-! ### C の写しを「値と旗」の形に直す (場合分けは同じまま) -/

private def numShiftErr (val width : I64) : Bool :=
  if width.slt 0#64 then false
  else if (0#64).slt val then shiftWidthMax.slt width || (intMax.sshiftRight' width).slt val
  else shiftWidthMax.slt width || val.slt (intMin.sshiftRight' width)

private def numShiftVal (val width : I64) : I64 :=
  if width.slt 0#64 then
    if width == intMin || shiftWidthMax.sle (-width) then
      if val.slt 0#64 then -1#64 else 0#64
    else val.sshiftRight' (-width)
  else if (0#64).slt val then val <<< width
  else if width == shiftWidthMax then intMin
  else val <<< width

private theorem numShift_eq (val width : I64) :
    numShift val width = if numShiftErr val width then none else some (numShiftVal val width) := by
  unfold numShift numShiftErr numShiftVal
  simp only [mul_one_shiftLeft]
  repeat' split
  all_goals simp_all

private def lshErr (val width : I64) : Bool :=
  !(width == 0#64) && !(width == intMin) && !(val == 0#64) && numShiftErr val width

private def lshVal (val width : I64) : I64 :=
  if width == 0#64 then val else if width == intMin then shiftedOut val
  else if val == 0#64 then val else numShiftVal val width

private theorem intLshift_eq (val width : I64) :
    intLshift val width = flagResult (lshVal val width, lshErr val width) := by
  unfold intLshift lshVal lshErr flagResult
  rw [numShift_eq]
  repeat' split
  all_goals simp_all

private def rshErr (val width : I64) : Bool :=
  !(width == 0#64) && (width == intMin || (!(val == 0#64) && numShiftErr val (-width)))

private def rshVal (val width : I64) : I64 :=
  if width == 0#64 then val else if val == 0#64 then val else numShiftVal val (-width)

private theorem intRshift_eq (val width : I64) :
    intRshift val width = flagResult (rshVal val width, rshErr val width) := by
  unfold intRshift rshVal rshErr flagResult
  rw [numShift_eq]
  repeat' split
  all_goals simp_all

private theorem flagResult_congr {p : I64 × Bool} {v : I64} {e : Bool} (he : p.2 = e) (hv : e = false → p.1 = v) :
    flagResult p = flagResult (v, e) := by
  obtain ⟨v0, e0⟩ := p
  simp only at he hv
  subst he
  cases e0
  · rw [hv rfl]
  · rfl

/-- `<<` を半分ずつで = `intLshift` (値も RangeError も)。 -/
theorem shift64Halves_left_eq (val width : I64) :
    flagResult (shift64Halves false val width) = intLshift val width := by
  rw [intLshift_eq]
  apply flagResult_congr
  · simp only [shift64Halves, shl64Halves, sar64Halves, eqHalves, join, hi, lo, lshErr, numShiftErr,
      shiftWidthMax, intMax, intMin]
    bv_decide
  · simp only [lshVal, numShiftVal]
    repeat' split
    all_goals
      simp only [shift64Halves, shl64Halves, sar64Halves, eqHalves, join, hi, lo, lshErr, numShiftErr,
        shiftedOut, shiftWidthMax, intMax, intMin] at *
      bv_decide

/-- `>>` を半分ずつで = `intRshift` (値も RangeError も)。 -/
theorem shift64Halves_right_eq (val width : I64) :
    flagResult (shift64Halves true val width) = intRshift val width := by
  rw [intRshift_eq]
  apply flagResult_congr
  · simp only [shift64Halves, shl64Halves, sar64Halves, eqHalves, join, hi, lo, rshErr, numShiftErr,
      shiftWidthMax, intMax, intMin]
    bv_decide
  · simp only [rshVal, numShiftVal]
    repeat' split
    all_goals
      simp only [shift64Halves, shl64Halves, sar64Halves, eqHalves, join, hi, lo, rshErr, numShiftErr,
        shiftWidthMax, intMax, intMin] at *
      bv_decide

end MrbInt
