# Handoff: 進行を Claude Code Web の session に渡す (2026-12-21)

進行を Mac (板) の session から Claude Code Web の session へ渡す。Mac の session は止まるので、Mac の持ち主の file (CLAUDE.md の「並行開発」の「file の持ち主」) も、cloud が引き継いでよい (同じ節の「引き継ぎ」)。板の作業 (Gowin の合成、SRAM への書き込み、目視) は Mac にしかできないので残す。

- main の先頭: a30329c
- 決まり: CLAUDE.md の「並行開発」。装置の番地の正本は `tools/fpga/mmio.rb`
- 計画: [mruby 4.1 のカバー率](../plans/2026-12-19-fpga-v2-mruby41-coverage.md) (段 2 の「次の一手」に今日の数と理由)、[Chromatic](../plans/2026-12-16-chromatic-rite.md)、乖離表 `docs/fpga-v2-deviations.md` (D116、D175)

## Mac の session でしたこと

| 何 | 中身 |
|---|---|
| PR #41、#42 | C3b の板の段 (合成、SRAM、音とボタンを人が確かめた)。CRuby の gem (serialport ほか) を Gemfile と worktree ごとの `bundle install` に |
| PR #43 | C3c 音ゲー `fpga/rite/rhythm.rb` (rite_core を変えずに、今の命令だけで書いた)。板で遊べた |
| PR #44 | 段 2 の 9 file を accept に。下限 978 → 1,030 |
| main に直接 (user が許した、2026-12-21) | 8a01fed〜a30329c。hash-ext、array-ext、string-ext/string、enum-ext、numeric-ext を accept に。参照の splat の引数の数 (8 bit で切れていた)、`Hash.[]`、`try_convert`、`Array#fill`、`Integer#div` / `Float#div` の Float、64 bit を越える整数の literal (firmware が読み込みで止まっていた) を直した。string-ext の C (24 個) と numeric-ext の C を写した。enum-ext を像に入れた。範囲外 D175 (像に無い ObjectSpace / Fiber / Enumerator) を足した |

最後の状態 (a30329c) を Mac で確かめた数: accept 68 file、範囲内 1,293 / 全 1,468 が全部 host と同じ (2,304 秒、下限 1,293)。gem_accept 44 class、範囲内 633 が全部同じ (1,815 秒)。`tools/fpga/*_test.rb` と `tools/fpga/v2/*_test.rb` は synth_test を除いて全部通った。`bundle exec rake test` は 4 suite が通った。

## 次にやること

1. **小さいヒープと stress を通し直す。** 今日の変更の後、`rake fpga:v2:accept[,0,small]` (下限 `same_min_small.txt` 889) と `rake fpga:v2:stress[inc]` は回していない。上がっていれば下限を上げる
2. **段 3 の続き (カバー率の計画の「段の順」の 3.)。** enum-ext は入れた。次は math (Math が丸ごと無い。三角関数ほかを soft-float で写す、float.rb の D50 の形)、kernel-ext、data / errno / objectspace、fiber、enumerator / enum-lazy。fiber と enumerator が入れば D175 の assert を範囲に戻す
3. **段 4 の残り:** metaprog の C (8 / 36)。string-ext と numeric-ext は test が呼ぶ分だけを写したので、`rake fpga:v2:coverage` で名前の数を測り直す (計画の「いまのカバー率」と「1.」の表は測り直していない)
4. **段 2 の測定の残りの file:** `fpga/v2/inventory/mruby_gem_tests.tsv` のうち、まだ accept に無い file (encoding/string、pack、kernel-ext ほか)。gem を写した後に足す
5. **synth_test:** `tools/fpga/synth_test.rb` の `test_adder_depth_is_the_depth_unit` が Mac で落ちる (FF が 0)。変更の前の main でも落ちるので今日の変更とは関係ない。cloud の yosys で通るかを見る

## cloud の session でしたこと (2026-12-21)

branch `claude/r2p2-dev-harness-handoff-yc5np8`。数と所要時間はカバー率の計画の「次の一手」の 4.〜15. と commit message にある。main へは PR #45、#46 で入れた。

| 次にやること | どうなったか |
|---|---|
| 1. 小さいヒープと stress | main (347e4eb) で `accept[,0,small]` が 889 → 1,204 (1,204.1 秒)、下限を 1,204 に。届かない 89 件は queue と task (D140) と NoMemoryError の 3 件。`stress[inc]` は boot と 11 本が全部 ok (124.7 秒) |
| 2. 段 3 | math (D176、musl の libm の写し)、kernel-ext、objectspace、errno (D178、musl の表)、data (D179) を入れた。test の範囲内は全部 host と同じ。objectspace のために、作りかけの物を ObjectSpace から隠す今の C を写した (D177 は `*args`)。Fiber (D182〜D184、参照に primitive `__fpga_ctx_switch` を足した)、Enumerator、enum-lazy も入れ、段 3 の gem は全部入った |
| 3. metaprog の C | 残りを全部写した (D180、D181)。metaprog の test は範囲内 44 が全部 host と同じ。`public_send` の protected と `remove_method` の印 (MT_REMOVED) も直した |
| 4. 段 2 の残り | object-ext (C を写した)、sprintf (`%f %e %g` の有限の値を写した、D162 の一部を消した)、metaprog を accept に。proc-ext は C を写したが `Proc#parameters` は lv が要る (D181)。ほかは host の build に無い gem か、mruby-regexp (像は picoruby-regexp) |
| 5. synth_test | cloud (Yosys 0.33) では `tools/fpga/synth_test.rb` の 6 件が全部通る (61 秒)。Mac だけ落ちるので、Mac の yosys の版の違いと見ている (Mac では未調査) |

設計の形の回路 (v2 の設計の、firmware を走らせる回路。まだ RTL は無い) に要る物: primitive `__fpga_ctx_switch(v, mode)` (カバー率の計画の 18.〜19.)。今の rite_core は固定の表と回路の C の関数で動き、firmware も primitive も使わないので、今の rite_core には要らない (docs/spec.md §10「rite_coreの層と用語」の「今の形と設計の形」)。中身は `vm_exec_leave` の戻り先を c->prev でなく mrb->c にした形と、作ったばかりの fiber の cibase を頭から走らせる形と、そこで例外を上げる形。fiber の context は mrb_context の後ろに根の context と base_level を持つ (layout.rb の FIBER_CTX_*)。

accept の合否とテストの範囲 (user と決めた、2026-12-21):
- 件数の下限 (`*_min.txt`) をやめ、mspec の tag や test262 の期待の表と同じ「表に無い assert はどれも host と同じ」にした
- テストが host の C のどこに届くかは `rake fpga:v2:gcov` で測る (gcov、率は合否にしない)。理由と先行事例は [accept の方法](../../fpga-v2-accept-method.md)
- gcov で見つけた穴から、mruby-pack の test を accept に、picoruby-gpio の test を gem_accept に入れた

途中で見つけた firmware の不具合 (直した): `__fpga_intern` に heap の String の中の番地を渡していた 3 か所 (`__fpga_intern_copy` を足した)、`__fpga_ary_set` が受け手に send していた所。

cloud の環境で要ったこと:
- Ruby は `bash tools/cloud/setup_yjit.sh` で 4.0.10 (YJIT) を入れる (この session では約 2 分)。この session の環境 (Default) の setup script は 3.3.6 を入れる古い物で、環境「R2P2-dev-harness」の setup script は見えなかった
- `LANG=C.UTF-8` が無いと、firmware_test ほか日本語の注釈を読む道具が US-ASCII で落ちる
- 長い検査は別の git worktree (vendor と build を main checkout への symlink で共有) で `ruby tools/fpga/rake_built.rb` で回す。作業中の checkout で回すと、途中で書き換えた firmware を読んで止まる (一度そうなった)

## cloud の session を閉じた時の状態 (2026-12-24)

この doc を受け取った cloud の session (branch `claude/r2p2-dev-harness-handoff-yc5np8`) は閉じた。作業は全部 main にある (先頭 a053832)。上の「cloud の session でしたこと」は PR #46 までで、その後は次のとおり。数と所要時間はカバー率の計画の 16. から 51. にある。

| PR | 中身 |
|---|---|
| #47、#48 | metaprog の C の残り、sprintf の浮動小数点、object-ext、proc-ext。Fiber、Enumerator、enum-lazy |
| #49 | accept の合否を tag の表に。gcov で test の届く範囲を測る |
| #55、#56、#57 | Machine.sleep、task の中の Fiber、syntax.rb、irep の局所変数の名前 |
| #58 | host の PicoRuby の `local_variables` の不具合を patch で避けた |
| #60、#61 | mruby-method、mruby-binding、欠けていた名前、検査の起動を 1 回に。task と fiber の stack を伸ばす (D140) |
| #62 | D143、集合の演算、mruby の test の C の helper、`instance_eval` の中の task の切り替え、終わった task の余りを返す |
| #63 | 別の cloud の session (branch `claude/v2-ref-speed`) が、参照を Spinel で native でも走らせた ([計画](../plans/2026-12-23-fpga-v2-ref-speed.md))。数はその session が測った物で、この session では測り直していない |

accept は範囲内 1,876 が全部 host と同じ。範囲外は 12 行 (`fpga/v2/accept/scope.tsv`: D31 が 4、D32 が 2、D116 が 5、D188 が 1)。D116 の 5 行は、Spinel があれば accept の全数が一緒に回す (無ければ `rake fpga:v2:accept_heavy`)。小さいヒープは 6 行が収まらない (`scope_small.tsv`)。

残っている作業 (どれも始めていない):

1. **設計の形の回路に要る物。** 参照と firmware は、primitive `__fpga_ctx_switch` と `__fpga_ctx_move`、stack の余りを確かめて `__fpga_op_stack_extend` を呼ぶ罠 (D140)、走っている間も進む tick で `__fpga_task_irq` を呼ぶ所 (D100、カバー率の計画の 44.) を使う。RTL は無い。今の rite_core には要らない (上の「cloud の session でしたこと」の説明のとおり)
2. **参照に無い名前 153 (2026-12-23 の `coverage.tsv` の `n`)。** 多い順に mruby-io 90、picoruby-machine 18、picoruby-io-console 6、picoruby-irq 5。ほかの gem は 3 以下。mruby-io と mruby-dir は D106 と D150、eval は D30 で、今は作らないと決めてある。持ち主のクラスごと無い `noowner` の 559 は、板の周辺機器の gem (psg、dfu、uart ほか) と mruby-io、mruby-dir が大半
3. **確かめが付いていない読み:** `Binding#local_variable_set` の write barrier (`docs/issues/mruby-binding-barrier.md`、host では再現していない)
4. **Mac で見る物:** 下の「Mac に戻った時にすること」、Spinel の macOS での build (高速化の計画の「次にすること」)、Mac でだけ落ちる `synth_test` の `test_adder_depth_is_the_depth_unit`

作業で分かった、次も使う事:
- 起動の像や test に「終わった task の context の大きさ」を見る所を足さない。終わった task は余りを返す (D140)。走っている間の大きさは `stack_test.rb` の `PeakSize` の形で測る
- 小さいヒープで落ちた時は、`ref` の記憶にある estalloc の block を頭から辿り、生きている量、空きの合計、空きの数、一番大きい空きを出すと、足りないのか割れているのかが分かる。確保に失敗した所は、`write_ci` を上書きして `__fpga_raise_nomemory` のフレームが積まれるのを見る
- 確かめる test の file を `-r` で読むと root の context で走り、main のプログラムは task で走る。`Task.run` は task の中では何もしないので、比べるプログラムでは `join` を使う
- container は作業の途中で再起動することがある。長い検査は 1 本ごとに終わりを file に書いておくと、続きから回せる

## Mac に戻った時にすること (2026-12-22)

main を取り込んだ後に、上から順に:

1. **host の PicoRuby を build し直す** (`rake fpga:picoruby`)。PR #58 で `firmware-patches/mrc-utils-unnamed-lv.patch` が増えたため (約束の変更)。原因と再現は `docs/issues/mrc-utils-unnamed-lv.md`。cloud では差分 build で 3 秒、`fpga:rite:check` は 5 本とも ok、`fpga:rite:hex` の生成物に差は無い
2. **次に Pico 2 W を build する時に、この patch が当たって build が通るかを見る。** `rake rp2040:build` にも当たるが、build も実機も確かめていない

upstream (picoruby) への報告は、user の判断でまだしない。

## 守ること

- 説明は日本語で。CI は手で回す時だけ
- merge は確かめてから。accept の合否は「範囲内の assert はどれも host と同じ」(2026-12-21 に件数の下限から変えた。[accept の方法](../../fpga-v2-accept-method.md))。範囲外にするなら scope.tsv (小さいヒープは scope_small.tsv) に理由ごと書き、rake が「passes now」と出した行は外す
- 長い検査の数と所要時間は、計画と commit message に残す
- `fpga/v2/inventory.tsv` と `fpga/v2/inventory/unmatched.tsv` は cloud で作る。Mac で作ると macOS の `Errno` の定数と `cc -E` の違いで中身が変わるので、Mac の版は commit していない
