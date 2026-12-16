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
- `MrbInt.Halves`   32bit × 2 回 + 桁上げの回路の方式 = 64bit の意味 (加減算、比較)

## 何を示したか

仕様は「数学の整数 (`toInt`) での結果が 64bit に入ればその値、入らなければ例外」の形に揃えてある。
回路は 32bit × 2 回の方式が定義 (C の写し) と同じ、の形。回路の欄の `-` は、まだ証明が無いもの。

| 演算 (C)                              | 定義                    | 仕様                                  | 回路                                |
|---------------------------------------|-------------------------|---------------------------------------|-------------------------------------|
| `+` (OP_ADD)                          | `intAdd`                | `intAdd_spec`                         | `add64Halves_eq`                    |
| `-` (OP_SUB)                          | `intSub`                | `intSub_spec`                         | `sub64Halves_eq`                    |
| `*` (OP_MUL)                          | `intMul`                | `intMul_spec`                         | -                                   |
| `+` `-` 即値 (OP_ADDI / OP_SUBI)      | `intAddi` `intSubi`     | `intAddi_spec` `intSubi_spec`         | (加減算の回路に即値を入れる)        |
| 同、局所変数 (OP_ADDILV / OP_SUBILV)  | `intAddilv` `intSubilv` | `intAddilv_eq_intAddi` (`Subi` も)    | (同上)                              |
| `/` (OP_DIV、`mrb_div_int_value`)     | `intDiv`                | `intDiv_spec`                         | -                                   |
| `%` (`int_mod`)                       | `intMod`                | `intMod_spec` `intMod_sign`           | -                                   |
| `/` と `%`                            |                         | `intDiv_intMod_identity`              | -                                   |
| `divmod` (`intdivmod`)                | `intDivmod`             | `intDivmod_spec`                      | -                                   |
| `<<` (`int_lshift`)                   | `intLshift`             | `intLshift_spec` `intLshift_min`      | -                                   |
| `>>` (`int_rshift`)                   | `intRshift`             | `intRshift_spec` `intRshift_min` `intRshift_eq_intLshift_neg` | -           |
| `<` (OP_LT)                           | `intLt`                 | `intLt_spec`                          | `ltHalves_eq`                       |
| `<=` (OP_LE)                          | `intLe`                 | `intLe_spec`                          | `leHalves_eq`                       |
| `>` (OP_GT)                           | `intGt`                 | `intGt_spec`                          | `ltHalves_swap_eq`                  |
| `>=` (OP_GE)                          | `intGe`                 | `intGe_spec`                          | `leHalves_swap_eq`                  |
| `==` (OP_EQ)                          | `intEq`                 | `intEq_spec`                          | `eqHalves_eq`                       |
| `&` `\|` `^` (`int_and` `int_or` `int_xor`) | `intAnd` `intOr` `intXor` | `intAnd_spec` `intOr_spec` `intXor_spec` (bit ごと) | (32bit ずつそのまま) |
| `~` (`int_rev`)                       | `intNot`                | `intNot_spec`                         | (同上)                              |

## 入れていないもの

- `-@` と `abs`: mrblib/numeric.rb が `-1 * self` と `self < 0 ? -self : self` に落とすので、`intMul` と `intLt` に帰着する
- `**` (`mrb_int_pow`): 後段
- 乗除算とシフトの回路 (32bit の回路でどう作るか): 後段。今の fpga/rtl/rite_core.sv は 32bit だけ
- Float や他の型との演算、演算子の再定義 (`bop_redefined`)、bigint

## 公理

`#print axioms` で見て、標準の 3 つ (`propext`、`Classical.choice`、`Quot.sound`) と、`bv_decide` が使うごとに置く
公理 (`<定理>._native.bv_decide.ax_*`。SAT の証明 (LRAT) の検査を native code で走らせた結果を信じる、というもの) だけ。
`sorryAx` は無い (warning を error にしてあるので、`sorry` が残れば build が落ちる)。
`bv_decide` の公理に依らないのは `intMul_spec` `mulOverflow_iff` `intAddilv_eq_intAddi` `intSubilv_eq_intSubi`
`intLshift_min` `intRshift_min` `intRshift_eq_intLshift_neg` と `MrbInt.Compare` `MrbInt.Bitwise` の全部
(`intLt_spec` `intLe_spec` `intGt_spec` `intGe_spec` は公理無し)。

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
