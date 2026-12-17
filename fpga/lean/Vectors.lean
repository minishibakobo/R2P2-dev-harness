/-
演算器のテストベクトルを吐く。`lake exe vectors [出力ファイル]` (引数が無ければ標準出力)。

1 行 = `op a b 結果`。`a` `b` と値の結果は 64bit の 2 の補数を 16 桁の 16 進で。
例外は `RangeError` / `ZeroDivisionError`。比較の結果は 0 か 1。

- 意味 (MrbInt.Basic): add sub mul div mod / shl shr (`b` はシフトの幅) / lt le gt ge eq / and or xor /
  not (単項。`b` は 0 で、使わない) / addi subi (`b` は 1 byte の即値 0..255。OP_ADDILV / OP_SUBILV も同じ)
- 32bit × 2 回の回路 (MrbInt.Halves): add64h sub64h は `op a b 結果 桁あふれ` (結果は切り詰めた 64bit、
  桁あふれは 0 か 1) / lth leh eqh は 0 か 1
- 乗算の回路 (MrbInt.HalvesMul): mul64h は add64h と同じ形
- シフトの回路 (MrbInt.HalvesShift): shl64h shr64h は shl shr と同じ形 (値か RangeError)
- 除算の回路 (MrbInt.DivCircuit): divc modc は div mod と同じ形
- 累乗 (`mrb_int_pow`): pow (`b` は指数)。指数が負なら `Float` (値は見ない)

乱数は種を固定した xorshift64* なので、出力はいつも同じ。
-/
import MrbInt.Basic
import MrbInt.Halves
import MrbInt.HalvesMul
import MrbInt.HalvesShift
import MrbInt.DivCircuit

namespace MrbInt.Vectors

def hex16 (x : I64) : String :=
  let s := String.ofList (Nat.toDigits 16 x.toNat)
  "".pushn '0' (16 - s.length) ++ s

def showResult : Result → String
  | .ok v => hex16 v
  | .error .rangeError => "RangeError"
  | .error .zeroDivision => "ZeroDivisionError"

def showBool (b : Bool) : String := if b then "1" else "0"

def showHalves (r : I64 × Bool) : String := s!"{hex16 r.1} {showBool r.2}"

/-- 1 byte の即値 (呼ぶ側が 0..255 の `b` だけを渡す)。 -/
def imm (b : I64) : BitVec 8 := b.truncate 8

/-- 演算 (名前と、結果の欄)。 -/
abbrev Op := String × (I64 → I64 → String)

/-- 2 つの値を取る演算。 -/
def binOps : List Op :=
  [("add", fun a b => showResult (intAdd a b)), ("sub", fun a b => showResult (intSub a b)),
   ("mul", fun a b => showResult (intMul a b)), ("div", fun a b => showResult (intDiv a b)),
   ("mod", fun a b => showResult (intMod a b)),
   ("lt", fun a b => showBool (intLt a b)), ("le", fun a b => showBool (intLe a b)),
   ("gt", fun a b => showBool (intGt a b)), ("ge", fun a b => showBool (intGe a b)),
   ("eq", fun a b => showBool (intEq a b)),
   ("and", fun a b => hex16 (intAnd a b)), ("or", fun a b => hex16 (intOr a b)),
   ("xor", fun a b => hex16 (intXor a b)),
   ("add64h", fun a b => showHalves (add64Halves a b)), ("sub64h", fun a b => showHalves (sub64Halves a b)),
   ("lth", fun a b => showBool (ltHalves a b)), ("leh", fun a b => showBool (leHalves a b)),
   ("eqh", fun a b => showBool (eqHalves a b))]

/-- 値とシフトの幅を取る演算。 -/
def shiftOps : List Op :=
  [("shl", fun a b => showResult (intLshift a b)), ("shr", fun a b => showResult (intRshift a b))]

/-- 値と 1 byte の即値を取る演算。 -/
def immOps : List Op :=
  [("addi", fun a b => showResult (intAddi a (imm b))), ("subi", fun a b => showResult (intSubi a (imm b)))]

def showPow : PowResult → String
  | .int r => showResult r
  | .float => "Float"

/-- 乗除算の回路 (2 つの値を取る)。 -/
def circuitOps : List Op :=
  [("mul64h", fun a b => showHalves (mul64Halves a b)),
   ("divc", fun a b => showResult (divCircuit a b)), ("modc", fun a b => showResult (modCircuit a b))]

/-- シフトの回路 (値と幅を取る)。 -/
def shiftCircuitOps : List Op :=
  [("shl64h", fun a b => showResult (flagResult (shift64Halves false a b))),
   ("shr64h", fun a b => showResult (flagResult (shift64Halves true a b)))]

/-- 累乗 (底と指数を取る)。 -/
def powOps : List Op :=
  [("pow", fun a b => showPow (intPow a b))]

/-- 値を 1 つ取る演算 (`b` は使わない)。 -/
def unOps : List Op :=
  [("not", fun a _ => hex16 (intNot a))]

def i (n : Int) : I64 := BitVec.ofInt 64 n

/-- 端の値: 0、±1、MIN、MAX とその隣、32bit の境目、2^62、平方が 2^63 をまたぐ 2 つ。 -/
def edges : List I64 :=
  [i 0, i 1, i (-1), i 2, i (-2), i 3, i (-7),
   intMax, intMin, i (2 ^ 63 - 2), i (-2 ^ 63 + 1),
   i (2 ^ 31 - 1), i (-2 ^ 31), i (2 ^ 32 - 1), i (2 ^ 32), i (-2 ^ 32 - 1),
   i (2 ^ 62), i (-2 ^ 62), i 3037000499, i 3037000500]

/-- シフトの幅の端: 0、±1、32 の前後、63 の前後 (両向き)、MIN、MAX。 -/
def widths : List I64 :=
  [i 0, i 1, i (-1), i 2, i 31, i 32, i 33, i (-32),
   i 62, i 63, i 64, i 65, i (-62), i (-63), i (-64), i (-65),
   i (2 ^ 32), intMax, intMin, i (-2 ^ 63 + 1)]

/-- 指数の端: 0、1、2、負、bit が全部立つもの、62..65、2 の累乗、MAX、MIN。 -/
def exps : List I64 :=
  [i 0, i 1, i 2, i 3, i (-1), i (-2), i 7, i 15, i 31, i 32, i 33, i 39, i 40,
   i 62, i 63, i 64, i 65, i (2 ^ 32), intMax, intMin, i (2 ^ 63 - 2), i (2 ^ 62)]

/-- 即値の端。 -/
def imms : List I64 := [i 0, i 1, i 2, i 127, i 128, i 255]

/-- xorshift64* の 1 歩。 -/
def next (s : UInt64) : UInt64 × UInt64 :=
  let s := s ^^^ (s >>> 12)
  let s := s ^^^ (s <<< 25)
  let s := s ^^^ (s >>> 27)
  (s, s * 0x2545F4914F6CDD1D)

/-- 乱数の値。素の 64bit だと桁あふれや 0 以外の商ばかりになるので、大きさを 4 通りに振る。 -/
def randOperand (s : UInt64) : UInt64 × I64 :=
  let (s, r) := next s
  let (s, k) := next s
  let v : I64 := BitVec.ofNat 64 r.toNat
  let bits : Nat := match k.toNat % 4 with
    | 0 => 64
    | 1 => 33
    | 2 => 17
    | _ => 6
  (s, v.sshiftRight (64 - bits))

/-- 乱数の幅 (-70..70)。 -/
def randWidth (s : UInt64) : UInt64 × I64 :=
  let (s, r) := next s
  (s, i ((r.toNat % 141 : Nat) - 70))

/-- 乱数の指数 (-3..24)。 -/
def randExp (s : UInt64) : UInt64 × I64 :=
  let (s, r) := next s
  (s, i ((r.toNat % 28 : Nat) - 3))

/-- 乱数の即値 (0..255)。 -/
def randImm (s : UInt64) : UInt64 × I64 :=
  let (s, r) := next s
  (s, i (r.toNat % 256 : Nat))

/-- 使わない `b` (0)。 -/
def noOperand (s : UInt64) : UInt64 × I64 := (s, i 0)

/-- 演算の組: 演算、`b` の端の値、`b` の乱数。 -/
def groups : List (List Op × List I64 × (UInt64 → UInt64 × I64)) :=
  [(binOps, edges, randOperand), (shiftOps, widths, randWidth), (immOps, imms, randImm),
   (unOps, [i 0], noOperand),
   (circuitOps, edges, randOperand), (shiftCircuitOps, widths, randWidth), (powOps, exps, randExp)]

def line (op : Op) (a b : I64) : String :=
  s!"{op.1} {hex16 a} {hex16 b} {op.2 a b}"

def allLines : List String := Id.run do
  let mut out : Array String := #[]
  let mut seed : UInt64 := 0x9E3779B97F4A7C15
  for (ops, bEdges, randB) in groups do
    for op in ops do
      for a in edges do
        for b in bEdges do
          out := out.push (line op a b)
      let mut s := seed
      for _ in [0:100] do
        let (s1, a) := randOperand s
        let (s2, b) := randB s1
        s := s2
        out := out.push (line op a b)
      seed := seed + 0x1000001
  return out.toList

def header : List String :=
  ["# mruby (picoruby 222e523 の submodule、mruby 375c30b) の Integer (MRB_INT64、bigint 無し) のテストベクトル。fpga/lean の `lake exe vectors` が吐く (手で直さない)。",
   "# 1 行 = op a b 結果。値は 64bit の 2 の補数を 16 桁の 16 進で。例外は RangeError / ZeroDivisionError。比較は 0 か 1。",
   "# shl / shr の b は幅、addi / subi の b は即値 0..255、not は b を使わない。add64h / sub64h / mul64h は 結果 (切り詰めた 64bit) と 桁あふれ (0 か 1)。pow の b は指数で、負なら Float。"]

end MrbInt.Vectors

def main (args : List String) : IO Unit := do
  let text := String.intercalate "\n" (MrbInt.Vectors.header ++ MrbInt.Vectors.allLines) ++ "\n"
  match args with
  | [] => IO.print text
  | path :: _ => IO.FS.writeFile path text
