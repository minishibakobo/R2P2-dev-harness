/-
演算器のテストベクトルを吐く。`lake exe vectors [出力ファイル]` (引数が無ければ標準出力)。

1 行 = `op a b 結果`。`a` `b` と値の結果は 64bit の 2 の補数を 16 桁の 16 進で。
例外は `RangeError` / `ZeroDivisionError`。比較 (lt / le) の結果は 0 か 1。
op: add sub mul div mod shl shr lt le (shl / shr の `b` はシフトの幅)。
乱数は種を固定した xorshift64* なので、出力はいつも同じ。
-/
import MrbInt.Basic

open MrbInt

def hex16 (x : I64) : String :=
  let s := String.ofList (Nat.toDigits 16 x.toNat)
  "".pushn '0' (16 - s.length) ++ s

def showResult : Result → String
  | .ok v => hex16 v
  | .error .rangeError => "RangeError"
  | .error .zeroDivision => "ZeroDivisionError"

def ofBool (b : Bool) : Result := .ok (if b then 1#64 else 0#64)

/-- 2 項の演算 (名前と意味)。 -/
def binOps : List (String × (I64 → I64 → Result)) :=
  [("add", intAdd), ("sub", intSub), ("mul", intMul), ("div", intDiv), ("mod", intMod),
   ("lt", fun a b => ofBool (intLt a b)), ("le", fun a b => ofBool (intLe a b))]

def shiftOps : List (String × (I64 → I64 → Result)) :=
  [("shl", intLshift), ("shr", intRshift)]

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

def line (name : String) (f : I64 → I64 → Result) (a b : I64) : String :=
  s!"{name} {hex16 a} {hex16 b} {showResult (f a b)}"

def randomLines (name : String) (f : I64 → I64 → Result) (shift : Bool) (n : Nat) (seed : UInt64) :
    List String := Id.run do
  let mut s := seed
  let mut out := #[]
  for _ in [0:n] do
    let (s1, a) := randOperand s
    let (s2, b) := if shift then randWidth s1 else randOperand s1
    s := s2
    out := out.push (line name f a b)
  return out.toList

def allLines : List String := Id.run do
  let mut out : Array String := #[]
  let mut seed : UInt64 := 0x9E3779B97F4A7C15
  for (name, f) in binOps do
    for a in edges do
      for b in edges do
        out := out.push (line name f a b)
    out := out ++ (randomLines name f false 100 seed).toArray
    seed := seed + 0x1000001
  for (name, f) in shiftOps do
    for a in edges do
      for b in widths do
        out := out.push (line name f a b)
    out := out ++ (randomLines name f true 100 seed).toArray
    seed := seed + 0x1000001
  return out.toList

def header : List String :=
  ["# mruby 4.1.1 の Integer (MRB_INT64、bigint 無し) のテストベクトル。fpga/lean の `lake exe vectors` が吐く (手で直さない)。",
   "# 1 行 = op a b 結果。値は 64bit の 2 の補数を 16 桁の 16 進で。例外は RangeError / ZeroDivisionError。lt / le は 0 か 1。"]

def main (args : List String) : IO Unit := do
  let text := String.intercalate "\n" (header ++ allLines) ++ "\n"
  match args with
  | [] => IO.print text
  | path :: _ => IO.FS.writeFile path text
