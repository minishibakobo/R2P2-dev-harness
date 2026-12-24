# v2 の accept の合否と、テストの範囲の測り方

参照 v2 (`tools/fpga/v2/ref.rb` と `fpga/firmware/*.rb`) が mruby と同じに振る舞うかを確かめる方法と、その根拠をまとめる。
道具は `rake fpga:v2:accept` (mruby の test/t と gem の test)、`rake fpga:v2:gem_accept` (板の gem の picotest)。
命令の数の上限に収まらない assert (D116) は `rake fpga:v2:accept_heavy` が 1 件ずつ走らせる。Spinel があれば `rake fpga:v2:accept` の全数に入っていて、別に回さなくてよい (約 3 分)。無い機械では 2 時間半かかるので、GC、String、Hash、Array の firmware を変えた時に回す。

## test の C の helper

mruby の test の一部は、test の実行 file (mrbtest) にだけ入る C の関数 (helper) を呼ぶ。host と参照の両方に用意して比べる:

- **host:** `build_config/fpga-accept.rb` が、`fpga-tools.rb` の VM に `fpga/v2/accept/host_gem` を足す (`rake fpga:v2:accept_picoruby`、`build/picoruby-accept`)。
  mruby の `mruby-test` と `mruby-task/test` の C の file をそのまま `#include` する。
  変えるのは `tasktest.c` の `clock()` だけで、見るたびに tick が 1 つ進む (board の模型には timer が無く、時刻は命令の数で進むため)
- **参照:** `fpga/v2/accept/helpers.rb` が同じ関数の写し。accept の像にだけ firmware の後ろに足すので、firmware と同じく C の関数のフレームとして扱われる。
  クラスと名前を付けるのは、参照が一番先に走らせる `helpers_init.rb` (C の gem の init にあたる)
- gem_accept、fuzz、check は helper の無い像と VM (`build/picoruby-fpga`) を使う

## 合否

- 範囲内の assert (test) は、どれも host の PicoRuby と同じ結果でなければならない。1 件でも違えば rake は落ちる
- 範囲外にする assert は表に理由ごと書く:
  - `fpga/v2/accept/scope.tsv`: 乖離表 (docs/fpga-v2-deviations.md) の D 番号を付ける。
    assert の本文にその理由の印があることを `check_scope` が確かめる
  - `fpga/v2/accept/gem_scope.tsv`: 板の gem の test で、書き方は scope.tsv と同じ
  - `fpga/v2/accept/scope_small.tsv`: 小さいヒープ (`accept[,0,small]`) で host と違ってよい範囲内の assert。
    生きている物が pool に収まらない NoMemoryError で、その時の ref の結果を 3 列目に書く
- 外せる行は rake が知らせる:
  - 範囲外なのに host でも ref でも OK になった assert
  - scope_small.tsv にあるのに host と同じになった assert
- 全 file を回した時に、scope_small.tsv の行で assert が無くなったものは落とす。名前が変わっても表が古いまま残らないようにする

置き換えたもの: 2026-12-21 まで、合否は件数の下限で決めていた (`in_scope_min.txt`、`same_min.txt`、`same_min_small.txt`、`gem_same_min.txt`)。
範囲内の数と host と同じ数が下限を割れば落とし、上回れば下限を上げるよう印字していた。

件数の下限の欠点:

- どの assert が落ちたかを見ていない。1 件直して別の 1 件が壊れても数は変わらず、通ってしまう
- 範囲内なのに host と違う assert があっても、下限より上なら通る (小さいヒープはそれが常態だった)
- 下限を上げ忘れると、上げた分の守りが効かない

## 先行事例

件数の下限で守る例は見つからなかった (2026-12-21 に web を調べた)。
使ったのは次の 3 つで、どれも「期待する失敗を名前で表に書き、それ以外は全部通る」形である。

- **差分テスト:** 同じ入力を 2 つの実装に与えて出力を比べる (W. M. McKeeman, "Differential Testing for Software", Digital Technical Journal 10(1), 1998)。
  C compiler の Csmith (X. Yang ほか, "Finding and Understanding Bugs in C Compilers", PLDI 2011) も同じ型。
  accept は host の PicoRuby (mruby の C) を正とし、参照 v2 と比べる
- **mspec の tag (ruby/spec):**
  - CRuby 以外の処理系 (JRuby、TruffleRuby) は、まだ通らない spec を tag file (`fails:<名前>`) に書く。tag の無い spec はどれも通らねばならない
  - `--add-tags` と `--del-tags` で tag を足し引きする。通るようになった tag は外す
  - scope.tsv と scope_small.tsv はこの tag に当たる
- **test262 の期待の表:**
  - WebKit の `JSTests/test262/expectations.yaml` は、通らない test を file ごとに書く。通るようになると知らせる
  - QuickJS の `test262.conf` は、除く feature と test を書く
  - 小さいヒープのように構成ごとに別の表を持つのは、WebKit が platform ごとに表を分けるのと同じ

mspec 自体は使わない。mspec は ruby/spec を回す CRuby の道具で、mruby の文法とライブラリの範囲では ruby/spec の多くが動かない。
mruby 本体も test/t を自前の `test/assert.rb` で回しており、accept はそれに乗っている。
mspec から借りたのは tag の考え方だけで、それは scope.tsv の形で前からあった。

## テストの範囲 (カバレッジ)

合否が保証するのは「テストが通った所で host と同じ」ことまでで、テストがどこを通ったかは分からない。
テストの範囲が減っていないかは、実装の言語ごとに既製の道具で測る:

| 測る物 | 言語 | 道具 |
|---|---|---|
| host の mruby の C (accept の正) | C | gcov と lcov (GCC の `--coverage`) |
| 参照インタプリタ `tools/fpga/v2/ref.rb` | Ruby コード (CRuby) | 標準添付の `Coverage` |
| firmware `fpga/firmware/*.rb` | mruby ソースコード | 既製の道具は見当たらない |

- **gcov の使い方 (`rake fpga:v2:gcov`):**
  - `rake fpga:v2:gcov_picoruby` が `build_config/fpga-accept.rb` の VM を `CFLAGS="-g -O0 -Wall --coverage"` で `build/picoruby-gcov` に build する。cloud で約 6 分
  - accept と gem_accept の host 側だけを、その VM で走らせる (cloud で約 10 秒)
  - `gcov --json-format --stdout` の出力を C の file と関数ごとに足し、`build/fpga/v2gcov/functions.tsv` に書く
  - firmware の各 def の `# C: <file> <関数>` 注記と突き合わせ、`build/fpga/v2gcov/firmware.tsv` に書く。テストが写し元の C に届かない def が分かる
  - lcov は使わない。gcov の JSON は gcov 自身の出力の形で、足すだけなら追加の道具は要らない (Mac は gcov も container の中で回す)
  - 率は合否にしない。率と届かない def の数を計画に書き、前の回と比べる。Codecov や Coveralls の「project coverage が下がったら知らせる」と同じ型
- **最初の測定 (2026-12-21、926bb09、cloud):**

  | 測ったもの | 到達 / 全体 | 率 |
  |---|---|---|
  | vendor/picoruby の C の関数 | 3,254 / 4,354 | |
  | vendor/picoruby の C の行 | 36,031 / 52,664 | 68.4% |
  | vendor/picoruby の C の分岐 | 19,454 / 36,383 | 53.5% |
  | mruby 本体 (`picoruby-mruby/lib/mruby`) の行 | 18,196 / 24,950 | 72.9% |
  | mruby 本体の分岐 | 10,917 / 19,533 | 55.9% |

  `# C:` に C の名前を持つ firmware の def は 2,096 個あった:
  - 写し元の C にテストが届く: 1,722 個
  - 届かない: 113 個。多いのは次の 3 つ:
    - mruby-pack の C が 43 個。mruby-pack の test (`mrbgems/mruby-pack/test/pack.rb`) が accept に無い
    - picoruby-gpio が 15 個
    - numeric が 6 個
  - host の build で関数として測れない: 261 個。内訳は vm.c の `OP_` の case (79)、macro と static inline、struct、rp2040 の port
- **限界:**
  - gcov が測るのは host の C の実行で、firmware の実行ではない
  - 乖離表の箇所では C と firmware の分岐の形がずれ、C の分岐を通っても firmware の対応する分岐を通ったとは限らない
  - 範囲外の assert も host では走るので、その分も数に入る
  - firmware の mruby バイトコードの範囲を測る既製の道具は無く、参照に自前で計測を入れるのは独自の手法になるのでしない
- **カバレッジの限りについての研究:**
  - テストの範囲の率は、テストが不具合を見つける力と強くは相関しない (L. Inozemtseva and R. Holmes, "Coverage Is Not Strongly Correlated with Test Suite Effectiveness", ICSE 2014)
  - 率は合否にせず、テストの届かない所を見つける手掛かりにする
