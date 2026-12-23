# FPGA v2: 参照インタプリタと全数検査の高速化

参照 v2 (`tools/fpga/v2/ref.rb`) を速くし、全数の検査の時間を縮める計画と記録。
検査の道具を変えるので、変える前と後で、どの program も同じ終わり方をすることを合格条件にする (下の「正しさの確かめ方」)。

## 基準 (2026-12-23、3bfb1db、cloud 4 core、Ruby 4.0.10 + YJIT)

全数の時間 (coverage の計画の 43. と 45.): accept 38 分 29 秒 (38 億命令)、小さいヒープ 40 分 17 秒、gem_accept 7 分 6 秒、fuzz[100,1] 1 分 30 秒、
stress[inc] 13 分 25 秒、gc_test 15 分 28 秒、ref_test 6 分 33 秒、math_test 5 分 16 秒、accept_heavy 155 分 50 秒。

代表の短い負荷: 起動 (1,914 万命令) と、accept の 4 file の起動の後の頭の 400 万命令 (ほかの仕事無しの 1 本)。

| 負荷 | M 命令/秒 |
|---|---|
| 起動 | 0.463 |
| string | 0.379 |
| array-ext-array | 0.631 |
| hash | 0.525 |
| kernel | 0.685 |

命令の内訳 (起動と hash の頭、2,314 万命令): primitive 12.3%、フレームを積む呼び出し 2.7%、罠 0.06%。残りの 85% は回路の中で終わる命令。

## プロファイル (hash の頭 300 万命令、stackprof、自分の時間)

| 所 | 割合 |
|---|---|
| 記憶の読み書き (`IO::Buffer#get_value` / `set_value`) | 25.7% |
| 命令の振り分け (`step` と、文字列の `case` の `String#===`) | 19.5% |
| CRuby の GC (`[tag, 値]` の Array と `args` の Array) | 6.6% |
| 命令の読み出し (`fetch`、自分の時間) | 6.8% |
| `exec` | 3.7% |
| `prim_call`、`reg`、`setreg`、`ret`、`enter`、`dispatch` ほか | どれも 3% 以下 |

飛び抜けた 1 か所は無く、CRuby の method 呼び出しと確保が薄く広がっている。

## 候補の比較

命令ループと記憶だけの小さい核 (IO::Buffer の記憶、16 バイトの値、7 種の命令、`while` で足し込む program) を 1 つのソースで書き、両方で走らせた。

| 候補 | 小さい核の M 命令/秒 | CRuby 比 |
|---|---|---|
| CRuby 4.0.10 + YJIT | 2.0 | 1 |
| Spinel (885c891d、`--int-overflow=raise`) | 47.4 | 24 |
| Spinel (`--int-overflow=wrap`) | 51.5 | 26 |

(ほかに 3 本の計算を並べた機械での値)

- CRuby のまま書き直す道は、命令ループと記憶だけに削った核でも 2.0 M 命令/秒なので、今の 0.4〜0.7 M から 3〜5 倍が天井
- Spinel は `IO::Buffer#get_value` / `set_value` を型の symbol が literal なら inline の読み書きにする。`RUBY_ENGINE` の比較は compile の時に決まる

## 決めたこと: 1 つの ref.rb を CRuby と Spinel の両方で走らせる

- 仕様は `ref.rb` の 1 か所のまま。Spinel が compile できる書き方 (型の混ざる Array や値を返さない、`send` を使わない、64bit を越える Integer を作らない) に書き直し、
  CRuby で直接走らせる道も残す。同じ仕様を 2 か所に持たないので、ずれは起きない
- native にした参照は別の process で走る。CRuby の `Ref#run` が、記憶とレジスタを渡し、走り終えた記憶とレジスタを受け取る。
  起動の像の使い回し (`Build.with_booted` の fork) はそのまま使える。呼ぶ側 (accept.rb、build.rb) は変えない
- Spinel が無い機械では CRuby + YJIT で走る (結果は同じ)
- 共有する書き直し (整数での振り分け、確保の削減) は CRuby でも速くする

## 正しさの確かめ方

accept の 85 file、gem の test の 47 class ほか、`fpga/v2/programs`、`fpga/v2/board`、fuzz 100 本の `.mrb` と起動の像を固定し、3bfb1db の ref と新しい ref で走らせて、次が全部同じことを見る:
コンソールの出力、止まった理由、命令の数、stats の全部の数 (罠、GC、primitive、命令ごとの罠)、ヒープの使用量、ピンの変化の列、**記憶 32 MB の SHA-256**。
普通のヒープ、小さいヒープ (GC の検査つき)、`stress[inc]`、stress 64 で比べる。

## 記録

1. (2026-12-23、cloud) ref.rb を CRuby と Spinel の両方で走る形に書き直し、native につないだ (743c66f)
   - 普通のヒープの 251 本 (accept 85、gem 47、programs、board、fuzz 100)、94.8 億命令が、上の「正しさの確かめ方」の全部の項目で 3bfb1db と同じ
   - 走らせた時間の合計 (1 本ずつの和、ほかの計算と並行): 10,089 秒 → 324 秒。accept の string は 821 秒 → 18.4 秒
   - 小さいヒープ、stress[inc]、stress 64 の突き合わせは途中

## 写しの session に戻すこと

`stack_test.rb` の task_slice が、命令の数の上限 (`max_steps: 200_000_000`) で落ちる。user の指示で、この branch では直さず、写しの session (firmware を写す方) に戻す。

- 変更前の 3bfb1db でも同じ: `ruby --yjit tools/fpga/v2/stack_test.rb -n /task_slice/` が `FpgaV2::Ref::Error: step limit 200000000` で 1 error
- 上限を 40 億にすると 669,303,505 命令で終わり、出力は host と同じ (stack を移した数 240,099、clock_tick 30、task_switch 12)
- `task_slice.rb` は D143 の直しで `fpga/v2/programs` に足した物で、`stack_test` は programs を全部拾う。フレームを積むたびに stack を移すので命令が増える
- 743c66f で一度上限を 10 億に上げたが、97548c6 で取り消した。`stack_test.rb` は 3bfb1db と同じ
