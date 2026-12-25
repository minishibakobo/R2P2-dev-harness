# 引き継ぎ: v2 で最初のゲームを板に載せる (2026-12-25)

FPGA は v2 に一本化する (user と決めた)。`rite_core` は凍結し、機能を足さない。v2 が板でゲームを動かしたら外す。
理由: 回路を 2 つ直し続けることと、app が rite_core の制限 (無い命令、表の上限) に合わせた書き方になることを避けるため。

目標は、`fpga/rite/rhythm.rb` が v2 で動く Chromatic。残りの機能はその後に足す。

## 今の状態

| 物 | 状態 |
|---|---|
| 意味 (参照 `ref.rb` と firmware) | host の PicoRuby `09dbb9d` と accept 1,967 / 1,967、gem_accept 759 / 759。ソフトの模型での数で、回路の数ではない |
| コア `rite_v2_core` | シミュレーションで、プログラムの途中の 10,000 命令が `fpga/v2/programs/` の 24 本中 21 本で参照と一致。起動から終わりまで回路だけで走らせたことは無い |
| 大きさ (yosys) | LUT 8,944。`rite_mem` と合わせ約 10,150 / 予算 10,500。無い手順と、画面と音をつなぐ分が、余りの約 350 に入るかは分からない |
| 速さ | 5.3 と 7.4 cycle / 命令 (記憶の待ち無し)。33.55 MHz に入るかは未確認 (段数 31) |
| 記憶 `rite_mem` | 回路とテストはある。コアにはつないでいない |
| 画面 (`LCD`) と音 (`PSG`) | v2 の firmware に無い。番地は `tools/fpga/mmio.rb` に決めてある |
| `rite_core` | `rhythm.rb` は 2026-12-21 に板で遊べた。64 bit の Integer と表の拡大 (C6a、C6b) は回路と host まで。板では確かめていない |

## 順番

| 順 | 仕事 | 終わりの線 | 場所 |
|---|---|---|---|
| 1 | v2 のコアだけを Gowin で合成する (2〜4 と並行) | LUT、BSRAM、Fmax の数が計画 doc に載る | Mac |
| 2 | 起動とゲームに要る手順をコアに足す | `programs/` の 24 本が、起動から終わりまで回路で参照と一致 | cloud |
| 3 | `LCD` と `PSG` を v2 の firmware に | `rhythm.rb` のピン・画面・音の列が、参照で host と一致 | cloud |
| 4 | PC で遊べるエミュレーター (下の節) | user が `rhythm.rb` を PC で遊べる (2026-12-25 にできた。下の節の「形」) | cloud が作り、Mac で遊ぶ |
| 5 | コアに `rite_mem` と装置をつなぐ | `rhythm.rb` が起動から回路だけで動き、host と同じ列を出す | cloud |
| 6 | 合成、SRAM へ書き、遊ぶ | user が目と耳で確かめる | Mac |
| 7 | 絵を描く回路 (スプライト、背景) の設計 | 別に決める | 両方 |

1 を先に始める。33.55 MHz に入らなければコアの組み方から直すことになり、2 と 5 に響くため。
4 は 3 が済めば始められ、2 と 5 を待たない。

## 遊べるエミュレーター (4)

参照 v2 (ソフトの模型) に、画面の窓、キー入力、音をつなぐ。

**なぜ作るか**: 「エミュレーターで動く」を、板へ進む前の簡単な関所にするため (user と決めた、2026-12-25)。直して遊ぶ繰り返しが、合成も板も無しで回る。
回路も同じ参照と命令ごとに突き合わせるので、関所で見た動きがそのまま回路の正になる。別の実装のエミュレーターを作らないのは、この正を 2 つにしないため。

- 関所で見る物: app が最後まで動く、画面・音・ボタンの反応、1 frame の命令の数 (画面に出す)。数の目安は 60 fps で約 7.5〜10 万 (33.55 MHz、記憶の待ち無しの見込み)
- 通っても分からない物は、下の「分からないこと」。そこは回路の突き合わせ (5) と板 (6) が見る

- 速さの見込み: 参照は cloud で 1 秒に約 960 万命令 (accept、Spinel)。板の見込み (33.55 MHz で約 450〜630 万命令、記憶の待ち無し) より速い。Mac の速さは測っていない
- 板と同じ番地 (`tools/fpga/mmio.rb`) の装置を通す。app は板と同じ物を、変えずに走らせる
- 自動の検査 (`.stim` を入力にした、host との列の比較) は今のまま残す。エミュレーターは人が遊んで確かめる物で、検査の代わりにはしない
- **形 (2026-12-25 に作った):** 参照と同じソースを Spinel → C → emscripten で wasm にし、起動の後の状態と app の `.mrb` を入れた 1 枚の HTML。ブラウザで開くだけなので Mac にもスマホにも何も足さない。音は picoruby-psg の音源の C をそのまま wasm に。ソースは `tools/fpga/v2/emu/` と `tools/fpga/v2/emu_build.rb`
- 作る: `rake "fpga:v2:play[fpga/rite/rhythm.rb]"` → `build/fpga/v2emu/rhythm.html`。エンジンを作る所だけ Spinel と emcc (cloud で `apt-get install -y emscripten`。Mac の host には入れない) が要る。ページの中で `.rb` を書き換えてその場で動かせる (`.rb` か `.mrb` を開いてもよい)
- 確かめる: `rake fpga:v2:play_check` (node の上の wasm で `fpga/rite/` の app を走らせ、host と列を比べる)、`rake fpga:v2:apps` (native の参照で同じ比較。`picoruby:check` に入っている)
- 測った数: `rhythm.rb` は 1 frame に多くて約 23,000 命令 (目安 83,000)。wasm は 1 秒に約 540 万命令 (cloud の node、8,900 万命令の loop)。スマホの速さは測っていない
- 板の速さに合わせて、1 ms に 5,000 命令までしか走らせない。超えた分は時刻が遅れ、画面の「間に合わなかった frame」に数える
- ページの中のコンパイラー: 上流の mruby-compiler と mrbc (C) をそのまま wasm にした物。見ている人のブラウザの中で動き、server も板も使わない。host の mrbc と同じ設定 (`-D` を host の build から取る) で、出る `.mrb` はバイトで同じ (`play_check` が 183 本で比べる)。FPGA の上のコンパイル (D30) とは別
- VM は PicoRuby.wasm (上流の picoruby-wasm) と分け合わない: あちらは C の VM で、関所で見たいのは v2 の firmware と参照の動きのため
- 分からないこと: Fmax、FPGA に入るか、PSRAM の待ち、本物の画面・音・ボタンの感じ。速さを板に合わせて遅くするのは、板で測ってから

## cloud の始め方 (2〜5)

- skill `r2p2-v2` の「0. 状態を見る」と B。無い手順の一覧と設計は [コアの組み方](../specs/2026-12-24-fpga-v2-core-microarch.md) の「まだ無い手順」
- 最初に、マイクロ命令の記憶を 2,048 → 3,072 語に広げる (約 330 語足りない見込み。番地 12 bit、BSRAM 8 → 12)
- 先に要るのは、context の切り替え、`__fpga_run`、`__fpga_vm_exec`、時刻の割り込み、MMIO (プログラムは main の task として走る)
- `LCD` と `PSG` の C は `firmware-patches/posix-board-psg.patch` と `fpga/gems/picoruby-lcd`、vendor の picoruby-psg。`rhythm.rb` が使うメソッドだけから始める
- 環境「R2P2-dev-harness」の setup script に Spinel の行がまだ無い (user に頼んである)。`vendor/spinel` が無いと参照が 25〜35 倍遅い

## Mac の始め方 (1)

- main を取り込み、`rake refresh` (`picoruby.lock` が `09dbb9d` に上がった)
- `rite_v2_core` だけを合成する rake はまだ無い。口の数がピンより多いので、入出力を flop と shift register でくるむ小さい top が要る
- 見る数: LUT、BSRAM (マイクロ命令の記憶は 2 口で、8 個に入るか)、Fmax (目標 33.554432 MHz)、一番遅い道
- 数は Chromatic の計画の「資源の予算」と記録に書く。間に合わなければ、一番遅い道の report を cloud に渡す
- Mac にしかできない残り: macOS の Spinel、`synth_test` の `test_adder_depth_is_the_depth_unit`、上流の `RAMPORTCOUNT` を 6 に、Pico 2 W で 1 行にした `machine-usb-boot.patch` の確かめ
