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

## Spinel の動的な機能と Fluxpinel (user の補足で確認、885c891d)

- repo での名前は Fluxpinel (`fluxpinel/`)。Spinel の native code と 1 つの runtime を分け合うインタプリタで、`eval`、`define_method`、`method_missing` も走る。
  `spin.toml` の `native_root` で native にする file を決め、残りをインタプリタが走らせ、compile した class を呼ぶ。`make fluxpinel` で別に build する (ruby と libffi が要る)
- 変更前の ref.rb の動的な機能は 2 つだけだった:

  | 使っていた所 | どうしたか |
  |---|---|
  | `x.send(演算子, y)` 4 か所 (算術と比較、よく走る) | 命令ごとの `case` に書き直した。インタプリタに任せる所ではない |
  | `singleton_class.prepend(GcCheck)` (検査を後から付ける) | native では、検査を include した class を別の program として compile する (`ref_native.rb` の `VARIANTS`) |

- 定数を作る `const_set` は `ref_consts.rb` にあり、native には literal にしたソースを渡す
- 残る動的な物は、test が Ref の method を差し替える所だけで、これは CRuby で走る。だから Fluxpinel に任せる物は無く、使っていない
- 命令ループが native のままかの確かめ: 作った program が動的に読むのは libc と libm だけで、Fluxpinel の文字列も無い。callgrind でも時間は `sp_Ref_exec` などの compile した C の関数にある
- 使う場面が出るとすれば、test の差し替えも native で走らせたい時。その時は、差し替えた method の呼び出しがインタプリタへ出るので、速さを測ってから決める

## 正しさの確かめ方

accept の 85 file、gem の test の 47 class ほか、`fpga/v2/programs`、`fpga/v2/board`、fuzz 100 本の `.mrb` と起動の像を固定し、3bfb1db の ref と新しい ref で走らせて、次が全部同じことを見る:
コンソールの出力、止まった理由、命令の数、stats の全部の数 (罠、GC、primitive、命令ごとの罠)、ヒープの使用量、ピンの変化の列、**記憶 32 MB の SHA-256**。
普通のヒープ、小さいヒープ (GC の検査つき)、`stress[inc]`、stress 64 で比べる。

## 記録

1. (2026-12-23、cloud) ref.rb を CRuby と Spinel の両方で走る形に書き直し、native につないだ (743c66f)
   - 普通のヒープの 251 本 (accept 85、gem 47、programs、board、fuzz 100)、94.8 億命令が、上の「正しさの確かめ方」の全部の項目で 3bfb1db と同じ
   - 走らせた時間の合計 (1 本ずつの和、ほかの計算と並行): 10,089 秒 → 324 秒。accept の string は 821 秒 → 18.4 秒
2. (2026-12-23、cloud) 3bfb1db の firmware どうしの突き合わせが終わった。487 本、183.7 億命令が全部の項目で同じ

   | 条件 | 本数 | 億命令 | 変更前 (秒) | 変更後 (秒) |
   |---|---|---|---|---|
   | 普通のヒープ | 251 | 94.8 | 10,089.2 | 324.2 |
   | stress[inc] | 17 | 5.0 | 1,057.6 | 61.6 |
   | 小さいヒープ (GC の検査つき) | 202 | 76.2 | 11,485.1 | 686.9 |
   | stress 64 | 17 | 7.7 | 1,525.3 | 76.8 |

   - 秒は 1 本ずつの和で、ほかの計算と並行。普通のヒープの行だけは、pc の書き方の直し (b7980b4) の前の版で比べた
   - 検査を通しで走らせた時間 (accept_heavy まで 1 つずつ順に): accept 113 秒、小さいヒープ 230 秒、gem_accept 30 秒、fuzz[100,1] 15 秒、
     stress[inc] 47 秒、gc_test 34 秒、ref_test 45 秒、math_test 7 秒、accept_heavy 159 秒 (基準は上の「基準」。stress[inc] は次の項の所で止まる)
   - accept 1,794、gem_accept 655、fuzz 100、accept_heavy 5 が host と同じ。止まったのは 3 つ: 小さいヒープの 2 件 (array-ext と string-ext、
     一覧に無い NoMemoryError)、stress[inc] の `string_chain` (GC の数が足りない)、`stack_test` の task_slice。突き合わせでは、
     どの program も変更前と終わりの状態が同じ
3. (2026-12-23、cloud) 写しの session の branch (4f1089a) を取り込んだ。C の境の判定 (`inline_caller`、D184) は共通の書き方に直した
   - `tools/fpga/v2/*_test.rb` の 16 本が全部合格。task_slice も元の上限の中で終わる

4. (2026-12-23、cloud) 4f1089a の firmware どうしで、4f1089a の ref (変更前の書き方) と新しい ref を突き合わせた。495 本、186.5 億命令が全部の項目で同じ

   | 条件 | 本数 | 億命令 | 変更前 (秒) | 変更後 (秒) |
   |---|---|---|---|---|
   | 普通のヒープ | 253 | 93.6 | 9,884.4 | 341.0 |
   | 小さいヒープ (GC の検査つき) | 204 | 76.4 | 13,400.0 | 634.9 |
   | stress[inc] | 19 | 5.7 | 1,155.7 | 82.9 |
   | stress 64 | 19 | 10.7 | 2,435.3 | 99.2 |

   速さ (ほかの仕事無しの 1 本。変更前は頭の 400 万命令、変更後は頭の 1 億命令なので、起動の行のほかの倍率は目安):

   | 負荷 | 変更前 (M 命令/秒) | 変更後 (M 命令/秒) | 倍 |
   |---|---|---|---|
   | 起動 (1,919 万命令) | 0.566 | 18.2 | 32 |
   | string | 0.528 | 13.4 | 25 |
   | array-ext-array | 0.657 | 23.3 | 35 |
   | hash | 0.742 | 22.9 | 31 |
   | kernel | 0.588 | 16.6 | 28 |

5. (2026-12-23、cloud) 写しの session の 26c3d80 (止まった task の余りを返す b9f80cf) も取り込んだ。`ref.rb` は変わらない。全数の検査:

   | 検査 | 結果 | 秒 |
   |---|---|---|
   | accept | 1,876 / 1,876 | 75 |
   | accept、小さいヒープ | 1,870 / 1,876。違う 6 件は全部 `scope_small.tsv` にあり合格 | 169 |
   | gem_accept | 655 / 655 | 24 |
   | fuzz[100,1] | 100 / 100 | 15 |
   | check、stress[inc]、pins | 合格 | 16、68、6 |
   | accept_heavy | 5 / 5 | 209 |
   | `*_test.rb` 16 本 | 14 本合格、2 本で 1 件ずつ失敗 (下の「写しの session に戻すこと」) | 合計 約 245 |

   この版では新旧の突き合わせをしていない (firmware だけの変更で、`ref.rb` は 4. と同じ)
6. native のプロファイル (26c3d80、起動の後の hash の頭 300 万命令、callgrind の命令の数、合計 16.7 億 = mruby の 1 命令に約 556)。
   `run` (命令の読み出しと振り分け、`step` が開かれている) が約 37% で、うち記憶の読み書き 15%。`exec` が約 20%、値の写し (`copyv`) が約 8%。
   Spinel の boxed の値の比較 (`sp_poly_eq_slow`、`sp_poly_user_cmp`) が約 4% 残っていて、次に削るならここ

7. (2026-12-23、cloud) main (54f3f18、写しの session の変更が PR #62 で入った物) を取り込んだ
   - 5. で落ちていた test 2 件は main の直しで通る。`stack_test` の `PeakSize` は番地の名前だけ `At::ROOT_C` に合わせた。method を差し替えるので CRuby で走る
   - Spinel が無い時は読み込みの時に 1 度知らせる。`fpga:doctor` に有無を出し、`fpga:setup` が Linux で build する (macOS は確かめていないので入れない。CI では省く)
   - 直した不具合: 上の知らせのために足した `Native.missing` が、`Ref` の前に置く module の method でもあったので `Ref#missing` を覆い、
     CRuby の道だけが、無いメソッドを呼んだ所で `ArgumentError` で止まった (5598c67 だけ。native は無事)。`ref_native_test` が見つけた。
     前に置く module (`RunNative`) を `run` と `boot` だけにし、それを見る test を足した
   - 直した版 (2d6788a) の全数の検査。全部合格:

     | 検査 | 結果 | 秒 |
     |---|---|---|
     | accept | 1,876 / 1,876 | 64 |
     | accept、小さいヒープ | 1,870 / 1,876 (違う 6 件は全部 `scope_small.tsv` にある) | 152 |
     | gem_accept | 655 / 655 | 25 |
     | fuzz[100,1] | 100 / 100 | 17 |
     | check、stress[inc]、pins | 合格 | 13、56、6 |
     | accept_heavy | 5 / 5 | 199 |
     | `*_test.rb` 16 本 | 合格 | 合計 222 |
     | Spinel を外した CRuby の道: check と fuzz[30,1] | 合格 | |

## 次にすること

- macOS (clang) で Spinel の build と native の参照を確かめる。通れば `fpga:setup` の対象に足す
- まだ速くするなら、native に残る boxed の値の比較 (6. の約 4%) から
