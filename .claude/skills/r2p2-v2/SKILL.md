---
name: r2p2-v2
description: >-
  R2P2-dev-harness の FPGA v2 (mruby の C を写した firmware、参照 ref.rb、マイクロプログラム式のコア) を続ける手順。
  上流の PicoRuby / mruby の更新を拾って検査を回し直し、写しを直してレポートを残すとき、
  コアの不具合・速さ・LUT・段数・マイクロ命令の語を直すとき、突き合わせの食い違いを追うときに使う。「PicoRuby を更新」「picoruby update」
  「上流に追随」「picoruby.lock」「v2 の続き」「語を空ける」「コアを速く」「LUT を減らす」「突き合わせ」と言われたときに使う。
---

# r2p2-v2: 上流に追随しながら v2 を進める

仕事は 2 つで、どちらから始めてもよい。

- **A. 追随**: 上流の PicoRuby の版を上げ、変わった C を写し直す
- **B. 回路**: v2 のコアの不具合、速さ、大きさ

分担: `rake picoruby:*` と検査は決まった答えを出すだけで、推論を使わない (CI でも手でも同じ)。このスキルの仕事は、その出力を読んで決めて直すこと。
**数と合否はコマンドの出力から取る。** 読んだ印象で「通るはず」と書かない。

今の順番は板が先 ([引き継ぎ](../../../docs/superpowers/handoffs/2026-12-25-v2-first-game.md))。速さの調整は、Gowin の数が出てから。

守ること (CLAUDE.md に加えて):

- 意味の正は host の PicoRuby。assert を外す、上限を緩める、範囲 (`scope*.tsv`) を狭める形で合わせない。どうしても要る時は、理由と数を乖離表 (`docs/fpga-v2-deviations.md`) と PR に書く
- 上流へ issue や PR を出さない。不具合は `docs/issues/` に書く
- commit の message は英語、PR は日本語で「何を変えたか」「確かめたこと」「まだの物」。通っていない物はそのまま書く
- 板で動いたとは、焼いて目視するまで書かない

## 0. 状態を見る (毎回最初に)

```sh
export LANG=C.UTF-8
cat picoruby.lock                       # 今の版
ls docs/picoruby-updates/ | tail -3     # 前の更新のレポート (「対応」に残りがあるか)
ls -ld vendor build                     # symlink なら、下の「場所」
bundle exec rake fpga:doctor
```

**場所**: `picoruby:update` と `picoruby:check` は `vendor/picoruby` を書き換えて host を build し直すので、`vendor/` と `build/` がほかの checkout への
symlink だと止まる。worktree で回す時は、symlink を消して写しを持つ (main の checkout を `$M` として):

```sh
rm vendor build && mkdir -p vendor build/fpga
cp -a $M/vendor/picoruby $M/vendor/spinel vendor/ && cp -a $M/build/fpga/tools build/fpga/
```

`vendor/spinel` が無いと参照が CRuby で走り、25〜35 倍遅い。`picoruby:diff` はどこでも回せる (vendor に触らない)。
picoruby の build を伴う rake を 2 つ同時に回さない (patch を当てて戻す所が取り合う)。

- app を遊んで確かめる: `rake "fpga:v2:play[fpga/rite/rhythm.rb]"` が 1 枚の HTML を作る。自動の比較は `fpga:v2:apps` (native) と `fpga:v2:play_check` (wasm)

## A. 上流に追随する

### A1. 差を見る (1 分以内)

```sh
rake picoruby:diff                      # 上流の先頭と。rake "picoruby:diff[<sha>]" で版を決める
```

`tmp/work/picoruby/diff.md` に、commit、変わったテスト、当たらない patch、**写し元の C が変わった `# C:` 注釈**の一覧。`diffs/<path>__<名前>.diff` が関数ごとの差。
関数の全文は `rake "picoruby:c[src/kernel.c,recursive_p+same_method_p,<sha>]"` (sha を省くと lock の版)。差だけでは、新しく足された補助関数の中身が見えない。
注釈の一覧は、写しのある関数しか挙げない。**同じメソッドが新しい別の C の関数に差し替わった物** (例: `Array#pop` が `mrb_ary_pop` から `mrb_ary_pop_m` へ) は、
版を上げた後の棚卸し (`fpga/v2/inventory.tsv` の diff で、関数の名前か引数の数が変わった行) で見つける。

### A2. 分ける

`diffs/` を 1 つずつ読み、次のどれかに分ける。多ければ gem か file ごとに subagent に読ませてよい (渡すのは diff と写しの場所。答えは分類と根拠の 1 行)。

| 分類 | すること |
|---|---|
| 意味が変わった | firmware (と、注釈が `ref.rb`・`image.rb`・`layout.rb` にあれば、そこ) を写し直す |
| 書き方だけ (改名、`mrb_state` の渡し方、速さ、型の幅) | 写しは変えない。名前が無くなったなら注釈を新しい名前に |
| 回路に当たる (`vm.c` の命令、呼び出し、GC の確保、`mrb_callinfo`) | 参照を直し、マイクロ命令 (`fpga/v2/ucode/`) を合わせ、B の突き合わせ |
| v2 に当たらない (32 bit でない build、使わない gem) | 何もしない |
| 上流の不具合に見える | 小さい再現を作り、`docs/issues/` に書く。写しは上流のとおりにする (host と同じが正) |

### A3. patch を直し、版を上げる

「当たらない」patch を `firmware-patches/` で直す (新しい版の file を見て、同じ意味で当て直す)。
`posix-board-*.patch` は Mac の側との約束なので、中身の意味を変えない。直したら `rake picoruby:diff` で全部「当たる」になるのを見る。

```sh
tools/common/run_log.sh update bundle exec rake picoruby:update   # runner に渡す (skill r2p2-run)。lock、refresh、build、検査を全部
```

写し直す物が多いと分かっている時は、棚卸し (`inventory`) が済んだ所で止めてよい (lock、vendor、host の build ができている)。写し直してから A5 の全部を回す。
落ちた検査があっても最後まで回り、`docs/picoruby-updates/<日付>-<sha>.md` に数と一覧を書く。「対応」の節だけが手で書く所で、回し直しても消えない。

### A4. 直して回し直す

写しを直し、関係する検査だけを回す。レポートと `fpga/v2/results.tsv` は書き直される。

```sh
bundle exec rake "fpga:v2:accept[array+hash]"            # 直した所だけ早く
bundle exec rake "picoruby:check[tests+accept+gem_accept]"
```

- 新しいメソッド (レポートの「増えた」) は写す。C の写しなら `# C: <file> <関数>`、layout の数字なら `# L:` の注釈を必ず付ける (`firmware_test` が見る)
- 定数や構造体の欄が動いたら、firmware の中の数字も全部変わる。`# L:` の付いていない行が漏れるので、注釈の検査が通っても、同じ数字の行を grep で見る
- 像の欄 (`IMG_FIELDS`) を足す時は後ろに。間に入れると番号が全部ずれる
- 新しいテストが範囲外なら `scope.tsv` に理由つきで

### A5. 終わらせる

1. 最後に `rake picoruby:check` を全部回す (「回していない検査」が無いレポートにする)
2. レポートの「対応」に、分類ごとの数、直した物、残した物と理由を書く
3. main を取り込んで PR。`picoruby.lock`、レポート、`results.tsv`、`inventory` を同じ PR に入れる
4. host のメソッドが変わって `fpga/rite/` の生成物に当たる時は、CLAUDE.md の「約束」のとおり `rake fpga:rite:check` (検査の `rite`)

## B. 回路を進める

形、決めたこと、確かめた範囲は [コアの組み方](../../../docs/superpowers/specs/2026-12-24-fpga-v2-core-microarch.md)。資源の残りと、使った分の得は[総勘定元帳](../../../docs/research/fpga-ledger.md)。ここは回し方だけ。

### B1. 1 周

1. 参照 (`tools/fpga/v2/ref.rb`) の method を読む。それが意味の正で、マイクロの手順はその写し
2. `fpga/v2/ucode/*.rb` に書く。`u` の 1 行が 1 cycle。欄と決まりは `tools/fpga/v2/ucode.rb` の頭
3. 突き合わせる (参照の途中の記憶から始め、命令ごとの {pc, ci} と、終わりの記憶の全部を比べる)

```sh
D="ruby tools/fpga/v2/core_debug.rb"
$D run game_while 1500000 20000         # 合えば same と CPI。4 つ目に 1 で、記憶が待たせる
$D run fpga/v2/programs/basics.rb 30000 20000
$D bisect game_each                     # 食い違ったら、最初の命令を探して tmp/work/core/last/ に残す
$D trace 2 | cut -c1-200                # その最後の 2 命令を、マイクロ命令ごとに
$D profile game_each                    # どの手順が cycle を使っているか
```

4. 足りない場合が見つかったら、`fpga/v2/programs/` に短い program を足す。host、参照、回路の 3 つで同じ出力になること
5. 大きさ: `bundle exec rake "fpga:synth[rite_v2_sys]"`。資源の上限は上げない。超えたら、足す前に減らす
6. 検査一式 (skill `r2p2-run`)
7. 得と払を `fpga/v2/ledger.rb` に 1 本書いて `rake fpga:v2:ledger`、仮説と経緯を[研究の計画](../../../docs/research/fpga-research-plan.md)の台帳に。捨てた案も理由と一緒に残す。その後に PR

### B1b. firmware の関数をマイクロ命令へ移す (生成器)

1. 関数の `# C:` の行の上に `#: %a{place:microcode} (Integer a) -> Integer` を書く (型は本体と合わせて検査される)。変えられない関数は、理由の付いた `Error` で止まる。関数の側を生成器に合わせて曲げない
2. `bundle exec rake fpga:v2:lint` (RuboCop、数秒) で、変えられない書き方と型の間違いを行ごとに見る
3. `bundle exec rake fpga:v2:ugen` で参照の側 (`tools/fpga/v2/ref_gen.rb`) を作り直す。firmware のその関数を変えた時も
4. `core_debug.rb run` が `same`、`core_test.rb` が通る。語の残り (3,072 まで) と、primitive の数 (64 まで) を見る
5. `AWFY=<dir> bundle exec rake fpga:v2:ledger_measure` で測り、`fpga/v2/ledger.rb` に仕訳を書いて `rake fpga:v2:ledger`。得は 1 操作でなく仕事全体で見る。作る前に `:planned` の見積もりも書き、同じ id の実績と並べる。減らなければ注釈を外す

### B2. 踏んだ罠

- 途中の記憶は時刻を含み、走らせるたびに違う。食い違いが出たら `last/` を取っておく。もう 1 度走らせて合っても、直ったのではない
- `ret` の戻り先は 2 段。呼び出しの中の呼び出しの中では呼べない
- 今届いた読みの結果を同じ cycle に使えるのは、写し、and / or / xor、番地、書く物だけ (足し算は 1 cycle 待つ)。待ちは回路がするので、書く側は気にしなくてよいが、遅くはなる
- 今の stack の値は窓にある。生の番地 (`ld32`) で読むと古い。tb が止める
- 命令の operand の無い欄は 0 のまま罠に渡る。デコードで別の物を出すと、罠の引数が参照と変わる
- 書きの番地は `a + imm`、`b` は書く物。`img_store` を使う
- マイクロ命令は、組み立ての後に片付く (`ushare.rb`): 同じ終わりは 1 つになり、1 行でできる 2 行組は 1 行になる。だから行の番号は書いた順と違い、`core_debug.rb` の label ごとの cycle は、共有した行の分だけずれる
- 記憶の枠 (`mrb_callinfo`) へ書く手順を足したら、枠の控え (コアの組み方の「枠の控え」) が捨てられるかを確かめる
- LUT は `unique case` の書き方や、選べる物の数で大きく動く。部品ごとに `synth_gowin` で数えてから決める

### B3. firmware の関数をマイクロ命令へ移す

関数の上に注釈 `#: %a{place:microcode} (...) -> ...` を付け、`rake fpga:v2:ugen` で参照の側を作り直す。変えられない形は RuboCop (`rake fpga:v2:lint`) が、その行で言う。
速くなったかは 1 つの操作でなく仕事全体で測る (`new` だけで測って捨てかけた物が、仕事全体では 6% 効いた)。
