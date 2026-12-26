# 引き継ぎ: v2 で最初のゲームを板に載せる (2026-12-25)

FPGA は v2 に一本化する (user と決めた)。`rite_core` は凍結し、機能を足さない。v2 が板でゲームを動かしたら外す。
理由: 回路を 2 つ直し続けることと、app が rite_core の制限 (無い命令、表の上限) に合わせた書き方になることを避けるため。

目標は、`fpga/rite/rhythm.rb` が v2 で動く Chromatic。残りの機能はその後に足す。

**次にするのは 1 (Gowin で測る)。** 速さの調整はここで止め、板を先にする (user と決めた、2026-12-26)。続きの条件は[トレードオフの地図](../../research/fpga-tradeoffs.md)の 5.

## 今の状態 (2026-12-26)

| 物 | 状態 |
|---|---|
| 意味 (参照 `ref.rb` と firmware) | host の PicoRuby `09dbb9d` と accept 1,967 / 1,967、gem_accept 793 / 793。`LCD` と `PSG` もある |
| コア `rite_v2_core` | 手順は全部ある。mruby の test (accept の file) を、**回路だけで起動の直後から終わりまで**走らせて、出力が参照と同じ (`rake fpga:v2:core_accept`、数は下) |
| 束ねた回路 `rite_v2_sys` | コア + cache + PSRAM の口 + 時計。`fpga/rite/` の app 7 本の 2 秒分のピン・画面・音が host と同じ並び。`rhythm.rb` で忙しいのは時間の約 4% (`rake fpga:v2:sys`、シミュレーション) |
| 大きさ (yosys) | `rite_v2_sys` で LUT 10,443 / 予算 10,500、BSRAM 32、段数 26。装置 (画面、音源、GPIO) を足して BSRAM の予算 35 |
| 速さ | 決まった仕事 5 本で、12-26 の始めより平均 28% 減 ([元帳](../../research/fpga-ledger.md))。33.55 MHz に入るかは未確認 |
| 板へ運ぶ像 | `rake "fpga:v2:image[app]"` が 2.5 MB の列を作り、`rite_v2_load` が 1 bit ずつ受けて PSRAM へ書く。板の JTAG とはまだつないでいない |
| 板 | v2 は 1 度も載せていない |

## 順番

| 順 | 仕事 | 終わりの線 | 場所 |
|---|---|---|---|
| 1 | v2 のコアだけを Gowin で合成する (2〜4 と並行) | LUT、BSRAM、Fmax の数が計画 doc に載る | Mac |
| 2 | 起動とゲームに要る手順をコアに足す (済) | `programs/` の 24 本が、起動の直後から終わりまで回路で参照と一致 | cloud |
| 3 | `LCD` と `PSG` を v2 の firmware に (済) | `rhythm.rb` のピン・画面・音の列が、参照で host と一致 | cloud |
| 4 | PC で遊べるエミュレーター (下の節) | user が `rhythm.rb` を PC で遊べる (2026-12-25 にできた。下の節の「形」) | cloud が作り、Mac で遊ぶ |
| 5 | コアに `rite_mem` と装置をつなぐ (済、シミュレーション) | `rhythm.rb` が起動の直後の像から回路だけで動き、host と同じ列を出す | cloud |
| 6 | 合成、SRAM へ書き、遊ぶ | user が目と耳で確かめる | Mac |
| 7 | 絵を描く回路 (スプライト、背景) の設計 | 別に決める | 両方 |

1 を先に始める。33.55 MHz に入らなければコアの組み方から直すことになり、2 と 5 に響くため。
4 は 3 が済めば始められ、2 と 5 を待たない。

## 遊べるエミュレーター (4)

参照 v2 (ソフトの模型) に、画面の窓、キー入力、音をつなぐ。

**なぜ作るか**: 「エミュレーターで動く」を、板へ進む前の簡単な関所にするため (user と決めた、2026-12-25)。直して遊ぶ繰り返しが、合成も板も無しで回る。
回路も同じ参照と命令ごとに突き合わせるので、関所で見た動きがそのまま回路の正になる。別の実装のエミュレーターを作らないのは、この正を 2 つにしないため。

- 関所で見る物: app が最後まで動く、画面・音・ボタンの反応、1 frame の命令の数 (画面に出す)。数の目安は 60 fps で約 67,000 (束ねた回路のシミュレーションで 8.4 cycle / 命令、33.55 MHz)
- 通っても分からない物は、下の「分からないこと」。そこは回路の突き合わせ (5) と板 (6) が見る

- 速さの見込み: 参照は cloud で 1 秒に約 960 万命令 (accept、Spinel)。板の見込み (33.55 MHz で約 450〜630 万命令、記憶の待ち無し) より速い。Mac の速さは測っていない
- 板と同じ番地 (`tools/fpga/mmio.rb`) の装置を通す。app は板と同じ物を、変えずに走らせる
- 自動の検査 (`.stim` を入力にした、host との列の比較) は今のまま残す。エミュレーターは人が遊んで確かめる物で、検査の代わりにはしない
- **形 (2026-12-25 に作った):** 参照と同じソースを Spinel → C → emscripten で wasm にし、起動の後の状態と app の `.mrb` を入れた 1 枚の HTML。ブラウザで開くだけなので Mac にもスマホにも何も足さない。音は picoruby-psg の音源の C をそのまま wasm に。ソースは `tools/fpga/v2/emu/` と `tools/fpga/v2/emu_build.rb`
- 作る: `rake "fpga:v2:play[fpga/rite/rhythm.rb]"` → `build/fpga/v2emu/rhythm.html`。エンジンを作る所だけ Spinel と emcc (cloud で `apt-get install -y emscripten`。Mac の host には入れない) が要る。ページの中で `.rb` を書き換えてその場で動かせる (`.rb` か `.mrb` を開いてもよい)
- 確かめる: `rake fpga:v2:play_check` (node の上の wasm で `fpga/rite/` の app を走らせ、host と列を比べる)、`rake fpga:v2:apps` (native の参照で同じ比較。`picoruby:check` に入っている)
- 測った数: `rhythm.rb` は 1 frame に多くて約 23,000 命令 (目安 67,000)。wasm は 1 秒に約 540 万命令 (cloud の node、8,900 万命令の loop)。スマホの速さは測っていない
- 板の速さに合わせて、1 ms に 4,000 命令までしか走らせない。超えた分は時刻が遅れ、画面の「間に合わなかった frame」に数える
- ページの中のコンパイラー: 上流の mruby-compiler と mrbc (C) をそのまま wasm にした物。見ている人のブラウザの中で動き、server も板も使わない。host の mrbc と同じ設定 (`-D` を host の build から取る) で、出る `.mrb` はバイトで同じ (`play_check` が 183 本で比べる)。FPGA の上のコンパイル (D30) とは別
- VM は PicoRuby.wasm (上流の picoruby-wasm) と分け合わない: あちらは C の VM で、関所で見たいのは v2 の firmware と参照の動きのため
- 分からないこと: Fmax、FPGA に入るか、PSRAM の待ち、本物の画面・音・ボタンの感じ。速さを板に合わせて遅くするのは、板で測ってから

## Mac でまとめてすること (板と Gowin が要る物)

user の指示 (2026-12-25): 実機が要ることは、後でまとめてする。上から順に。前の物が駄目なら次へ進まない。

始める前: main を取り込み、`rake refresh` (`picoruby.lock` は `09dbb9d`)。

1. **大きさと速さを Gowin で測る。** `rake fpga:v2:gowin`。`chromatic:build:*` と同じ `gw_sh` とライセンスの環境変数を使う。
   `build/fpga/v2gowin` に project を作り、合成して、大きさと Fmax を出す。測るためだけの物で、板には書かない (top は `rite_v2_synth_top.sv`)。
   `gw_sh` が別の機械にあれば、dir ごと写して `gw_sh build.tcl`。Gowin ではまだ 1 度も回していない (verilator の構文検査だけ通った)。
   見る数: LUT、BSRAM (マイクロ命令の記憶は 2 口で 12 個に入るか)、clk 33.554432 MHz と xclk 67.1 MHz に入るか、一番遅い道。
   結果は、入っても入らなくても、出た数と `impl/pnr/*_tr_content.html` の遅い道の上から 10 本を、この doc か PR に書く。直すのは cloud

   | 結果 | 次 |
   |---|---|
   | 大きさも速さも入る | 2 へ |
   | 速さだけ入らない | 遅い道を cloud で直し、もう 1 度測る |
   | LUT か BSRAM が大きく違う | 予算を、yosys でなく Gowin の数で決め直す (人が決める) |
2. **PSRAM の口を足す。** 上流の `RAMPORTCOUNT` を 6 にする patch (`tools/chromatic/`)。口の約束は `rite_mem_port.sv` の頭。
   シミュレーションの model は上流の source を読んで合わせた物なので、実際の待ちと、画面と分け合った時の動きをここで見る
3. **像を運ぶ道。** `rite_v2_load.sv` の `sclk` / `sbit` / `svalid` に、JTAG の user のレジスタ (Gowin の `GW_JTAG`) をつなぐ。
   flash も ESP32 も書かない。`ready` が立ってから送り (始めに 7 MB を 0 で埋める)、`done` か `bad` を読む。2.5 MB は 10 MHz で約 2 秒。
   Mac から送る道具は、今 SRAM に書くのに使っている物で user のレジスタへ流せるかを先に調べる
4. **EMU の置き換え。** `chromatic_rite_emu.sv` の `rite_core` を `rite_v2_sys` + `rite_v2_load` に。`rite_mmio`、`chromatic_rite_psg`、`chromatic_rite_video` は同じ `io_*` の bus でそのままつながる。
   `rite_v2_sys` の parameter を忘れずに渡す: `UCODE` (`ucode.hex` の path) と、`BOP_ADDR` (既定は 0 で、板では間違い。値は `gowin.rb` が作る top に出る)
   ESP32 は今の振る舞いのまま
5. **SRAM に書いて遊ぶ。** `rhythm.rb` を user が目と耳で確かめる。ここまで来て初めて「板で動いた」と書く
6. ほかに残っている物: macOS の Spinel、`synth_test` の `test_adder_depth_is_the_depth_unit`、Pico 2 W で 1 行にした `machine-usb-boot.patch` の確かめ

## cloud で続けられること

- コアを速くする: 急がない (`rhythm.rb` は時間の約 4%)。待ちの内訳と、Gowin の数を先に見る理由は [コアの組み方](../specs/2026-12-24-fpga-v2-core-microarch.md) の「束ねた回路」
- 絵を描く回路 (順番 7): [設計案](../specs/2026-12-25-fpga-v2-graphics.md)。user がどの形にするかを決めてから
- 環境「R2P2-dev-harness」の setup script に Spinel の行がまだ無い (user に頼んである)。`vendor/spinel` が無いと参照が 25〜35 倍遅い
- 研究として出すなら: [先行研究](../../research/fpga-prior-art.md) に、新しいと言えない物、新しくできそうな所、要る比較をまとめた
