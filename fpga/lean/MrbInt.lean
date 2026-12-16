/-
mruby 4.1.1 の Integer (MRB_INT64、bigint 無し) の意味 (C の写し) と証明。

- `MrbInt.Basic`    C の写し (`-- C:` で写し元を書く)
- `MrbInt.Halves`   32bit × 2 回 + 桁上げの回路の方式 = 64bit の意味 (加減算、比較)
- `MrbInt.Overflow` 桁あふれの判定 = 数学の結果が 64bit に入らない (加減乗)
- `MrbInt.DivMod`   floor の除算と剰余、恒等式、0 除算、MIN / -1
- `MrbInt.Shift`    シフト (負の幅は逆向き、入らなければ RangeError)
-/
import MrbInt.Basic
import MrbInt.Halves
import MrbInt.Overflow
import MrbInt.DivMod
import MrbInt.Shift
