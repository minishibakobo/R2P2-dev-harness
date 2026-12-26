# 同じバイトコード、違う VM: 置き場が変わると、良い書き方も変わるか (2026-12-26)

研究の種: **mruby の VM は小さい機械のために作られた。CPU、GPU、FPGA に置いた時、それぞれに合う VM の形と、合う Ruby の書き方は何か。**
FPGA の側は[研究の計画](fpga-research-plan.md)と[元帳](fpga-ledger.md)、言葉は[用語集](../fpga-glossary.md)。

## 材料 (もうある物)

| 物 | 中身 |
|---|---|
| ワンチップ mruby (この repo) | mruby のバイトコードを命令にする CPU (FPGA)。ランタイムは mruby ソースコードで書き、一部の関数は注釈 `#: %a{place:microcode} (Integer) -> Integer` でマイクロ命令になる。参照 `ref.rb` は CRuby でも、Spinel (AOT) で native にも、wasm にもなる |
| R2P2-darwin | PicoRuby を iPhone、Apple Watch、Mac の app に組み込む。注釈 `#: (Integer, Integer) -> Integer` の付いた関数を Spinel で native に。iPhone 16e で最大 約 50 倍 (そちらの記録)。同じ計算を手で Metal に書き写した `gpu_bench` もある (実行時に source からコンパイル) |
| mruby_pl | Perl を mruby のバイトコードにする。`PrismAST` は PicoRuby の上で Ruby の構文の木を取れる |

## 最初のベンチ: 同じ計算を 5 通りで

粒 16 個が 0〜1023 の間で跳ね返る。5 通りとも答えは同じ (`tools/vmbench/`)。粒 1 個を 1 歩進める値段。

| 書き方 | C の VM (x86、-O3) | mruby コア (FPGA、待ち無し) | AOT (Spinel、x86) |
|---|---|---|---|
| `while_if` 配列と `while` と `if` | 64 ns (1.0) | 129 cycle (1.0) | 1.6 ns |
| `each_obj` 物と `each` と attr | 116 ns (1.8) | 686 (5.3) | 1.4 ns |
| `method` 物のメソッドを呼ぶ | 115 ns (1.8) | 652 (5.1) | **1.2 ns** |
| `branchless` `if` を使わず bit の計算で | 130 ns (2.0) | 971 (7.6) | 7.6 ns |
| `map_new` 毎回新しい配列を作る | 309 ns (4.8) | 5,093 (39.6) | 15.7 ns |

GPU は手元に無いので、**32 本を横に並べ、初めの値だけ変えた時に、同時に進める割合**を実行の記録から計算した (100% なら 32 倍並ぶ)。

| 書き方 | 通訳 (全員が 1 命令ずつ、命令の種類ごとに順に) | 変換 (同じ所にいる全員が同時に) |
|---|---|---|
| `while_if` | 20% | 82% |
| `each_obj` | 18% | 84% |
| `method` | 17% | 16% (下の注意) |
| `branchless` | **100%** | 100% |
| `map_new` | 41% | 95% |

app の命令だけの数。ランタイムもバイトコードで走らせると、命令の列が揃いやすく、通訳は 30〜61%、変換は 38〜100% になる。

## 読めること

1. **順位は VM で変わる。** `branchless` は C の VM と mruby コアでは遅い (`>>`、`&`、`|` は専用の命令が無く、メソッド呼び出しになる)。横に並べる通訳の VM では、唯一 100% 揃う
2. **差の大きさも変わる。** 毎回配列を作る書き方は、CPU で 5 倍、mruby コアで 40 倍。C で書いた確保と、mruby で書いた確保の差が、書き方の罰金になる
3. **AOT では、物とメソッドの書き方が一番速い側に来る。** VM では 2〜5 倍高い
4. CPU の C の VM は、命令の 50〜74% を `mrb_vm_exec` (取り出し、分岐、演算) の中で使う。mruby コアではそこが安く、呼び出しと確保が残る。同じ言語で、無駄の場所が逆

## 弱い所

- GPU は**計算であって測定ではない**。clock、記憶の速さ、1 命令の値段、枠と記憶を置く場所を入れていない。`method` の「変換」は、進める順の決め方 2 つの良い方で、もっと良い決め方がありそう
- 計算は 1 種類、粒は 16 個。AOT の 1〜2 ns は測る限界に近い。FPGA はシミュレーション
- iPhone、Mac、Watch では、まだ何も測っていない

## 広げる軸

- **入口**: Ruby、Perl、ほか。出る物は同じバイトコード
- **置き場**: 通訳、マイクロ命令、native (AOT)、GPU、専用回路。注釈か、測って自動で決める
- **単位**: 1 本を速く / 同じプログラムを大量に / 複数のコアに自動で割り振る
- **記憶**: GC と heap をどこに置くか。Apple の機械は CPU と GPU が同じ記憶を見る (unified memory) ので、写さずに渡せる
- **バイトコードをさらにコンパイルする**: iPhone の普通の app は CPU の機械語を実行時に作れない。GPU の shader は実行時に source から作れる (App Store の審査で通るかは未確認)
- **コンパイル自体を GPU で**: 構文解析や最適化を並べられるか

## Perl を mruby コアで走らせた (2026-12-26、シミュレーション、記憶の待ち無し)

mruby_pl の fixture を、Perl → Ruby → mrbc → `.mrb` にして、起動の後から回路だけで終わりまで走らせた。
`hello`、`fizzbuzz`、`closure_counter`、`fib`、`strings` の 5 本とも、出力が本物の `perl` と host の PicoRuby と同じ。
33.55 MHz なら `hello` は 0.25 秒 (ほとんどは Perl 用の部品 56 KB を読み込む分)、`fib(20)` は 2.7 秒。

**変換器そのもの (字句解析、構文解析、Ruby のソースを出す所。`.mrb` で 265 KB) も回路で走った。** 出る Ruby は PC で変換した物と同じ。読み込みに 0.74 秒、変換は `hello` 0.8 秒、`fib` 1.7 秒、`fizzbuzz` 2.5 秒。

- 板の上で Perl を動かすには、あと 1 段要る: 出てくるのは Ruby のソースで、それをバイトコードにする prism と mruby-compiler は C なので、このコアでは走らない。
  変換器の木から直に `.mrb` を出す部品を mruby ソースコードで書けば、Ruby より先に Perl が板の上でコンパイルできる形になる。`.mrb` を読み込む部分は firmware にもうある
- 走らせて見つけた不具合: `Kernel.print` / `Kernel.puts` / `Kernel.p` が、mruby コアの側では private (host では呼べる)。試す時は `$stdout.print` に言い換えた。まだ直していない
