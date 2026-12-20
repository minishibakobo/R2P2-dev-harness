# FPGA v2 S7-2: picotest を ref で走らせ、mrblib だけの gem の test を accept に足す

[計画 S7](2026-09-27-fpga-v2.md) の 2 つ目の段 (1 つ目は [S7-1 Lチカ](2026-09-28-fpga-v2-s7-gems.md))。
乖離表は D106〜D110 を使う ([fpga-v2-deviations.md](../../fpga-v2-deviations.md))。

## 段の表 (全段の決まりの形)

| 項目 | 中身 |
|---|---|
| 変える意味 | picotest の target 側 (`test.rb`、`double.rb`) と、それが要る gem (picoruby-require、picoruby-env、picoruby-json) を像に入れ、C の所を firmware に写す。test の対象は mrblib だけで C に頼らない gem: picoruby-json、picoruby-uri、picoruby-picooptparse |
| 直す test と表 | firmware_test (注釈、L:、SEND 先、aspec)、accept_test (gem の test の行の作り方)、inventory (board の gem に picotest)、乖離表 D106〜 |
| oracle | host の PicoRuby (`build/picoruby-fpga`) が同じ script を走らせた出力。picotest の Runner と同じ形の script (test_* を 1 つずつ呼び、最後に JSON) を、host と ref で同じ中身にする |
| fuzz が届く所 | fuzz と programs は gem を呼ばない。起動が gem の C の init と mrblib を通る所だけ (起動の命令の数で見る) |
| 資源の関所 | 回路は無い。firmware と mrblib の `.mrb` のバイト、起動の命令の数、gem の test の file ごとの ref の時間を記録する |

## 写すもの (正本)

| 正本 | 何を | firmware の置き場 |
|---|---|---|
| `picoruby-require/src/mruby/require.c` | `mrb_extern` (prebuilt_gems の表を見る)、`mrb_picoruby_require_gem_init` (定数と `$LOADED_FEATURES`)。`caller_filename`・`__dir__`・`require_relative` は file が無いので後 (D106) | `fpga/firmware/require.rb` |
| `picoruby-require/mrblib/require.rb` | そのまま。`__require_file` は File が無いので LoadError になる (D106) | 像の mrblib |
| `picoruby-env/src/mruby/env.c` | `mrb_env_s_new`、`aset`、`aref`、`delete`、`_hash`、gem_init。CDATA の枠と `mrb_gc_register` | `fpga/firmware/env.rb` |
| `picoruby-env/ports/rp2040/env.c` の形 | `ENV_get_key_value` は何も返さない (板に環境は無い)、`ENV_setenv` と `ENV_unsetenv` は TZ だけ持つ | `fpga/firmware/env.rb` |
| `picoruby-env/mrblib/env.rb`、`picoruby-json/mrblib`、`picoruby-uri/mrblib`、`picoruby-picooptparse/mrblib` | そのまま | 像の mrblib |
| `picoruby-picotest/mrblib/picotest.rb`、`picotest/test.rb`、`picotest/double.rb` | そのまま (`runner.rb` は CRuby の側だけ) | 像の mrblib |
| `picoruby-picotest/src/mruby/picotest.c` | `Picotest::Double` の C (stub と mock)。この段の 3 つの gem の test は使わないので後の段 (D107) | — |

gem の並びは host の build の `mrb_init_mrbgems` の順 (依存の順) に合わせる。順は `build/picoruby-fpga/host/mrbgems/gem_init.c` から読む。

## 比べ方

- **script:** `tools/fpga/v2/gem_accept.rb` が gem の `test/*_test.rb` の test のクラスごとに 1 本作る。中身は picotest の Runner (`runner.rb` の `run_test`) と同じ並び: `require 'picotest'`、test の file を埋め込み、test_* ごとに `current_test=`・`setup`・本体・`finish_test`、最後に区切りと `JSON.generate(my_test.result)`。Runner の頭の `$LOAD_PATH`、`require` の上書き、`PICOTEST_COMPAT` は入れない (host でも ref でも、gem は起動で読まれて `require` は false を返す)
- **host:** `env -i` で走らせる (ENV を空にして、ref の板と同じにする)
- **ref:** 同じ script を `.mrb` にして programs に置く
- **行:** test のメソッドごとに 1 行。値は印字 (`.` `F` `E` `S`、色を除く) と、JSON の failures / exceptions / skipped のうちそのメソッドの所。行が無い (ref が途中で止まった) は Absent
- **範囲外:** `fpga/v2/accept/gem_scope.tsv` (gem、test の名前、D 番号)。理由は test の本文から確かめる (accept と同じ形)
- **下限:** `fpga/v2/accept/gem_same_min.txt`
- **道具:** `rake "fpga:v2:gem_accept[names]"` (names は gem の名前を + でつなぐ。省くと全部)。`fpga:test` に gem の下限の確かめを足す

## 分かっていること

- host の PicoRuby では gem は起動で全部読まれ、`require "json"` は false を返す (picoruby-require の `extern` が prebuilt_gems の表で答える)
- json の test の `setup` は `femtoruby?` を呼び、それが `ENV['RUBY']` を読むので ENV が要る
- midibase と midibase-mml は `Machine.uptime_us` を呼ぶ (picoruby-machine の C)。logger は picoruby-time、marshal は pack、benchmark は machine と picorubyvm、yaml は vfs と littlefs が要るので、それぞれ C を写す後の段
- host の build (`build_config/fpga-tools.rb`) には stdlib の gembox で logger・marshal・yaml・benchmark も入っている (prebuilt の表にある)。ref の像に無いので、それらの require は ref で LoadError になる (D106)
- picoruby-require の mrblib は `$LOADED_FEATURES` を ["require"] から始め直すので、C の init が積んだ表は残らない。`require` は `extern` (prebuilt の表) で false を返し、名前を積む
- 足りなかった C (test で見つかったもの): String#tr / tr! / tr_s / tr_s!、start_with? / end_with?、strip の 6 つ (mruby-string-ext)、Integer#chr (mruby-string-ext)、Module#remove_method (mruby-metaprog と class.c の mrb_remove_method)

## 結果 (S7-2〜S7-5)

- `rake fpga:v2:gem_accept`: 14 test class、範囲内 221 件が全部 host と同じ (下限 `fpga/v2/accept/gem_same_min.txt` = 221)
  - S7-2: json・uri・picooptparse・env・require で 80/80
  - S7-3: picoruby-machine の `uptime_us` (板のモデルのタイマー、D110) で midibase と midibase-mml、127/127
  - S7-4: picoruby-base64 の C、138/138
  - S7-5: mruby-pack の C で marshal 40/40 と yaml 42/42 (file を触る 17 件は D106 で範囲外)、json の `\u` も範囲に戻り 221/221
- 範囲外の行は `fpga/v2/accept/gem_scope.tsv` に D 番号で置き、test の本文が D の理由 (gem_accept.rb の REASONS) に当たることを検査する。D106 (require に fs が無い)、D30 (eval)、D38 (Task の class)、D111 (BINARY の文字列)
- 乖離表に D106〜D110 を足した (D107: picotest の Double の C、D108: data type は番号、D109: tzset は何もしない)
- gem の mrblib が像に入り、起動が約 1,330 万命令、起動後のヒープ使用が 310,848 バイトになった。`run_source` と `Ref.new` の命令数の上限は 1,000 万 → 1 億、accept は 4 億 → 6 億 (hash が GC 1 回の重さで約 4.2 億命令。止まらない不具合ではない)。小さいヒープは使用量の約 3 倍の 912 KB で、下限は `same_min_small.txt` に別に持つ
- mruby の test/t の accept は範囲内 884 件が全部 host と同じのまま

## 後の段

- Task の class (D38)、BINARY の文字列 (D111)、IO と `p` (picoruby-machine の kernel.rb、D110)
- picoruby-time と logger、random、picotest の Double の C (D107)
- regexp (D35 を消す)、benchmark、R2P2 のプログラム
