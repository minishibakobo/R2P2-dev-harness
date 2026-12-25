# FPGA v2: mruby 4.1 相当までの不足と範囲外 (issue #30)

FPGA v2 (#4) の目標は「mruby 4.1 相当」。この doc は、参照 v2 (`tools/fpga/v2/ref.rb` と `fpga/firmware`) に何が足りないか、範囲外として外しているものをどう扱うかの正本。issue #30 は議論の場で、決めたことはここと `docs/fpga-v2-deviations.md` に書く。

数字は 2026-12-19 に PR #29 の branch (b83fdef、S7-6 まで) で測った。測り直す時は下の「測り方」を回して、この表を直す。

## 測り方

| 物差し | 道具 | 見るもの |
|---|---|---|
| 命令 | `rake fpga:v2:inventory` が vm.c から `fpga/v2/inventory/ops.tsv` を作る | ops.tsv の命令が全部 ref.rb にあるか |
| test の範囲 | `rake fpga:v2:accept` (`build/fpga/v2accept/summary.tsv` の asserts と in_scope)、範囲外の行は `fpga/v2/accept/scope.tsv` | 範囲内が全部 host と同じか、範囲外がいくつ、何の理由か |
| 名前のカバー率 | `rake fpga:v2:coverage` (`tools/fpga/v2/coverage.rb`)。結果は `fpga/v2/inventory/coverage.tsv` | host にあるメソッドと定数が、参照 v2 の像の上にあるか |

`fpga:v2:coverage` の中身:
- `fpga/v2/inventory.tsv` (host の reflection の行、gem の欄つき) の行ごとに、名前を引く mruby ソースコードを作る。
- 引き方は種類ごとに決まっている: `method_defined?`、`private_method_defined?`、`respond_to?`、`const_defined?`。
- そのソースを、host の PicoRuby と参照 v2 の両方で走らせる。
- host で全部 `y` になることを、物差しの確かめにしている。

結果の読み方:
- `y` (ある)
- `n` (持ち主のクラスはあるが名前が無い)
- `noowner` (持ち主のクラスやモジュールが像に無い)
- `err` (引く途中で例外が出た。参照 v2 に `private_method_defined?` が無い間は、priv の行がこれになる)

名前があるかだけを見ていて、動きが同じかは accept と gem_accept で見る。

## いまのカバー率 (名前は 2026-12-23 に測り直し)

| 物差し | 数 |
|---|---|
| 命令 (vm.c の OP_*) | 119 / 119 が ref.rb にある |
| mruby の test/t と mruby の gem の test (accept) | 範囲内 1,876 (85 file、2026-12-23)。範囲内は全部 host と同じ |
| 名前 (host の 3,075 行) | y 2,363 (77%)、n 153、noowner 559、err 0。2026-12-19 は y 1,268 / 3,073 |
| 名前、mruby-core | 482 / 482 |
| 名前、mruby の gem を含めた mruby 全体 | 1,142 / 1,389 (82%)。無い 247 は全部 mruby-io、mruby-dir、mruby-eval の行 |
| 名前、PicoRuby の gem と gem の付かない物 | 1,221 / 1,686 (72%) |

測り直しは 3,075 行を 160 行ずつに分け、別の process の参照 v2 で並べて引く (4 core で 6m20s)。分ける前は 1 本の process で、10 分を超えても終わらなかった。

test/t は core だけを見ている。mruby の gem の側の test (`mrbgems/*/test`) のうち accept に入っている file は `tools/fpga/v2/accept.rb` の `GEM_TESTS` が正。残っている作業は [handoff](../handoffs/2026-12-21-cloud-takeover.md) の「cloud の session を閉じた時の状態」。

## 1. 像に入っていない mruby の gem

`tools/fpga/v2/build.rb` の `MRBLIB_GEMS` と `C_GEMS` に無い (または一部だけの) gem。数は「ref にある名前 / host の名前」。

| gem | 数 | メモ |
|---|---|---|
| mruby-io、mruby-dir | 3 / 199、0 / 41 | 板の IO は D150。file system は D106 |
| mruby-eval | 0 / 3 | D30 (下の 3.) |

像に入れた残りの gem (metaprog、string-ext、object-ext、method、binding、math、enum-ext、enumerator、enum-lazy、fiber、kernel-ext、random、data、errno、objectspace、numeric-ext、array-ext、hash-ext、proc-ext、sprintf、pack、encoding、task) は、名前が全部ある。

## 2. accept の範囲外の内訳

| 範囲外 | 数 | 本当の理由 | 扱い |
|---|---|---|---|
| D32 (backtick) | 2 | syntax.rb の `External command execution.` と codegen.rb の `register window of calls (#3783)`。ほかの syntax.rb の assert は範囲に戻した | backtick は板に無い |
| D142 (TaskTest を使う task.rb) | 0 | TaskTest は mruby-task の test の C | helper を host と参照の両方に用意してなくした (48.) |
| D31 (mruby-test の C の helper) | 4 | C の macro、NOFREE の文字列、共有の配列、足した region を直接見る assert | firmware に同じ物が無いので外したまま。ほかは helper を用意してなくした (48.) |
| D116 (命令の数の上限) | 5 | CRuby の ref が遅い | Spinel があれば accept の全数が一緒に回す。無ければ `rake fpga:v2:accept_heavy` (45.、52.) |
| D35 (sub / gsub の `` \` `` と `\'`) | 0 | picoruby-regexp を写す前の違い | 範囲に戻した |
| D188 (ヒープを使い切る) | 1 | 結果がヒープの残りの大きさで変わる | 外したまま (45.) |
| D143 (timeslice だけで譲る task) | 0 | 参照の時刻は全 task が待つ時だけ進む (D100) | なくした (44.) |

D30・D33・D34 は assert の本文で外す。test/t では実質 0 件、gem の test では D30 が 1 件。

## 3. 決めたこと

### D30: 板の上のコンパイル (`eval`)

**決めたこと (2026-12-19、user):** 当面、板の上でコンパイルはしない。PC の mrbc で作った `.mrb` を FPGA で走らせる。D30 は範囲外のまま。

**仕組み (なぜ rite_core で `eval` が動かないか):**
- PicoRuby の `eval` は、3 段で動く。
  1. Kernel#eval (C の関数) がコンパイラ (prism と codegen、C の library) を呼ぶ。コンパイラは VM の外にある。
  2. コンパイラが文字列を irep にする。
  3. その irep を VM が実行する。
- Pico 2 W や ESP32 では、VM もコンパイラも同じ CPU の機械語で動く。
- rite_core では VM が回路で、mruby の bytecode しか実行しない。C の関数は firmware (mruby ソースコードへの写し) として VM の上で動く。
- なので、機械語のコンパイラを走らせる場所が FPGA の中に無い。
- 板に送っている picoruby の binary は ARM や Xtensa の機械語なので、FPGA に転送しても走らない。C を mruby の bytecode にする道具も、Ruby で書かれた Ruby のコンパイラも無い。
- コンパイラの C は約 4.9 万行ある: prism.c 23,902 行、codegen.c 7,489 行、encoding.c 5,345 行など (`vendor/picoruby/mrbgems/mruby-compiler`)。

**将来の候補:** Chromatic の板の ESP32 にコンパイルを任せる。
1. FPGA の Kernel#eval (firmware) がソースを ESP32 へ送る。
2. ESP32 がコンパイルして `.mrb` を返す。
3. FPGA がその irep を実行する。

**その前に検討が要る (ESP32 は空いていない):** 板の ESP32 は今、電源の制御などいろいろな役を担っている。rite_core を育てる間、電源管理・充電・メニュー・明るさの操作は公式の ESP32 の firmware と BSP に任せる (docs/spec.md §10 の「設計の指針」、2026-12-20)。コンパイルを足すなら、まず次を調べて決める:
- 今の ESP32 の役 (電源の制御、ほかに何をしているか) と、それに残る資源 (CPU の時間、RAM、flash)
- コンパイラを足した時のトレードオフ (今の役への影響、コンパイル中のメモリ、応答の遅れ)
- FPGA と ESP32 の間の通り道 (何の bus で、どんな形で受け渡すか)
- ESP32 の firmware を、上流の Chromatic の物から差し替えるか、横に足すか。拡張の余地
- ESP32 の flash への書き込みは、人の承認を得てから 1 回ずつ (CLAUDE.md)

### 判断が要らず、写して進めるもの

- **test 専用の C の helper (D31、syntax.rb の TestNotImplement):** 板の機能ではなく比べるための道具なので、accept の側で用意した (48.)。
- **D140 (task 1 つに固定の約 320 KB):** C は realloc で伸ばしているので、それを写して直す。板の RAM も減る。
- **profile の違い (D33 の GC.stat の値。minor GC は 54. で写した):** 外している assert はほぼ無い。板の build 設定の違いとして残す。

## 段の順 (案)

1. syntax.rb を範囲に戻す。TestNotImplement などの test の helper を accept の側で用意する。
2. mruby の gem の test (`mrbgems/*/test`) を accept に入れ、gem ごとに範囲内と範囲外を数える。
3. 像に無い mruby の gem を写す: math → enum-ext → kernel-ext → random → data / errno / objectspace → fiber → enumerator / enum-lazy → method → binding。
4. string-ext・numeric-ext・metaprog の C の残りを写す (string-ext と numeric-ext は 2026-12-21 に test が呼ぶ分を写した)。参照 v2 に `private_method_defined?` が入れば、coverage の err も数えられる。
5. D140 を直す (task の stack と ci を C の realloc の形に)。
6. D116 の上限を上げて戻す。D143 の時刻の模型。

進行中 (PR #29): S7-8 (time / logger / random / picotest の Double)、S7-9 (regexp)。

## 段 2 の測定: mruby の gem の test (2026-12-20)

`tools/fpga/v2/gem_tests_measure.rb` で、`mrbgems/*/test/*.rb` (mruby-task を除く 69 file) を accept と同じ形で host と参照 v2 に走らせた。範囲外の表は使わず、accept と下限は変えていない。
- 結果: file ごとの数を `fpga/v2/inventory/mruby_gem_tests.tsv` に置いた。列は assert の数、host と同じ数、host で OK の数、参照が止まった理由
- 所要時間: cloud の 4 core で 5,787 秒。終わりの 20 分余りは 1 file だけが走っていた (命令の上限の 6 億まで回る file)
- 合計: 2,412 assert のうち、host で OK は 1,134、host と同じは 1,488。表で「not on host」の gem は host の build に無く、host の側も落ちるので、「同じ」の数に意味は無い

読み方:
- **host で OK が多いのに、同じが 0 の file:** data、enum-ext、enum-lazy、enumerator、errno、io (fnmatch、kernel)、method、numeric-ext、eval。上の 1. の「像に入っていない gem」と同じ顔ぶれ。参照の出力の頭を見ると、`uninitialized constant Enumerator` / `Data` / `Errno` / `File` や `undefined method 'drop' for Array` で、assert ごとに Crash になっていた (各 60〜160 秒)。段 3 で写せば数が上がる
- **参照が命令の上限 (6 億) で止まる file:** encoding/string、pack、string-ext/string、regexp/large_program。string-ext/string は下の「次の一手」の 3. で理由を見て accept に入れた
- **参照が call depth で止まる file:** regexp/regexp。picoruby-regexp でなく mruby-regexp の test で、mruby-regexp は host の build に無い
- **すぐ accept に入れられそうな file:** host で OK の assert が全部 host と同じ。random (16 OK)、random-urandom、sleep_test、strftime (host の build には無いが 16 OK)、toplevel-ext、encoding の encoding と symbol、string-ext の numeric と range。hash-ext (OK 38、同じ 32) と array-ext (OK 61、同じ 57) は、少し直せば入る

次の一手:
1. (済、2026-12-21) 「すぐ入れられそう」な 9 file を `Accept::GEM_TESTS` に足した。名前は `<gem から mruby- を除いた物>-<file>` (`random-random`、`string-ext-range` ほか)。範囲外は無し。Mac (Ruby 4.0.10、YJIT) で 9 file だけは 52 assert が全部 host と同じ (347.53 秒)、全 63 file は範囲内 1,030 が全部 host と同じ (1,821.01 秒)。下限を 978 → 1,030 に上げた。小さいヒープの下限は測っていないので変えていない
2. (済、2026-12-21) hash-ext と array-ext を直して入れた。違いの元は 4 つ: 参照が splat の引数の数を 8 bit に切っていた (`values_at(*1000 個)` が 232 個、ref.rb の `CALL_ARGS`)、`Hash.[]` がクラスメソッドからインスタンスの helper `__fpga_copy_identity` を呼んでいた、`Hash.try_convert` と `Array.try_convert` が無かった、`Array#fill` の写しが古い C だった。残る 5 件は像に無い gem (ObjectSpace、Fiber) を使う assert で、範囲外 D175 にした。hash-ext は範囲内 36、array-ext は 59 が全部 host と同じ (357.80 秒、340.51 秒)
3. (済、2026-12-21) string-ext/string が上限で止まる理由: `String character patterns handle long offsets and receiver aliases` が 65,534 文字の pattern で `tr` を呼ぶ。参照の firmware の `tr` は pattern の 1 文字に約 1.2 万命令 (1,000 文字と 4,000 文字で測って長さに比例) で、1 回が約 7.9 億命令になる。回り続けるのでなく遅いだけなので D116 で走らせない。残りを測ると、範囲内 111 のうち host と同じは 54 で、違うのは firmware に無い string-ext の C のメソッド 27 種類だった。段 4 の先取りで string-ext の C (`count`、`delete`、`squeeze`、`swapcase`、`casecmp`、`casecmp?`、`succ`、`next`、`dump`、`insert`、`prepend`、`append_as_bytes`、`hex`、`oct`、`chr`、`clear`、`delete_prefix`、`delete_suffix`、`String.try_convert`、mrblib から呼ぶ `__lines`、`__codepoints`、`__chars`、`__scrub`、`__scrub_chunks`) を写し、111 が全部 host と同じになった (638.03 秒)。`succ` が引く Unicode の英数字の表 (str_alnum.h) は unicase.h と同じく def の literal に置いた
   - accept の全 66 file: 範囲内 1,236 / 全 1,407 が全部 host と同じ (Mac、Ruby 4.0.10、YJIT。2,024.65 秒)。下限を 1,030 → 1,236 に上げた。小さいヒープの下限は測っていないので変えていない
4. 段 3 の順 (math → enum-ext → ...) で gem を写す。(2026-12-21) enum-ext を先に像に入れた (mrblib と C の `__minmax` / `__count`、require の表は host の順で metaprog の後)。enum-ext の test は 44 のうち 40 が host と同じで、残る 4 は Enumerator、Fiber、ObjectSpace を使うので D175 (Enumerator を足した)。その test が頼る numeric-ext の C (段 4) も写した (`even?`、`odd?`、`gcd`、`lcm`、`pow` の剰余の形、`digits`、`bit_length`、`size`、`remainder`、`Integer.sqrt`、`modulo`、Float の定数)。numeric-ext の test は 17 が全部 host と同じ。途中で見つけた違いを 2 つ直した: `Integer#div` と `Float#div` が Float の引数を整数にしていた (今の C は `flo_floor_div`)、64 bit を越える整数の literal (pool の IREP_TT_BIGINT) で firmware が読み込みの所で止まっていた (host は読み込み、`OP_LOADL` で RangeError)
   - accept の全 68 file: 範囲内 1,293 / 全 1,468 が全部 host と同じ (Mac、2,304.27 秒)。下限を 1,236 → 1,293 に上げた。gem_accept は 44 class、範囲内 633 が全部 host と同じ (1,814.98 秒、下限 633 のまま)
   - 小さいヒープ (cloud、a30329c の後の main): `accept[,0,small]` は範囲内 1,293 のうち 1,204 が host と同じ (889 → 1,204、1,204.1 秒)。届かない 89 件は queue 27 と task 59 (task 1 つの約 320 KB で止まる、D140)、array・basicobject・range の 1 件ずつ (NoMemoryError)
5. (2026-12-21、cloud) math を像に入れた (`fpga/firmware/math.rb`、D176)。libm は mruby の正本の外なので、musl 1.2.5 の src/math を写した (exp、log、log2 は glibc と同じ表の版、ほかは fdlibm 系、sqrt は整数の開平で正しく丸める)。表と係数は D51 と同じ文字列の literal の pool、C の double の配列は temp_alloc (D84)
   - mruby-math の test (`math-math`) を accept に入れた: 28 assert のうち、Fiber を使う 1 件は D175、範囲内 27 が全部 host と同じ (38.9 秒)
   - `tools/fpga/v2/math_test.rb`: 22 関数の 1,267 件を CRuby (glibc) とビットで比べ、同じは 1,238、1 ulp は 28 (cbrt が 18)、2 ulp は tanh(0.7) の 1 件 (277 秒)。2 ulp までを確かめる
6. (2026-12-21、cloud) kernel-ext を像に入れた (`fpga/firmware/kernel_ext.rb`、mrblib の thread.rb)。Kernel の fail、caller、caller_locations、`__method__`、`__callee__`、Integer、String、Array、Float、Hash、Thread::Backtrace::Location、Exception#backtrace_locations
   - 頼る C も今の版に写し直した: `mrb_str_len_to_integer` と `mrb_str_len_to_dbl` の badcheck の道 (firmware は止まっていた。sprintf の `%d` に文字列を渡す道も同じ)、MRB_INT_MIN の後の数字の見方、`mrb_exc_backtrace` (packed の backtrace は残し、文字列の配列は `__backtrace__` に置く)、`mrb_type_convert` と `mrb_type_convert_check` の一般の形
   - 像: Thread、Thread::Backtrace、Thread::Backtrace::Location を CORE に (Location は MRB_UNDEF_ALLOCATOR、`new` は init で undef)。firmware のトップレベルの `class A::B::C` (GETMCNST) を読めるようにした
   - kernel-ext の test (`kernel-ext-kernel`): 24 が全部 host と同じ (72.9 秒)。頼る file (string、float、kernel、math-math、exception、string-ext-numeric) も全部同じ (7 file で 7 分 14 秒)
   - 全数 (cloud、1387f78、Ruby 4.0.10 YJIT、4 並列で同時に回した時間):
     - accept 全 70 file: 範囲内 1,344 が全部 host と同じ (参照 3,951,314,211 命令、14 分 55 秒)。下限 1,293 → 1,344
     - 小さいヒープ: 1,255 (1,204 → 1,255、18 分 5 秒)
     - gem_accept: 44 class、範囲内 633 が全部 host と同じ (12 分 44 秒、下限 633 のまま)
     - stress[inc]: boot と 11 本が ok (2 分 2 秒)
     - `tools/fpga/v2/*_test.rb` 13 本: ref_test の `test_arena_is_restored_around_activations` が命令の上限 3,000 万を越えた (3,059 万。main で boot は 1,650 万 → 1,662 万命令、test はもともと上限の手前にあった)。上限を 5,000 万にした。ほかは通った (重い物は softfloat 18 分、ref 12 分、gc 10 分、math 4 分 51 秒)
8. (2026-12-21、cloud) objectspace を像に入れた (`fpga/firmware/objectspace.rb`、`ObjectSpace.count_objects` と `each_object`、gc.c の `mrb_objspace_each_objects`)
   - 今の C は、作りかけの物を ObjectSpace から隠す (クラスを NULL にし、返す前に戻す)。firmware の写しは古い版で、隠していなかった。test が each_object で join の stack を書き換え、参照は板の外の番地を読んで止まった。同じ所を写した: join の stack と結果 (join は今の C の形に写し直した)、Array#inspect、mrb_vformat、Kernel#inspect、Hash#inspect、`__except`、Module#to_s、Range#inspect、hash-ext (values_at、slice、slice!、except、Hash[])、array-ext の集合の演算と uniq、sprintf の結果
   - 隠した物へは send しない (クラスが無い)。push は関数の形 `__fpga_ary_push` にした
   - 写していない所: firmware の def の `*args` の配列 (C は mrb_get_args で詰めた配列を隠す。VM が作るので D177)。refinement の表 (refinement が無い)
   - D175 の印から ObjectSpace を外し、ObjectSpace だけを使う 5 件を範囲に戻した。そのうち array-ext の 2 件は範囲外: `Array#intersection result shrunk from an element #hash` は D42 (khash の set を作らないので `#hash` が呼ばれない)、`Array set operations keep keys reachable from #hash alive` は D116 (4,096 個の key を Ruby の `eql?` で配列を辿って比べ、この assert だけで 3 億 6,936 万命令 (12 分 47 秒) で file の上限 6 億に収まらない。`$t_budget` に入れた)。ObjectSpace だけを使う残り 3 件のうち `Array set operations keep their results out of reach of ObjectSpace` も D116 (`eql?` が毎回 each_object で heap を辿り、D42 では `eql?` が 2 乗の回数呼ばれる。この assert だけで 4 億命令を越える (790 秒))
   - objectspace の test (`objectspace-objectspace`): 14 が全部 host と同じ (`__gc_root_survivors` は test の C の関数で、host も NoMethodError)
   - 次: `fix_include_module` と `fix_prepend_module` (class.c、mrb_objspace_each_objects で既に include した物へ伝える) が写せる。class.rb のコメントが指す D60 は乖離表に行が無い
9. (2026-12-21、cloud) errno を像に入れた (`fpga/firmware/errno.rb`、mrblib の errno.rb、SystemCallError と Errno)。errno の番号と `strerror` の文は D176 と同じく musl 1.2.5 の表を写した (D178、156 のうち 133 が番号を持つ。番号は Linux と同じ)
   - 像の `mrb_init_numeric` に無かった `Fixnum` (Integer の別名) を足した (errno の test が使う)
   - errno の test (`errno-errno`): 13 が全部 host と同じ。integer、module、exception も全部同じ (4 file で 2 分 45 秒、全数の検査と同時に回した時間)
10. (2026-12-21、cloud) 見つけた不具合: firmware の `__fpga_intern` は名前の番地をそのまま表に持つ (mrb_intern_static)。`const_defined?` と `const_get` の文字列の道 (module.rb) と sprintf の `%<name>` は heap の String (path の写し、書式) の中の番地を渡していて、初めての名前のシンボルは String が GC で返された後の記憶を指していた。写しを作る `__fpga_intern_copy` (mrb_intern) を足して、その 3 か所と `__fpga_intern_str` に使った (`__fpga_intern_str` は表にある名前でも malloc していた漏れも無くなった)。errno の表は irep の pool (像の中で動かない) を直に読む
   - errno、module、string、kernel が全部 host と同じ (6 分 12 秒)。kernel の命令の数は回すごとに 2.6 億〜3.5 億で揺れる (sleep と時刻に依る assert)
11. (2026-12-21、cloud) data を像に入れた (`fpga/firmware/data.rb`、mrblib の data.rb)。Data.define のクラスの new、members、読み出しは C の関数の値として firmware の def を写して置く (D10)。5 番目からの読み出しは C が添字を env に持つ cfunc の Proc なので、呼ばれた名前から添字を引く (D179)。キーワードの受け方 (mrb_get_args の `:`) は `__fpga_data_get_kwargs`
   - `__fpga_ary_set` が伸ばす所で受け手に `__fpga_push1` を送っていて、Data の struct (Array でない) で止まった。関数の形 `__fpga_ary_push` にした
   - data の test (`data-data`): 21 が全部 host と同じ (45.2 秒)
12. 全数 (cloud、fb574d9 = objectspace、errno、intern の直し、data の後。Ruby 4.0.10 YJIT):
   - accept 全 73 file: 範囲内 1,394 が全部 host と同じ (参照 4,257,529,830 命令、16 分 6 秒)。下限 1,344 → 1,394
   - 小さいヒープ: 1,305 (1,255 → 1,305、19 分 21 秒)
   - gem_accept: 44 class、範囲内 633 が全部 host と同じ (11 分 15 秒、下限 633 のまま)
   - stress[inc]: boot と 11 本が ok (2 分 11 秒)
   - `tools/fpga/v2/*_test.rb` 13 本: 全部通った (重い物は softfloat 19 分 20 秒、ref 12 分 18 秒、gc 10 分 24 秒、math 5 分 13 秒)
   - 途中の b9f8e96 (objectspace だけ) の accept は範囲内 1,360 が全部同じ (19 分 51 秒、ほかの検査と同時に回した時間)
13. (2026-12-21、cloud) 段 2 の残り (handoff の 4.): host で OK のある gem の test のうち accept に無い物を回した (2 本並べて 2 分 14 秒)。metaprog 13 / 45、object-ext の nil 1 / 4 と object 2 / 7、proc-ext 9 / 16、sprintf 27 / 36 (違う 9 件は全部 D162 の浮動小数点) が host と同じ
   - object-ext の C (NilClass#to_f、to_h、to_i、BasicObject#instance_exec) を写して accept に入れた (nil 4 / 4、object 7 / 7)。instance_exec はキーワードもブロックへ渡す (`__fpga_invoke` の kdict)
   - proc-ext の Proc#parameters は irep の lv (局所変数の名前) を読むが、像の irep は lv を持たない (layout.rb の I_*)。名前を入れるには像の形を変える (D181、下の 16.)
14. (2026-12-21、cloud) sprintf の `%f` `%e` `%g` の有限の値 (D162 で NotImplementedError だった) を写した: `mrb_format_float` を今の C の全部 (桁の数を決める 'e' 'f' 'g' の道、`fixed_width`、`emit_fixed`) に写し直し、sprintf の `fmt_float` と大きさの見積もり (BIT_DIGITS、width と prec の上限) も写した。Float#to_s の 'S' の道も同じ関数を通る
   - 14 の値 × 17 の書式が host と同じ (1 分 23 秒)。sprintf の test (`sprintf-sprintf`) を accept に入れた: 36 が全部 host と同じ。float、string も全部同じ (4 file で 2 分 49 秒)
15. (2026-12-21、cloud) 段 4 の metaprog の C の残り (handoff の 3.) を写した (`fpga/firmware/metaprog.rb`): methods と可視性ごとの一覧、singleton_methods、define_singleton_method、included_modules、instance_methods の一覧、可視性ごとの method_defined?、undefined_instance_methods、class_variables と class_variable_* と remove_class_variable、constants、Module.constants、const_source_location、Module.nesting、global_variables、local_variables
   - khash の集合は firmware の Hash (D180)。像の irep は lv を持たないので local_variables は空の配列 (D181、`mruby-strip -l` の後の C と同じ)
   - 途中で直した: `public_send` は今の C では protected も無条件に拒む (firmware は self と比べていた)。`remove_method` の印を undef (値 0) と分けた (値 4、MT_REMOVED): ROM にあるメソッドを消すと、undef のように親もたどらず NoMethodError になっていた。今は C と同じく親へ進む
   - metaprog の test (`metaprog-metaprog`) を accept に入れた: 45 のうち local_variables の 1 件は D181、範囲内 44 が全部 host と同じ (参照 4 億 6,100 万命令で file の上限 6 億に近い)。module、class、kernel、methods も全部同じ (5 file を 2 本並べて 10 分 46 秒)
16. (2026-12-21、cloud) proc-ext の C (Proc#lambda?、source_location、inspect と to_s、parameters、Kernel#proc) を写して accept に入れた。parameters は aspec から種類だけ (名前は lv が要る、D181)。proc-ext の test: 16 のうち parameters の 1 件は D181、範囲内 15 が全部 host と同じ。proc、kernel も全部同じ (3 file を 2 本並べて 5 分 11 秒、全数の検査と同時)
17. 全数 (cloud、96000b7 = object-ext、sprintf の浮動小数点、metaprog、proc-ext の後。Ruby 4.0.10 YJIT):
   - accept 全 78 file: 範囲内 1,500 が全部 host と同じ (参照 4,904,457,742 命令、19 分 10 秒)。下限 1,394 → 1,500
   - 小さいヒープ: 1,367 (1,305 → 1,367、22 分 57 秒)
   - gem_accept: 44 class、範囲内 633 が全部 host と同じ (11 分 36 秒、下限 633 のまま)
   - stress[inc]: boot と 11 本が ok (2 分 18 秒)
   - `tools/fpga/v2/*_test.rb` 13 本: 全部通った (softfloat 20 分 17 秒、ref 13 分 50 秒、gc 10 分 49 秒、math 5 分 37 秒)
   - 途中の 7a7a910 (object-ext と sprintf だけ) の accept は範囲内 1,441 が全部同じ、小さいヒープは 1,352 (ほかの検査と同時に回した時間で 21 分 33 秒と 27 分 23 秒)
18. (2026-12-21、cloud) Fiber の設計 (写す前に決めたこと):
   - C の VM の道 (`fiber_switch` の vmexec が偽) をそのまま写す。resume、transfer、Fiber.yield は firmware の def (C の関数の写し)。C ではこれらが `mrb->c` を差し替えて戻り、VM の OP_SEND の C の関数の後 (`!ci->u.keep_context`) が新しい context の一番上の ci へ値を置いて cipop する。新しい context の一番上の ci は、その context が前に切り替えた時の C の関数 (resume か yield) の ci
   - 参照 (と回路) に primitive を 1 つ足す: `__fpga_ctx_return(v)`。回路の context を `mrb->c` (firmware が `fiber_switch_context` で置く) に移し、その context の一番上の ci から v で戻る (OP_RETURN と同じ)。呼んだ firmware のフレームは元の context の一番上に残り、次にその context へ切り替わった時に同じ primitive で v を返して戻る
   - 作ったばかりの fiber は C と同じく cibase の上に dummy の ci を積む (`init_fiber` の `ci[1] = ci[0]`)。dummy から戻ると cibase (ブロックの頭) から走る
   - fiber の終わり: cibase から戻る (参照の `ret_base`) と、C の L_RETURN の fiber の道のとおり TERMINATED にして `mrb->c = c->prev`、prev の一番上の ci (resume の firmware のフレーム) から値で戻る。例外が cibase を越える時も prev で上げ直す
   - context は task と同じ mrb_context の形 (layout.rb の CTX_*)。stack と ci の並びは task と同じく固定の大きさで確保し、伸ばさない (D140 と同じ形の乖離。大きさは fiber 用に小さく決める)。GC は MRB_TT_FIBER の物から `mark_context` (prev の鎖も) を辿る
   - C の関数の中からの resume (`ci->cci > 0`、C の vmexec の道) は後で写す。それまでは FiberError ではなく止める (参照の Error) ので、test が通らないことで見える
19. (2026-12-21、cloud) Fiber を像に入れた (`fpga/firmware/fiber.rb`、18. の設計のとおり)。参照に primitive `__fpga_ctx_switch(v, mode)` を足した (0: mrb->c の一番上の ci が待つ SEND へ v を返して続ける、1: 作ったばかりの fiber の cibase を頭から走らせる、2: 一番上の ci で v を上げる)。fiber の終わりは参照の `ret_base` (L_RETURN)、cibase を越えた例外は firmware の `__fpga_throw` (L_RAISE) が prev の context へ移す
   - 設計の形の回路 (まだ RTL は無い。今の rite_core は firmware を走らせない) にもこの primitive が要る。中身は `vm_exec_leave` の、戻り先を c->prev でなく mrb->c にした形
   - 途中で決めたこと: 引数は 15 個以上も窓に広げて置き、`CI_ARGC` に数を (D12)。fiber の根 (C の root_c) は作った時の task の context (D183): host の accept は test を `-r` で root の context で走らせ、firmware は main の task で走らせるため。`fiber_check_cfunc` は `__fpga_run` のフレーム (C では VM の外の mrb_load) から下を見ない (D183)。`mrb_vm_context_nest` の base_level は fiber の context の後ろに持ち、参照の呼び出しの深さの検査に足す
   - stack と ci の並びは固定 (4,096 値と 256 フレーム)、終わった fiber の stack は GC が返す、C の関数の中からの resume は NotImplementedError (D182)
   - fiber の test: fiber 26、fiber2 6 が全部 host と同じ (2 本並べて 1 分 2 秒)。D175 の印から Fiber を外し、Fiber だけを使う 3 件 (hash-ext、enum-ext、math) を範囲に戻した: 全部 host と同じ (2 分 26 秒)
   - 残り: Enumerator と enum-lazy (mrblib だけ、Fiber に依る)。D142 の task の中の fiber の 5 件 (時間切れで譲る task の中の fiber、`$t_norun`) はまだ走らせない
20. (2026-12-21、cloud) Enumerator と enum-lazy を像に入れた (mrblib だけ)。段 3 の gem はこれで全部入った
   - Enumerator#next の fiber の中で、`__send__` が呼んだ each のフレームに cci が付き、Fiber.yield が "can't cross C function boundary" で止まった。C の send と instance_eval の類は VM の中で呼ぶので境目が無い。`fiber_check_cfunc` はこれらの firmware の def が呼んだフレームの cci を数えない (D184。C と同じく ci を置き換える send の道は後で)
   - enumerator 52、enum-lazy 13、enum-ext 44 が全部 host と同じ (3 本並べて 1 分 29 秒、enum-ext だけで 1 分 19 秒)。D175 (像に無い gem) は無くなったので、範囲外の理由と scope.tsv の行を消した
21. 全数 (cloud、775fc34 = Fiber、Enumerator、enum-lazy の後。Ruby 4.0.10 YJIT):
   - accept 全 82 file: 範囲内 1,602 が全部 host と同じ (参照 5,319,459,330 命令、20 分 46 秒)。下限 1,500 → 1,602
   - 小さいヒープ: 1,511 (1,367 → 1,511、25 分 27 秒)
   - gem_accept: 44 class、範囲内 633 が全部 host と同じ (11 分 32 秒、下限 633 のまま)
   - stress[inc]: boot と 11 本が ok (2 分 24 秒)
   - `tools/fpga/v2/*_test.rb`: 13 本全部通った (softfloat 19 分 49 秒、ref 13 分 32 秒、gc 12 分 4 秒、math 5 分 16 秒)
22. (2026-12-21、cloud) accept の合否を件数の下限から「範囲内はどれも host と同じ、範囲外は tag の表」に変えた。理由と先行事例は [accept の方法](../../fpga-v2-accept-method.md)
   - 下限の 4 file (`in_scope_min.txt`、`same_min.txt`、`same_min_small.txt`、`gem_same_min.txt`) を消した
   - 小さいヒープで host と違う範囲内の 91 件 (775fc34 の出力) は、どれも NoMemoryError か pool が尽きての停止だった。それらを `scope_small.tsv` に写した
     - queue 27 件と task 59 件: 停止
     - range 2 件、array・basicobject 各 1 件: NoMemoryError
     - fiber 1 件: SystemStackError の前に NoMemoryError
   - 範囲外で両方 OK になる assert は 1 件 (array-ext の「Array#intersection result shrunk from an element #hash」、D42)。rake が外せる印を出す
   - 合否を変えた 926bb09 で accept_test と gem_accept_test が通った
23. (2026-12-21、cloud) `rake fpga:v2:gcov` を足した。host の C にテストが届いた範囲を gcov で測る
   - 結果: C の行 68.4%、分岐 53.5% (mruby 本体は 72.9%、55.9%)
   - 写し元の C にテストが届かない firmware の def が 113 個ある
   - 数の内訳は [accept の方法](../../fpga-v2-accept-method.md) の「最初の測定」
   - 所要時間: gcov 付きの VM の build が約 6 分、測定が 9.5 秒
24. (2026-12-21、cloud) mruby-pack の test を accept に入れた (`pack-pack`)
   - 範囲内 27 件が全部 host と同じ (参照で 108 秒)
   - 「unpack("U") over every lead byte」(3,072 回の unpack) は 6 億命令の上限を超えた。string の同じ形の assert と同じく D116 にして走らせない (`$t_budget`)
   - scope.tsv の行の検査の道具を直した:
     - 本文を探す `Accept.body` を Prism の木で探す形にした。それまでは行の正規表現で、括弧の無い `assert 'name' do` を見つけられなかった
     - accept_test は tally.rb の名前の一覧を Prism で読む。それまでは正規表現で、`"` を含む名前で割れた
   - gcov の測り直し: 写し元の C に届かない def が 113 → 71 個、C の行 68.4% → 70.0%、分岐 53.5% → 54.8% (mruby 本体は 76.2%、58.3%)。残りで多いのは picoruby-gpio の 15 個
25. (2026-12-21、cloud) firmware に写しがあり test のある板の gem で、gem_accept に無かった 2 つを試した
   - picoruby-gpio: 4 test が全部 host と同じ (21 秒)。`GemAccept::GEMS` に入れた。届かない def は 71 → 67 個 (gpio の残り 11 個は read、write、high? などで、test が呼ばない)
   - picoruby-machine: 22 test のうち 12 が host と違う (51 秒)。signal (SIGINT を捕まえる POSIX の道)、timer の sleep、pin の範囲など。1 件ずつ乖離か不具合かを決めてから入れる
   - gcov の数は回ごとに少し揺れる (mruby 本体の分岐が 11,393 → 11,392)。GC の時機などで C の通る道が変わるため。比べる時は数件の差を誤差と見る
26. 全数 (cloud、40820bf と 2bed77b。firmware は 775fc34 と同じ。Ruby 4.0.10 YJIT。pack と gpio を同時に試したので時間は前より長い):
   - accept 全 83 file: 範囲内 1,630 が全部 host と同じ (参照 5,462,737,485 命令、26 分 23 秒)
   - 小さいヒープ: 範囲内 1,630 のうち 1,495 が host と同じ。新しい合否が metaprog の 44 件で落とした
     - 原因: metaprog の assert は 45 個とも走り終えた後、次の file (report.rb) の task の stack (ci 64 KB と値の stack) が取れずに NoMemoryError になった
     - 例外が起動のフレームまで捕まらず、印字なしで止まっていた
     - 確保の失敗で GC してやり直す道 (`__fpga_realloc_simple`、gc.c の mrb_realloc_simple) は C のとおりで、使用中は約 1.05 MB。連続した領域が取れなかった
     - きっかけ: tally.rb の `$t_budget` に名前を 1 つ足し、ヒープの並びがずれた。件数の下限 (1,511) でも落ちていた
     - 対応: 44 件を `scope_small.tsv` に足した (135 行)。止まった理由が NoMemoryError なら、accept の記録に「halted by NoMemoryError」と書くようにした
     - 小さいヒープの表はヒープの並びで揺れる。揺れた時は、増えた行が NoMemoryError によるものかを確かめてから足す (mspec の `--add-tags` に当たる手順)
   - gem_accept: 45 class、範囲内 637 が全部 host と同じ (gpio を含む、15 分 47 秒)
27. (2026-12-21、cloud) picoruby-machine を gem_accept に入れた
   - firmware に `Machine._sleep_timer` と `_sleep_gpio` (machine.c) を写した。port は host の posix の形 (D110):
     - timer: 止まって待つ sleep で、板のモデルの時計を進める
     - GPIO の起床: 対応しない (NotImplementedError)
   - MachineTest 14 件が全部 host と同じになった
   - SignalTest のうち SIGINT を捕まえる process が要る 5 件は、D110 で範囲外 (板に捕まえる物が無い)
   - gcov: 写し元の C に届かない def は 65 個。gpio を除くと、上流の mruby の test が呼ばない所が大半:
     - autoload、expm1、log1p、Task.list、Data#eql?、Hash#default_proc=、Integer#remainder など
     - `Float#-` と `Float#*` は VM の命令 (OP_SUB、OP_MUL) が数を直接計算するので、host でもメソッドとしては呼ばれない
     - accept の元の test が持たない穴なので、埋めるなら harness で assert を書くことになる (未決)
28. (2026-12-21、cloud) task の中の Fiber (D142 の 17 件) を範囲に戻した
   - firmware の task.rb は fiber を知らない前の task.c の形だった。fiber の中で `Task.current` を呼ぶと、今の context (fiber) から `c - 72` で task を求めて壊れた
   - 今の task.c の形を写した:
     - `mrb_task_running`: resumer を辿る。resumer の無い fiber は ready の RUNNING の task
     - `execute_task`: `t->parked` から再開し、slice が fiber の中で終わったら覚える。`t->c.prev` に scheduler の context
     - `task_abandon_fibers` (cleanup、terminate、execute_task の止まり)
     - `task_release_fiber` (mrb_task_free)。指す先の `task_gone_context` は像の見出しの末尾の新しい欄 (9 語、status は STOPPED)
     - `mrb_task_mark_all`: parked の fiber を mark
     - `mrb_task_across_c_boundary`: resumer を辿る。各 context の一番上の firmware のフレーム (呼んでいる C の写しか Fiber#resume の写し) は数えない
   - 参照 (設計の形の回路の振る舞い) も 2 か所変えた。設計の形の回路を作る時に同じ形にする (今の rite_core は firmware を走らせないので関係しない):
     - `vm_exec_leave`: 戻り先を、今の context の prev ではなく、fiber の鎖を辿った task の context の prev にした (C は C の stack で execute_task へ戻る)
     - `across_c_boundary?`: firmware と同じく resumer を辿る
   - task の file: 範囲内 59 → 76 件、全部 host と同じ (100 秒)。fiber 26、fiber2 6、enumerator 52、queue 27 も全部同じ
   - 記憶が足りなかった: task 1 つの固定 stack と ci は約 320 KB (D140) で、task の file 全体で 30.1 MB。pool (約 30 MB) を超え、後半の assert が NoMemoryError で落ちた
     - 参照の記憶 (MEM_SIZE) を 32 MB → 48 MB にした。回路とも約束の表とも共有しない参照だけの値で、装置の番地 (64 MB) より下
     - 板の記憶はまだ決まっていない。D140 (task の stack を伸ばさない) の重さは、板の記憶を決める時の課題
29. 全数 (cloud、27. と 28. の後の e63257e。Ruby 4.0.10 YJIT):
   - accept 全 83 file: 範囲内 1,647 が全部 host と同じ (参照 5,340,367,073 命令、26 分 0 秒)
   - gem_accept: 47 class、範囲内 654 が全部 host と同じ (machine を含む、14 分 34 秒)
   - 小さいヒープ: 1,647 のうち 1,495 が同じ (30 分 24 秒)
     - rake は、28. で範囲に戻した task の 17 件で落ちた。task の file は小さいヒープで「halted by NoMemoryError」で止まる (metaprog と queue も同じ理由で止まると、新しい記録が示した)
     - 17 件を `scope_small.tsv` に足した (152 行)。同じ回の出力から合否を計算し直し、違いが 0 件になることを確かめた
   - stress[inc]: boot と 11 本が ok (2 分 45 秒)
   - `tools/fpga/v2/*_test.rb`: 14 本全部通った (softfloat 20 分 26 秒、ref 15 分 41 秒、gc 13 分 14 秒)
30. (2026-12-22、cloud) syntax.rb を範囲に入れた (91 assert。それまでは file ごと範囲外)
   - 止まっていた理由: firmware の `__fpga_print_error` が、印字の後に必ず止まっていた
     - syntax.rb は 2346 行の `class DefinedBareCallGone < TestNotImplement` で NameError を出す (TestNotImplement は mruby-test の C、D31)
     - host は、C の `mrb_lib_run` が例外を印字して失敗を返し、次の `-r` の file (report.rb) へ進む。`-r` に file の path を渡した時、C の `required` は偽なので止まらない
     - 参照は印字の所で止まり、report を出さなかった
   - 直したこと:
     - `__fpga_print_error` は印字だけにした (C の `mrb_print_error` と同じ)
     - 参照の `__fpga_run` (C の `mrb_top_run` → `mrb_vm_exec`) が入口で `mrb->exc` を消す。前の program の例外を、次の program の後で印字しないため
   - syntax.rb: 91 件のうち 90 件が host と同じ (参照で 147 秒)。違う 1 件は backtick の「External command execution.」で、scope.tsv の `syntax *` をこの 1 件だけの D32 の行に替えた
   - 2346 行より後の assert は、host でも参照でも file が止まって走らないので、数に入らない
31. 全数 (cloud、30. の後の fc4308d。Ruby 4.0.10 YJIT):
   - accept 全 83 file: 範囲内 1,737 が全部 host と同じ (参照 5,354,750,282 命令、28 分 2 秒)。syntax の 90 件が増えた
   - 小さいヒープ: 1,737 のうち 1,585 が同じ。違う 152 件は全部 `scope_small.tsv` の行で、rake は通った (28 分 16 秒)。syntax は 90 件全部同じ
   - gem_accept: 47 class、範囲内 654 が全部 host と同じ (12 分 13 秒)
   - stress[inc]: ok (2 分 30 秒)
   - `tools/fpga/v2/*_test.rb`: 14 本全部通った (softfloat 22 分 7 秒、ref 15 分 53 秒、gc 11 分 40 秒)
   - 印字の後に止まらなくしても、ほかの file の数は 29. と変わらない
32. (2026-12-22、cloud) irep に局所変数の名前 (lv) を入れ、D181 を消した
   - irep に `I_LV` の欄を足した (52 → 56 バイト)。firmware の loader が `.mrb` の LVAR の節を読む (load.c の `read_section_lv`、`read_lv_record`)
   - `Kernel#local_variables` は `mrb_proc_local_variables`、`Proc#parameters` は `mrb_proc_parameters` をそのまま写した (名前、`**nil` の `nokey` を含む)
   - proc-ext の `Proc#parameters`: host と同じになった (16 件全部)
   - metaprog の `Kernel#local_variables`: 参照は upstream の期待どおり (OK)、host が KO
     - host は `.rb` を直に走らせ、`mrc_utils.c` が compiler の印 `""` を消さないので、名前の無いブロックの枠が `:""` として入る。host でも mrbc の `.mrb` を走らせると出ない (`[:a]`)
     - 不具合は host の側だけなので、範囲外の理由 D185 を足してこの 1 件を外した。host の修正は約束の変更なので、upstream への報告と合わせて別に決める
   - 関係する 6 file の accept: 範囲内 271 のうち 270 が同じ (違う 1 件が上の local_variables。その後 D185 に)
33. 全数 (cloud、32. の後の 03c94f4。Ruby 4.0.10 YJIT)。gem_accept 以降は 2 本ずつ並べたので、1 本ずつの時間は 31. と直には比べられない:
   - accept 全 83 file: 範囲内 1,738 が全部 host と同じ (参照 5,476,462,477 命令、29 分 17 秒)
   - 小さいヒープ: 1,738 のうち 1,586 が同じ。違う 152 件は全部 `scope_small.tsv` の行で、rake は通った (33 分 34 秒)
   - gem_accept: 47 class、範囲内 654 が全部 host と同じ (17 分 47 秒)
   - stress[inc]: ok (5 分 26 秒)
   - `tools/fpga/v2/*_test.rb`: 14 本全部通った (softfloat 12 分 37 秒、gc 10 分 45 秒、ref 9 分 52 秒)
34. (2026-12-22、cloud) host の PicoRuby を patch で避け、D185 を消した (`firmware-patches/mrc-utils-unnamed-lv.patch`、原因と再現は `docs/issues/mrc-utils-unnamed-lv.md`。upstream への報告は user の判断でまだしない)
   - metaprog の accept: 範囲内 45 が全部 host と同じ (参照 505,573,453 命令、9 分 57 秒)
   - 小さいヒープの metaprog: ほかの 44 件と同じ理由 (report.rb の task の stack が取れずに止まる) で `Kernel#local_variables` も出ないので、`scope_small.tsv` に 1 行足した (12 分 29 秒)
   - host の側だけの比べ: accept 83 file の 1,801 assert で変わったのはこの 1 件だけ (KO → OK)。gem の test 47 class の出力は同じ。参照は変わらないので全数は回し直していない
   - `rake fpga:rite:check`: 5 本とも ok (3 分 14 秒)
   - 共有の host の build し直しは差分 build で 3 秒
35. (2026-12-22、cloud) mruby-method を写し、D37 を消した (0deff42)
   - `Method`、`UnboundMethod`、`Module#define_method` に渡す形を method.c から写した (`fpga/firmware/mruby_method.rb`)。`Proc#arity` と `eql?` は alias の Proc を辿る
   - C のメソッドの `parameters` は firmware の def の引数から作る (D186 を足した)
   - 参照 v2 の誤りを 1 つ直した: OP_CALL が残すレジスタの数にキーワードの Hash を数えず、`lambda.call(k: 1) { }` のブロックが消えていた。upstream の `Method#to_proc` の test で見つかった
   - accept: method 40/40 (210 秒)、fiber 26/26 (180 秒)、module 87/87 (307 秒)、proc-ext 16/16 (111 秒)
36. (2026-12-22、cloud) mruby-binding を写した (8e47c27)
   - `Binding`、`Kernel#binding`、`TOPLEVEL_BINDING` を binding.c から写した (`fpga/firmware/mruby_binding.rb`)
   - 局所変数の名前を持つ irep だけは参照の数を数えて返す (D130 の例外)。`binding` を 100 回呼ぶ probe で、作った 122 個のうち 118 個が返る
   - `local_variable_set` は値を置いた env に write barrier を掛ける (D187)。C の側の疑いは `docs/issues/mruby-binding-barrier.md` に書いた (host では再現していない。upstream への報告はしていない)
   - accept: binding 11/11 (89 秒)、proc-ext 16/16 (127 秒)
37. (2026-12-22、cloud) 検査の起動を 1 回で済ませるようにした (e71b9d3)
   - きっかけ: 全数の accept が 64 分 56 秒かかった (33. は 29 分 17 秒)。前の版 (03c94f4) と今の版を同時に走らせると、どちらも 36〜37 万命令/秒で同じ。遅くなったのは cloud の機械 (33. の時は約 79 万命令/秒) で、35. と 36. の変更ではない。cloud の時間は、同じ session でも container が作り直されると 2 倍ほど変わる
   - 起動 (約 2,023 万命令) は accept の全数の約 3 割で、どの file も同じ計算だった。像の最後にプログラムを置き、`Ref#boot` がプログラムの表を読む手前で止まり、`Build.with_booted` が fork した子で続きを走らせる
   - 同じ機械での時間: accept の 8 file の参照の時間 660 秒 → 218 秒 (後の数は起動を含まない。起動は全体で 1 回、約 48 秒)、softfloat_test 11 分 28 秒 → 5 分 45 秒、ref_test 19 分 58 秒 → 7 分 31 秒
   - `fpga:v2:fuzz` の上限 (2,000 万命令) を起動が超えていて、36. の後はどの program も上限で止まる所だった。1 億に上げ、`fuzz[100,1]` は 100/100 (3 分 7 秒)
   - 命令数を前の記録と比べる時は、同じ directory で走らせる。`.mrb` の debug 情報に file の path が入るので、path の長さで命令数が変わる (9 文字の違いで 720 命令)
38. 全数 (2026-12-22、cloud、37. の e71b9d3。約 28 万〜33 万命令/秒の遅い機械。起動 1 回の形)
   - accept 全 85 file: 範囲内 1,790 が全部 host と同じ (50 分 52 秒)。命令数・罠・ヒープ・出力は、起動を毎回走らせる前の道具の 8e47c27 の結果と 85 file とも同じ
   - 小さいヒープ: 1,790 のうち 1,637 が同じ。違う 153 件は全部 `scope_small.tsv` の行 (60 分 26 秒)
   - gem_accept: 47 class、範囲内 655 が全部 host と同じ (10 分 22 秒)
   - fuzz[100,1]: 100/100 (2 分 18 秒)。stress[inc]: 12 本とも ok (16 分 7 秒)
   - `tools/fpga/v2/*_test.rb`: 14 本全部通った (gc 24 分 7 秒、ref 11 分 39 秒、math 7 分 37 秒、softfloat 4 分 34 秒)。softfloat は単独、stress と test は合わせて 4 本まで並べた時間
39. (2026-12-22、cloud) カバレッジの「n」の行から見つけた、参照 v2 に無い名前を足した (1f22ebf)
   - `main` の `public` / `private` / `protected` / `define_method` が無く、トップレベルの裸の `private` が NoMethodError になっていた
   - Errno の表は pool[0] だけを読んでいて、引けるのは `EPERM` だけだった (mrbc は並べた文字列の literal を 1 つずつ別の pool に置く)。1 行ずつ pool の添字で読む形に直した。upstream の test は NOERROR と EPERM しか見ないので、accept では分からなかった
   - `autoload` / `autoload?` を BasicObject から Kernel (private) に移した。`Kernel#itself`、`Kernel#__pat_values`、`String#ascii_only?`、`Kernel.lambda` / `.local_variables` / `.global_variables`、`BasicObject::BasicObject` を足した
   - host と比べる program を 2 本足した (`fpga/v2/programs/toplevel.rb`、`errno.rb`)
40. 全数 (2026-12-22、cloud、39. の 1f22ebf)。19 本とも合格。D140 の測定と開発を同じ 4 core で並べて走らせたので、時間は 38. より長い
   - accept 全 85 file: 範囲内 1,790 が全部 host と同じ (91 分 29 秒)
   - 小さいヒープ: 1,790 のうち 1,637 が同じ。違う 153 件は全部 `scope_small.tsv` の行 (98 分 29 秒)
   - gem_accept: 47 class、範囲内 655 が全部 host と同じ (13 分 27 秒)
   - fuzz[100,1]: 100/100 (3 分 9 秒)。stress[inc]: 全部 ok (18 分 16 秒)
   - `tools/fpga/v2/*_test.rb`: 14 本全部通った (gc 21 分 46 秒、ref 11 分 44 秒、math 6 分 42 秒、softfloat 5 分 54 秒)
41. (2026-12-22、cloud) 段 5: task と fiber の context の stack と ci の並びを、C と同じく小さく始めて伸ばす形にした (D140、D182 の stack の分を消した)。全数の検査はこれから
   - 測定: Ruby のフレームか名前で送った def の上に、firmware の helper と罠のフレームが積む深さは、accept の 10 file で 222 値と 28 フレームまで (引数の並びそのものと、irep を読む再帰を除く)。余りを 512 値と 48 フレームに決めた
   - irep を読む再帰 (`__fpga_read_irep`、`__fpga_read_debug_record`) は codegen の test で 557 値まで積むので、一段ごとに `__fpga_stack_reserve` で余りを戻す
   - 起動の後のヒープの used: 714,008 → 486,152 バイト
   - 検査 `tools/fpga/v2/stack_test.rb`: フレームを積むたびに stack と ci を移し、古い所を壊して、`fpga/v2/programs` の 14 本を host と比べる (15 本とも合格、5 分 43 秒)
   - 同じ形で accept の 14 file (fiber、queue、task、autoload、nameerror、binding、proc-ext、object、kernel-ext、syntax、enumerator、gc_task、method、exception) を走らせ、範囲内は全部 host と同じ (合わせて 60 分)
   - Ruby を呼ぶ間に ci の番地を持ち越す所は、構文木で探して 2 か所 (`__fpga_vm_const_get_noraise`、`__fpga_inspect_ivs`)
   - 回路 (rite_core) が v2 の設計の形へ進む時は、余りの検査の罠と primitive `__fpga_ctx_move` も要る
42. D140 の全数の一回目 (2026-12-22〜23、cloud、5789886) と、見つかった直し
   - accept 全 85 file: 範囲内 1,790 が全部 host と同じ (48 分 4 秒)。fuzz 100/100 (1 分 57 秒)、stress[inc] 全部 ok (16 分 15 秒)、test は gc (24 分 18 秒)、math (7 分 56 秒)、ref (7 分 11 秒)、softfloat (4 分 11 秒) ほか全部合格
   - 小さいヒープ: 1,790 のうち 1,741 が同じ (49 分 50 秒)。違いは 153 → 49 件。queue 27、task 76、fiber 1 の 104 行を `scope_small.tsv` から外した
   - gem_accept: 655 のうち 547 (8 分 6 秒)。**不合格**。picoruby-regexp の 3 class が「stack overflow」で止まった
     - 原因: 正規表現の parse、生成、照合の helper は自分を呼び直し (C は C のスタックで再帰する)、入れ子が深いと task の余り 512 値を越える
     - 直し: 再帰する helper の一段ごとに `__fpga_stack_reserve` で余りを戻す (正規表現の 7 つ、入れ子の Array の puts、irep の lv)。再帰する helper を構文木から探し、余りを戻さない物があれば落ちる検査を `firmware_test` に足した
     - 直した後の picoruby-regexp は 280 / 280 (8 分 19 秒)
   - 参照の記憶 (MEM_SIZE) は 48 MB → 32 MB に戻した。accept の終わりのヒープの used は最大 2.0 MB (range)
   - 小さいヒープの metaprog 45 件の理由は、ヒープでなく命令数の上限 (6 億) だった。普通のヒープでも 5.92 億命令で、上限のすぐ下
     - 標本で測ると、命令の 72% が Hash の索引の iterator (C は C のスタックに置く `index_buckets_iter`) を引くたびに GC のヒープから確保する所だった
     - iterator をやめ、bucket の位置と段数を局所変数に置いた (D84)。metaprog は 5.92 → 1.57 億命令 (29 分 34 秒 → 7 分 15 秒)、hash は 4.50 → 3.92 億命令、hash-ext は 1.60 → 1.44 億命令。結果はどれも host と同じ
     - hash の残りの半分は、枠が尽きた時の full GC (C と同じ動き)
43. 全数の二回目 (2026-12-23、cloud、42. の直しを入れた 67f2ec1)。20 本とも合格。途中で container が再起動したので、gem_accept から後は再開して回した
   - accept 全 85 file: 範囲内 1,790 が全部 host と同じ (43 分 54 秒)
   - 小さいヒープ: 1,790 のうち 1,786 が同じ (40 分 17 秒)。metaprog の 45 行も `scope_small.tsv` から外し、残りは 4 行 (array 1、basicobject 1、range 2)
   - gem_accept: 47 class、範囲内 655 が全部 host と同じ (7 分 6 秒)
   - fuzz[100,1]: 100/100 (1 分 30 秒)。stress[inc]: 15 本全部 ok (13 分 25 秒)
   - `tools/fpga/v2/*_test.rb`: 15 本全部通った (gc 15 分 28 秒、ref 6 分 33 秒、math 5 分 16 秒、softfloat 3 分 5 秒、stack 2 分 39 秒)
44. D143 (時間切れでしか譲らない task) をなくした (2026-12-23、cloud)
   - 原因: 参照の板の時刻は全 task が待つ時だけ進み (D100)、回り続ける task があると止まった。host の板のモデル (`posix-board-clock.patch`) は、走る bytecode にも 16 命令で 1µs を与えている
   - 直し: 参照も、firmware でない命令 64,000 個 (4 ms) ごとに 1 tick 進め、命令の切れ目で firmware の `__fpga_task_irq` を呼ぶ (`Ref#clock`、`Board#tick`)。task の firmware は変えていない (`mrb_tick` の写しは timeslice を前から数えていた)
   - mruby-task の task.rb: 範囲内 77 (76 → 77) が全部 host と同じ (146.2 秒、accept の全体で 3 分 3 秒)
   - 比べるプログラム `task_slice.rb` を足した: 計算だけの task への `Task#raise` と、計算だけの 2 つの task が交互に切り替わる並び。ref_test 27 本が合格 (6 分 15 秒)
45. D116 (命令の数の上限) の 9 件を見直した (2026-12-23、cloud)。3 件は毎回の accept に戻り、5 件は `rake fpga:v2:accept_heavy` で host と同じと確かめ、1 件は D188 にした
   - GC の mark と sweep の内側のループで、helper の呼び出しを開いた。full GC は 62 万 → 47 万命令 (−24%)、String を作る小さいプログラムは 1,565 万 → 1,352 万命令 (−14%)
   - `each_object` は枠ごとに全ページを辿って heap_p を確かめていた。枠はページの中なので省いた
   - mruby-array-ext の集合の演算の khash (`ary_memb`) を写し、乖離 D42 をなくした。比べるプログラム `array_set.rb` で、結果と、`hash` / `eql?` を呼ぶ回数と、途中の例外が host と同じ
   - accept に戻した 3 件: string の `character indexing of a string already read as UTF-8`、string-ext の `String character patterns ...` (tr の直し 3d4568f)、array-ext の `... keep keys reachable from #hash alive`。string は 4.75 億命令 (1,462.8 秒)、string-ext は 2.84 億 (887.8 秒)、array-ext は 3.97 億 (917.8 秒)
   - `accept_heavy` の一回目 (4 本並べて 155 分 50 秒。GC と ref の test も同時に回していた)。命令は起動の後:

     | file | 命令 | 時間 | host と同じか |
     |---|---|---|---|
     | string | 8.3 億 | 1,972 秒 | 同じ |
     | gc | 21.5 億 | 4,896 秒 | 同じ |
     | hash | 11.9 億 | 2,974 秒 | 同じ |
     | array-ext | 35.4 億 | 8,331 秒 | 同じ |
     | pack | 5.5 億 | 1,514 秒 | 同じ |
     | kernel | 4.0 億 | 979 秒 | host は Crash、参照は結果を書く前に NoMemoryError で終わる |

   - kernel の 1 件はヒープを使い切る assert で、host でもヒープの大きさで結果が変わる (乖離表の D188)。参照の直しは要らない。5,000 本の列は host と同じ (9,069 万命令)。`string_chain.rb` には 1,000 本で入れた
   - test: firmware、accept、ref (27 本、14 分 41 秒)、gc (4 本、20 分 29 秒) が合格
46. 全数 (2026-12-23、cloud、44. と 45. の 3bfb1db)。補助関数の開発の測定を同じ 4 core で並べて走らせたので、accept より後の時間は 43. より長い
   - accept 全 85 file: 範囲内 1,794 が全部 host と同じ (38 億命令、38 分 29 秒)
   - 小さいヒープ: 1,794 のうち 1,788 が同じ (65 分 40 秒)。**2 件が表に無い違い**で、どちらも NoMemoryError。`scope_small.tsv` に足した (残り 6 行)
     - string-ext の `String character patterns handle long offsets and receiver aliases`: 65,535 個の範囲の配列が C と同じ形で 1 本 2 MB
     - array-ext の `Array set operations keep keys reachable from #hash alive`: 4,096 個のオブジェクト。firmware の iv の表が 8 行から始まり、C の 2 行より大きい (D06)
   - gem_accept: 47 class、範囲内 655 が全部 host と同じ (19 分 25 秒)。fuzz[100,1]: 100/100 (2 分 54 秒)
   - stress[inc]: 17 本とも host と同じ。`string_chain` だけ **GC の数が足りず不合格** (55 分 38 秒)。作る間 GC を止めるプログラムだったので、止めない形に直した
   - `tools/fpga/v2/*_test.rb`: 15 本のうち 14 本が合格 (gc 51 分 14 秒、ref 18 分 48 秒、math 12 分 20 秒、softfloat 6 分 43 秒、estalloc 2 分 50 秒)。
     stack (27 分 22 秒) は `task_slice` の 1 本が **命令数の上限 2 億で不合格**。調べると firmware の不具合だった (47.)
   - `string_chain` は、止めない形で stress[inc] に合格 (GC 9,083 回、確保 9,060 回)
47. 整数の比較が全部メソッドの呼び出しになっていた (2026-12-23、cloud)
   - 原因: `__fpga_bop_arm` が、演算子の再定義の印 (`mrb_state.bop_redefined`) を古い番号 (45) の語から読んでいた (2026-12-18 の 2f654f9 から)。関係の無い語の bit が印になり、起動の直後から `/`、`==`、`<`、`<=`、`>` が再定義済みの扱いだった。結果は変わらないので、出力を比べる検査では見えなかった
   - 直した後、起動の後の印は 0。`task_slice` は 888 万 → 228 万命令、stack を毎回移す検査は 2 億で終わらない → 247 万命令
   - `firmware_test` に、像の見出しの番号と `L:IMG_` の注釈が食い違う行を構文木で探す検査を足した。直す前の 2 行だけが掛かり、ほかには無かった
48. mruby の test の C の helper を host と参照の両方に用意した (D142 をなくし、D31 は 4 件だけ残した。2026-12-23、cloud)
   - 作り: docs/fpga-v2-accept-method.md の「test の C の helper」。`scope.tsv` の行は 58 → 12
   - 見つかった firmware の違いと直し:
     - 物の特異クラスに、その特異クラスを作っていなかった (`prepare_singleton_class`)。物の特異クラスから元のクラスの特異メソッドに届かなかった。比べるプログラム `singleton_meta.rb`
     - prepend したクラスの `method_defined?(名前, false)`、`mrb_vformat` の `\` のエスケープ、`**nil` のメソッドにキーワードを渡した時の文 (`no keywords accepted`)
     - C の API の scheduler の hook、同期の実行、実装の無いメソッドの印 (`mrb_notimplement_m`)
   - オブジェクトの iv の表を 8 行でなく 4 行から始めた (C は 2 行、D06)。1 つあたり 80 バイト減り、array-ext の `... keep keys reachable from #hash alive` が小さいヒープで通った (単独の時だけ。50. で `scope_small.tsv` に戻した)
   - syntax.rb は TestNotImplement の NameError で 2346 行から後が走っていなかった。今は全部走る
49. `instance_eval` の block の中で task を切り替えられなかった (2026-12-23、cloud)
   - 48. の全数の accept (ef4e8a9、46 分 54 秒) で、範囲内 1,876 のうち 1,875 が同じ。違ったのは task の `a block run by instance_eval on an immediate does not end the task`
   - 原因: C の `instance_eval`、`class_eval`、`instance_exec`、`send` ほかは、自分の ci を block やメソッドに置き換えて同じ `mrb_vm_exec` で走らせる。firmware ではその def のフレームが残り、task の切り替えの検査 (`mrb_task_across_c_boundary`) が C の関数の境目と数えて `can't pass across C function boundary` を上げていた。時間切れの切り替えも、block が終わるまで遅れていた
   - 直し: Fiber の検査にあった区別 (D184) を task の検査 (D105) と、止まった task の戻り先 (`stopped_inner_return`) にも使う。比べるプログラム `task_inline_eval.rb` (13 通りと時間切れ) は、stack を毎回移す形でも host と同じ
50. 終わった task が、使わない余りを持ったままだった (2026-12-23、cloud)
   - 49. の全数の accept (4f1089a): 範囲内 1,876 が全部 host と同じ (36 億命令、44 分 52 秒)
   - 小さいヒープ (53 分 4 秒): `task` の 110 件が **NoMemoryError で file ごと止まり**、array-ext の 1 件も Crash。残り 1,760 は同じか表にある行。ここで止め、残りの検査は直した後の firmware で回す
   - 原因: C でも終わった task は `mrb_gc_register` されたまま dormant の queue に残る (host で 200 個作ると 200 個残る)。firmware は context の stack と ci に余り (D140、約 11 KB) を足していて、終わった後も持っていた。48. で task の test の C の helper がそろい、最後まで走る task が増えて (終わりには 120 個あまり) 2 MB に収まらなくなった
   - 直し: 止まった時に余りをその場で返し (`__fpga_task_trim_context`)、`mrb_task_reset_context` で取り直す。`task` のヒープの使用量は 2,445,632 → 1,016,256 バイト。普通と小さいヒープの両方で 110 / 110
   - 比べるプログラム `task_dormant.rb` (最後まで走る、浅い所と深い所で止められる、自分を止める、例外、fiber の中で止まる) は、stack を毎回移す形 (3,520 回) でも host と同じ
   - array-ext の `... keep keys reachable from #hash alive` は、単独では小さいヒープで通り (3.2 億命令)、file 全体の中では足りない。48. で外したのは早すぎたので `scope_small.tsv` に戻した。足りなくなった時、full GC の後で 1,767,704 バイトが生きていて、空き 374,128 バイトは 1,345 個に割れ、一番大きい空きは 65,544 バイト。`intersection` の集合の表 (`ary_memb` の khash) が取れない
51. 全数 (2026-12-23、cloud、46. から 50. までの b9f80cf、YJIT)
   - accept: 範囲内 1,876 が全部 host と同じ (36.3 億命令、47 分 42 秒)。小さいヒープ: 1,870 / 1,876 (35.2 億命令、46 分 4 秒)。違う 6 件は `scope_small.tsv` の 6 行
   - gem_accept 655 / 655 (7 分 26 秒)、fuzz 100 / 100 (1 分 22 秒)、stress[inc] は起動と 20 本が全部通る (26 分 5 秒、`FPGA_JOBS=2` で test の列と並べた)
   - test: gc 17 分 20 秒、ref 7 分 10 秒、stack 6 分 32 秒、math 5 分 15 秒、softfloat 2 分 44 秒、estalloc 1 分 14 秒、ほかは 30 秒以内
   - 落ちたのは ref_test と stack_test の 1 件ずつで、どちらも test が古かった。終わった task の context の大きさを見て「余りがある」「深い分だけ伸びた」と確かめていたが、50. で終わった task は余りを返す。ref_test は、終わった task が C の大きさに戻ることと、suspend した task が余りを持つことを見る。stack_test は走っている間の最大を測る。直した 3 件だけを回して通した (1 分 40 秒と 32 秒)。firmware は b9f80cf から変えていない
52. D116 を普段の検査に入れ、隠れていた regexp の不具合を直した (2026-12-24、cloud)
   - 参照が native で走るようになったので ([計画](2026-12-23-fpga-v2-ref-speed.md))、Spinel がある機械では `fpga:v2:accept` の全数が D116 の 5 件も同じ列で回し、`gem_accept` が `RegexpBackrefTest#test_backtracking_limit_raises` も走らせる。CRuby だけの機械では今までどおり (`accept_heavy` に分ける)
   - その regexp の test を初めて走らせたら host と違った: host は `RegexpError`、参照は `NoMemoryError` (67.5 億命令)
   - 原因: `bt_backtrack` の写しが、戻るたびに `[pc, pos]` の Array を返していた。`regex_exec_at` が戻るまで arena に残るので、後方参照のある pattern は戻った数だけヒープを使った。C は bool とポインタ
   - 直し: 真偽だけを返し、戻り先は今取り出した枠から読む。test は 51.2 億命令で host と同じ。比べるプログラム `regexp_backtrack.rb` (直す前は小さいヒープで NoMemoryError) の命令は 8,630 万 → 1,997 万
   - 全数 (4 core): accept 1,876 / 1,876 と D116 の 5 / 5 で 88 秒、小さいヒープ 1,870 / 1,876 (違う 6 件は `scope_small.tsv`) で 97 秒、gem_accept 656 / 656 で 130 秒、fuzz 100 / 100 で 11 秒、stress[inc] 36 秒、check 9 秒、pins 3 秒、`*_test.rb` 16 本は 3 本ずつ並べて 61 秒。通しで約 7 分
53. 添字と `*args` の値段を下げた (2026-12-24、cloud)。理由と測った数は [Chromatic での設計](../specs/2026-12-24-fpga-v2-chromatic-design.md)
   - `vm_op_getidx` / `vm_op_getidx0` / `vm_op_setidx` の近道を写した。`mrb_state.idx_class` と `idx_builtin` を像に足し、`Array#[]` などが再定義されたらやめる。Array と整数は参照 (回路) が答え、Hash と String は罠で `mrb_hash_get` / `mrb_str_aref` ほかを直接呼ぶ
   - `*rest` を受ける ENTER が作る配列を 3 つから 1 つに (C と同じ)。`Array#[]` と `[]=` は `*args` をやめた。引数無しの `push` も frozen なら例外にする (C の `ary_modify`)
   - 比べるプログラム `index_ops.rb` (再定義、子クラス、frozen、範囲の外)、`rest_args.rb`
   - 全数 (4 core): accept 1,876 / 1,876 と D116 の 5 / 5 で 57 秒 (命令 36.3 億 → 24.7 億)、小さいヒープ 1,870 / 1,876 (違う 6 件は `scope_small.tsv`) で 75 秒、gem_accept 656 / 656 で 132 秒、fuzz 100 / 100、check、stress[inc]、pins、`*_test.rb` 16 本 (67 秒) も合格
54. 段 A を終えた: 世代別 GC、枠の中の配列と文字列、iv の近道 (2026-12-24、cloud)。値段の表は [Chromatic での設計](../specs/2026-12-24-fpga-v2-chromatic-design.md)。
    ゲームの形の負荷は 1 frame 47,772 → 4,130 命令 (`while`)、354,649 → 70,261 命令 (`each` と block)
   - minor GC を写した (D21 を消した)。空いた枠が GC_STEP_SIZE より少ないと、C の「枠が尽きたら full GC」が先に来て minor が 1 度も走らない。
     起動の終わりに `mrb_gc_add_region` で page 16 枚を足した (D189)。write barrier の漏れは、確保ごとに minor GC を 1 周する `rake fpga:v2:stress[minor]` で見る
   - root の context の始めのスタックを 1,024 値と ci 128 に縮め、ほかの context と同じく伸ばす (D81)。初め固定のまま縮めたら、`-r` で読む accept の file が root で深く走って落ちた
   - 前からあった不具合を直した: C の関数の写しの中で切り替わった task (D184) を再開した時、内側のフレームの `CI_AI` が古い arena の位置のままで、
     戻る時に arena を古い中身まで広げうる。メソッド cache が外れた時だけ `arena_idx < ai` で見つかる。再開の時に下げる (`__fpga_task_rebase_ai`)
   - 小さいヒープの pool を、足した枠の分だけ広げた (2,092 → 2,221 KB)。`scope_small.tsv` の 6 行のうち 4 行が host と同じになり、外した
   - 比べるプログラム `gc_minor.rb` (古い物に新しい物を入れる、枠の中と外の境目、`*rest` の block と `**kw`、frozen の iv)
   - 全数 (4 core): accept 1,876 / 1,876 と D116 の 5 / 5 で 34 秒 (起動の後の命令 13.7 億)、小さいヒープ 1,874 / 1,876 (違う 2 件は `scope_small.tsv`) で 48 秒、gem_accept 656 / 656 で 128 秒、
     fuzz 100 / 100、check 24 本、stress[inc]、stress[minor] (89 秒)、pins、`fpga:rite:check`、`*_test.rb` 16 本 (57 秒) も合格
55. 段 B の cloud の分: cache と PSRAM の口の回路 `rite_mem` (2026-12-24、cloud)。数は [Chromatic での設計](../specs/2026-12-24-fpga-v2-chromatic-design.md) の「記憶の回路を書いて測った数」
   - 検査: 乱数の読み書き 40 万回 × 4 通り (画面の合成と分け合う時も) を影の記憶と比べ、最後に書き戻して PSRAM の中身も比べる。回路を 7 通りに壊すと 6 通りで落ちた。
     落ちなかった 1 つは、読みと書き戻しが同時に待った時の順番で、今の作りでは同時に待つことが起きない
   - `rake fpga:v2:cost` (1 回の操作と 1 frame の命令の数) と `rake fpga:v2:mem` (記憶の待ち) を足した。負荷は `fpga/v2/loads/`
   - 板で確かめる物 (Mac): 上流の `RAMPORTCOUNT` を 6 にして口をつなぐ、実際の待ち、`no_rw_check` を GowinSynthesis がどう扱うか
56. メソッドの探索を firmware の罠から回路へ移した (2026-12-24、cloud)。理由と cache の外れの数は [コアの組み方](../specs/2026-12-24-fpga-v2-core-microarch.md)。
    罠 `__fpga_trap_lookup`、primitive `__fpga_mcache_fill`、`CONT_SEND` を消した。起動は 1,666 万 → 約 1,350 万命令、`game_each` は 69,860 命令 / frame
   - 全数 (4 core): accept 1,876 / 1,876 と D116 の 5 / 5 (35 秒)、小さいヒープ (48 秒)、gem_accept 656 / 656 (200 秒)、fuzz、check、stress[inc]、stress[minor]、pins、`*_test.rb` 16 本が合格
57. 段 C の始まり: マイクロプログラム式のコアの回路 (2026-12-24、cloud)。状態、cycle の数、まだ無い手順は [コアの組み方](../specs/2026-12-24-fpga-v2-core-microarch.md) の「今の状態」
   - 参照の途中の記憶から回路を始め、命令ごとに {pc, ci}、最後に記憶の全部を比べる (`rake fpga:v2:core`、`core_test.rb`)。2 つの負荷の 60,000 命令ずつが一致
   - 回路が番号で引く表 (罠の Proc と、命令が送るシンボル) を像に足した (`hw_traps`、`hw_syms`)
58. コアの組み直し: 深さと速さ (2026-12-24、cloud)。形と数は [コアの組み方](../specs/2026-12-24-fpga-v2-core-microarch.md) の「今の状態」。
    cycle / 命令は `game_while` 9.5 → 5.3、`game_each` 18.7 → 7.4、段数は 57 → 31、LUT はほぼ同じ (10,393)
   - 突き合わせは 2 つの負荷の 60,000 命令 (待ちあり・なし) と、`fpga/v2/programs/` の 24 本のうち 21 本の 20,000 命令が一致。残り 3 本は、まだ無い手順で ERROR で止まる
   - Proc と irep の欄の並べ替えで、firmware の番地の数字を直した。`# L:` の注釈の検査が漏れを 1 つ見つけ (accept の helper)、注釈の無かった 3 行は手で見つけて注釈を足した
   - `ref.rb` の時刻由来の状態のため、途中の記憶は実行のたびに少し違う。突き合わせの失敗を再現する時は、失敗した時の `start.hex` を取っておく
   - 全数 (4 core): accept 1,876 / 1,876 と D116 の 5 / 5、小さいヒープ、gem_accept 656 / 656 (212 秒)、fuzz 100、check 24 本、stress[inc]、stress[minor] (130 秒)、pins、`*_test.rb` が合格
59. コアの LUT を減らした: 10,393 → 8,944 (2026-12-25、cloud)。部品ごとの数は [コアの組み方](../specs/2026-12-24-fpga-v2-core-microarch.md) の「大きさと段数」。速さは変わらない (5.3 と 7.4 cycle / 命令)
   - iv の表の行を 20 → 24 バイト (`IV_ENTRY`、値は `IV_VAL` = 8)、見出しを 12 → 16 バイトにした。値がいつも 8 バイト境界にあるので、回路の値の口は 64 bit だけを読み書きする。
     参照の `__fpga_ldv` / `stv` は、境界に無い番地なら止まる
   - 起動の後の used が 595,056 → 610,480 バイトに増えた。小さいヒープの pool (起動の used の倍数で決めた物) も同じ比で 2,221 → 2,275 KB に広げた。広げないと、
     10 万個の配列 (`range`) と、2,000 個のクラスを同時に生かす `basicobject` が NoMemoryError になる (要る量が 2.15 → 2.29 MB に増えた)
   - 突き合わせが見つけた間違い 2 つ: 小さい番地への書きで番地を 2 回足していた (freelist の先頭)、飛ぶ命令の差を `b` にも出して JMPUW の罠に渡していた。どちらも直した
   - 全数: accept 1,876 / 1,876 と 5 / 5、小さいヒープ 1,874 / 1,876 (違う 2 件は前からの `scope_small.tsv`)、gem_accept 656 / 656、fuzz 100、check 24 本、stress[inc]、stress[minor]、pins、`*_test.rb` が合格
60. 上流に追随する仕組み (2026-12-25、cloud): 版は `picoruby.lock`、`rake picoruby:diff` / `update` / `check`、手順は skill `r2p2-v2` (回路の続きの回し方も)
   - `# C:` の注釈から、版の間で中身の変わった C の関数だけを挙げる。`222e523` → `da13f57` (picoruby 113 commit、mruby 142 commit、337 file) は、注釈 123 個、関数 102 個に絞れた。まだ上げていない
   - 今の版で検査 13 種を全部回し (約 20 分、4 core)、数を `fpga/v2/results.tsv` に置いた。次の更新がこれと比べる。まっさらな `build/` で `fpga:rite:check` が落ちる抜けも直した
   - 上げる前に直す patch: `machine-usb-boot.patch` と `posix-board-gpio.patch` (`da13f57` に当たらない)
61. 上流 `222e523` → `09dbb9d` (mruby `375c30b` → `f55abed`) に追随 (2026-12-25、cloud)。直した物と残した物は [レポート](../../picoruby-updates/) の「対応」、数は同じレポートの表
   - 参照の土台で変わった物: GC の gray stack が 1,024 → 256 と、積み直しの途中の page (`gc_gray_rescan`)。像の欄は後ろに足し、今の番号は動かしていない。`rx_slots` と `rx_next` (正規表現の literal の置き場) も後ろに足した
   - 像 (firmware と mrblib) が 2,126,696 バイトになり、突き合わせの記憶の割り付けの「像 2 MB」を超えた。板の 8 MB を、像 3 MB と pool 5 MB に分け直した (`core_sim.rb`、`rite_v2_core_tb.sv`、`cost.rb`)
   - 起動の後の used が 610,480 → 627,576 バイトに増えたので、小さいヒープの pool も同じ比で 2,275 → 2,335 KB に
   - `Float#floor` / `ceil` / `round` の負の桁で、整数に直してから丸める道 (`int_rounding_unit`) が前の版から写されていなかった。検査は通っていたが、差を読んで見つけて直した
7. (済、2026-12-21) 段 3 で写した gem の大きさ (C、mrblib、test の行と、段 2 の測定の host で OK の数)。写す前に見積もった表:

   | gem | C | mrblib | test | host で OK | メモ |
   |---|---|---|---|---|---|
   | mruby-objectspace | 187 | 0 | 270 | 12 | heap を辿る (`each_object`、`count_objects`)。GC の firmware の上に書ける |
   | mruby-errno | 340 | 50 | 75 | 13 | Errno の定数は host の OS で変わる (inventory は cloud で作る、handoff の「守ること」) |
   | mruby-data | 727 | 35 | 276 | 21 | |
   | mruby-fiber | 740 | 0 | 523 | 25 | D132。Fiber の context は task の context (D140) と同じ形。入れば D175 と D142 の一部を範囲に戻せる |
   | mruby-enumerator、mruby-enum-lazy | 0 | 861、433 | 664、114 | 52、13 | mrblib だけ。Fiber に依る |

## cloud の Ruby (YJIT)

参照 v2 は CRuby で走るので、YJIT の有無で確かめの時間が大きく変わる。
- 測った例: accept の 2 file (typeerror、module) が 488 秒 → 269 秒 (1.8 倍)。結果と命令数は同じ。
- accept の全数は約 26 分。

build の仕方 (`tools/cloud/setup_yjit.sh`):
- 版は repo の `.ruby-version`。`tools/cloud/ruby-build/<版>` の定義で `/opt/rubies/<版>-yjit` に入れ、`/usr/local/bin` の ruby・rake・gem などをそこへ向ける。
- cloud の ruby-build (20260902) の定義は 4.0.6 までなので、定義は repo に置く (upstream の ruby-build の file をそのまま写す)。
- ruby-build が `cache.ruby-lang.org` から source を落とすので、環境の許可 host にそれが要る。github の archive (codeload) は proxy に拒まれた。
- 環境の setup script からこの script を repo の path で呼べば、新しい session で使える。
- 効いているかは `rake fpga:doctor` の `yjit  on (<版>)` で確かめる。
- 上の時間は 3.3.6 で測った。
