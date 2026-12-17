/-
mruby の Integer (MRB_INT64、MRB_USE_BIGINT 無し) の意味 (C の写し) と証明。L トラックの L0。

写し元は picoruby 222e523 が submodule で持つ mruby 375c30b (version.h は 4.1.0 だが master の途中)。
host の oracle (build/picoruby-fpga/bin/picoruby) と同じ tree。

- `MrbInt.Basic`    C の写し (`-- C:` で写し元を書く) と、数学の側の `InRange` / `shiftInt`
- `MrbInt.Lemmas`   証明が共有する補題 (`BitVec 64` を `toInt` で読む)
- `MrbInt.Overflow` 加減乗と即値の加減。桁あふれの判定 = 数学の結果が 64bit に入らない
- `MrbInt.DivMod`   floor の除算と剰余、恒等式、0 除算、MIN / -1
- `MrbInt.Shift`    シフト (負の幅は逆向き、入らなければ RangeError)
- `MrbInt.Compare`  比較
- `MrbInt.Bitwise`  ビット演算
- `MrbInt.Pow`      累乗 (2 進の累乗法の途中の桁あふれ = 数学の累乗が 64bit に入らない)
- `MrbInt.Halves`   32bit × 2 回 + 桁上げの回路の方式 = 64bit の意味 (加減算、比較)
- `MrbInt.HalvesMul`   32×32→64 の部分積 4 つの乗算 = `*` と桁あふれの判定
- `MrbInt.HalvesShift` 32bit のシフタを半分ずつに使うシフト = `<<` `>>` (幅の読み方と RangeError も)
- `MrbInt.DivCircuit`  引き戻し法の除算器 (64 歩) と符号の扱い = `/` `%` `divmod`

## 何を示したか

仕様は「数学の整数 (`toInt`) での結果が 64bit に入ればその値、入らなければ例外」の形に揃えてある。
回路は、32bit の回路で作れる方式が定義 (C の写し) と同じ、の形。`flagResult` は回路の出力 (値、RangeError の旗) を結果に読む。
除算器の 1 歩 (64bit のシフト、減算、比較) は 64bit の語のまま書いてあり、32bit × 2 回に割るのは加減算と比較の行の方式。

| 演算 (C)                              | 定義                    | 仕様                                  | 回路                                |
|---------------------------------------|-------------------------|---------------------------------------|-------------------------------------|
| `+` (OP_ADD)                          | `intAdd`                | `intAdd_spec`                         | `add64Halves_eq` `add64Halves_result` |
| `-` (OP_SUB)                          | `intSub`                | `intSub_spec`                         | `sub64Halves_eq` `sub64Halves_result` |
| `*` (OP_MUL)                          | `intMul`                | `intMul_spec`                         | `mul64Halves_eq` `mul64Halves_result` |
| `+` `-` 即値 (OP_ADDI / OP_SUBI)      | `intAddi` `intSubi`     | `intAddi_spec` `intSubi_spec`         | (加減算の回路に即値を入れる)        |
| 同、局所変数 (OP_ADDILV / OP_SUBILV)  | `intAddilv` `intSubilv` | `intAddilv_eq_intAddi` (`Subi` も)    | (同上)                              |
| `/` (OP_DIV、`mrb_div_int_value`)     | `intDiv`                | `intDiv_spec`                         | `divCircuit_eq` (除算器は `udivRestoring_eq`) |
| `%` (`int_mod`)                       | `intMod`                | `intMod_spec` `intMod_sign`           | `modCircuit_eq`                     |
| `/` と `%`                            |                         | `intDiv_intMod_identity`              | (上の 2 つから)                     |
| `divmod` (`intdivmod`)                | `intDivmod`             | `intDivmod_spec`                      | `divmodCircuit_eq`                  |
| `**` (`mrb_int_pow`)                  | `intPow` (`powLoop`)    | `intPow_spec` `intPow_zero`           | (乗算の回路を繰り返す)              |
| `<<` (`int_lshift`)                   | `intLshift`             | `intLshift_spec` `intLshift_min`      | `shift64Halves_left_eq` (`shl64Halves_eq` `sar64Halves_eq`) |
| `>>` (`int_rshift`)                   | `intRshift`             | `intRshift_spec` `intRshift_min` `intRshift_eq_intLshift_neg` | `shift64Halves_right_eq` |
| `<` (OP_LT)                           | `intLt`                 | `intLt_spec`                          | `ltHalves_eq`                       |
| `<=` (OP_LE)                          | `intLe`                 | `intLe_spec`                          | `leHalves_eq`                       |
| `>` (OP_GT)                           | `intGt`                 | `intGt_spec`                          | `ltHalves_swap_eq`                  |
| `>=` (OP_GE)                          | `intGe`                 | `intGe_spec`                          | `leHalves_swap_eq`                  |
| `==` (OP_EQ)                          | `intEq`                 | `intEq_spec`                          | `eqHalves_eq`                       |
| `&` `\|` `^` (`int_and` `int_or` `int_xor`) | `intAnd` `intOr` `intXor` | `intAnd_spec` `intOr_spec` `intXor_spec` (bit ごと) | (32bit ずつそのまま) |
| `~` (`int_rev`)                       | `intNot`                | `intNot_spec`                         | (同上)                              |

`**` は指数が負なら Float の側に出る (`PowResult.float`。MRB_NO_FLOAT なら RangeError "negative power")。その値は
この意味の外で、テストベクトルも「Float になる」ことだけを見る。`powLoop` の回数の上限 (64) は Lean の再帰のためのもので、
`intPow_spec` が上限に届かないことも含めて示している。

## 入れていないもの

- `-@` と `abs`: mrblib/numeric.rb が `-1 * self` と `self < 0 ? -self : self` に落とすので、`intMul` と `intLt` に帰着する
- `**` の指数が負や Float のときの値 (Float の演算)
- 回路の方式と fpga/rtl の対応: 今の fpga/rtl/rite_core.sv は 32bit だけで、ここの方式 (64bit の ALU) の RTL はまだ無い
- 引き戻し法の 1 歩の中の 64bit の語を 32bit × 2 回に割ること (加減算と比較の方式を使う、と書いてあるだけ)
- Float や他の型との演算、演算子の再定義 (`bop_redefined`)、bigint

## 公理

`#print axioms` で見て、標準の 3 つ (`propext`、`Classical.choice`、`Quot.sound`) と、`bv_decide` が使うごとに置く
公理 (`<定理>._native.bv_decide.ax_*`。SAT の証明 (LRAT) の検査を native code で走らせた結果を信じる、というもの) だけ。
`sorryAx` は無い (warning を error にしてあるので、`sorry` が残れば build が落ちる)。`native_decide` は使っていない。
`grind` (`MrbInt.HalvesMul` の環の等式、`MrbInt.DivCircuit` の floor の除算) は公理を足さない。
`bv_decide` の公理に依らないのは `intMul_spec` `mulOverflow_iff` `intAddilv_eq_intAddi` `intSubilv_eq_intSubi`
`intLshift_min` `intRshift_min` `intRshift_eq_intLshift_neg` と `MrbInt.Compare` `MrbInt.Bitwise` の全部
(`intLt_spec` `intLe_spec` `intGt_spec` `intGe_spec` は公理無し)。
`MrbInt.Pow` `MrbInt.HalvesMul` `MrbInt.HalvesShift` `MrbInt.DivCircuit` の定理は全部 `bv_decide` の公理に依る
(`intPow_spec` は指数を半分にする 1 行、`mul64Halves_eq` は部分積の足し込み、`udivRestoring_eq` は 1 歩の bit の式、
`divCircuit_eq` `modCircuit_eq` はそれと絶対値が 0 でないこと)。

## 突き合わせ

`Vectors.lean` (`lake exe vectors`) が定義からテストベクトル (vectors/int64.txt) を吐き、
tools/fpga/lean_vectors_test.rb がその全行を host の oracle (picoruby) の結果と比べる (`rake fpga:lean:check`)。
-/
import MrbInt.Basic
import MrbInt.Lemmas
import MrbInt.Overflow
import MrbInt.DivMod
import MrbInt.Shift
import MrbInt.Compare
import MrbInt.Bitwise
import MrbInt.Halves
import MrbInt.Pow
import MrbInt.HalvesMul
import MrbInt.HalvesShift
import MrbInt.DivCircuit
