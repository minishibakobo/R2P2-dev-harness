# 先行研究: 言語のバイトコードを FPGA で走らせる物 (2026-12-25 に調べた)

v2 (mruby のバイトコードを直接実行するコア) の、何が新しくて何が新しくないかを決めるための調査。
検索は日本語と英語で約 20 回。**CiNii、IEEE Xplore、ACM の全文、国内の研究会の予稿は引いていない**ので、「無い」は「この範囲では見つからなかった」の意味。

「読んだ物」: 本文 = 原典を読んだ、一部 = 該当の節だけ、要約 = 検索の要約だけ (引用する前に原典を読む)。

## mruby

| 物 | 何をしたか | v2 との違い | 読んだ物 |
|---|---|---|---|
| 前田・田中 (2024)「組込み開発向けスクリプト言語 mruby/c を支援するハードウェアアクセラレーションの開発」コンピュータソフトウェア 41(2) pp. 60–79、[DOI](https://doi.org/10.11309/jssst.41.2_60)、[2 ページの報告](https://www.fitc.pref.fukuoka.jp/data/kenkyu-seika/report/no34/2024_kenkyuhoukoku_027.pdf) | DE0-Nano の Nios II/f で走る mruby/c の VM を、Malloc、Load_Decode、Symbol の 3 つの回路で助ける。最大 約 1.4 倍 | VM は C のまま普通の CPU で走る。命令の実行とメソッドの処理は「従来通り仮想マシンで処理する」と明記。mruby/c は小さい別の VM | 報告は本文、論文は一部 (関連研究、まとめ、規模) |
| 森脇 (2012)「RiteVM の実装と検証について」[J-STAGE](https://www.jstage.jst.go.jp/article/jceeek/2012/0/2012_403/_pdf/-char/en) | FPGA の上で mruby を動かす計画。この時点では Windows で動作の検証をしていた | VM を C で動かす移植で、回路にしていない | 本文 |
| kimushu (2013)「[rubic](https://kimushu.thyme.jp/blog/2013/11/)」 | mruby を Nios II で動かす。命令を足して速くできないかが動機 | 普通のソフトコアの上の C の VM。足した命令の結果は記事に無い | 記事 |
| 大阪工業大学 (2020)「組み込みシステムの実現に必要なプロセッサにおけるカスタマイズ機能の検討と実現」 | 「FPGA 上に mruby VM をハードウエアとして実装する構成を目指す」(検索の要約) | **一番確かめたい物。** ページは 404 で読めなかった。どこまで作ったか不明 | 要約 |
| [mruby on Resource-Constrained Low-Power Coprocessors](https://dl.acm.org/doi/pdf/10.1145/3679007.3685064) (2024) | ESP32 の低電力コプロセッサーで mruby。JIT | 回路ではない | 要約 |

## ほかの言語

| 物 | 何をしたか | v2 の主張に効く所 | 読んだ物 |
|---|---|---|---|
| [ZINC](https://github.com/mtelvers/zinc-fpga) (OCaml、2026-12) | OCaml のバイトコードの CPU。変えていない toplevel が板で動く。GC、例外、effect、object は回路。ほかは host の PC か、**OCaml で書いた firmware**。SD カードから PC 無しでも起動する | **一番手強い。** 参照の処理系の trace と命令ごとに比べ、公式の test も板で回す (215 本中 163 本)。[設計の変更の記録](https://github.com/mtelvers/zinc-fpga/blob/main/doc/core-restructure.md)が、機能ごとの LUT を測って境目を動かしている | repo の README、設計の記録、結果、コアの頭 |
| [JOP](https://www.jopdesign.com/doc/tparch.pdf) (Java、2000 年代) | マイクロプログラム式の Java の CPU | **「複雑な命令はその言語自身で書く」の先例。** 201 個の命令のうち 43 がマイクロ命令 1 つ、93 がマイクロ命令の列、40 が Java で書かれている (2.3.4、2.3.5)。GC も Java らしいが、本文では確かめていない | 一部 |
| [Java のプロセッサーの概説](https://www.jopdesign.com/doc/chap_javahw.pdf) (Schoeberl) | picoJava、aJile、SHAP、jamuth ほか | どれも「簡単な命令は回路、複雑な命令はマイクロ命令か Java」と書いてある (1.2.9)。SHAP は GC を助ける回路を持つ | 一部 |
| [PyXL](https://news.ycombinator.com/item?id=43820228) (Python、2025) | CPython のバイトコードを自作の命令に変えて走らせる。FPGA で 100 MHz | Python の一部だけ、CPython 3.11 に結び付く、と作者が書いている | 作者の書き込み |
| [fpga_python](https://github.com/llazzaro/fpga_python) (2026) | CPython 3.14.4 の関数のバイトコードをそのまま | 32 bit の整数だけ。object も GC も無い。版は 3.14.4 に固定 | repo (子の agent が読んだ) |
| [pyCPU](https://pycpu.wordpress.com/) (2012) | 「very small subset of python」 | 小さい一部だけ | 記事 |
| Lua VM in Hardware (UFRGS / UNIPAMPA、2013) | Lua 5.1 の 38 命令のうち 11 | 小さい一部だけ | 要約 |
| SOAR (Berkeley、1980 年代) | Smalltalk 向けの RISC。タグの検査を並列に | 動的なオブジェクト指向の言語のための CPU という発想は 40 年前からある。Lisp マシンも同じ | 要約 |
| [Typed Architectures](https://ajou-aisa.github.io/data/asplos17_typed.pdf) (2017)、[Short-Circuit Dispatch](https://channoh.github.io/pubs/isca16_scd.pdf) (2016) | RISC-V に、型の検査や命令の分岐を助ける命令を足す | 「普通の CPU を少し直す」側の代表。比べる相手になる | 要約 |

## 新しいと言えない物

- **言語のバイトコードを直接実行する CPU**: Java、OCaml、Python にある
- **マイクロプログラムで VM の命令を書く**: JOP ほか、Java のプロセッサーの普通の形
- **処理系の中身を、その言語自身で書く**: JOP が命令 40 個を Java で、ZINC がライブラリーを OCaml で書いている。v2 は書いた範囲が広いという量の違い
- **参照の処理系と命令ごとに突き合わせる**: ZINC がしている
- 同じ Ruby の記述を、ソフトと回路の両方で動かすこと (HDLRuby の `sequencer`。2026-12-26 に試した。[研究の計画](fpga-research-plan.md))
- ソフトの関数をマイクロ命令へ移すこと (vertical migration、1980 年代から)

言うのは「**Ruby 界では**」まで (user と決めた、2026-12-25)。「mruby のバイトコードを直接実行する CPU」は見つからなかった。ただし大阪工業大学の物を確かめるまで、「初」と書かない。それに「この言語では初めて」だけでは、研究の問いとして弱い。

## 新しくできそうな所

1. **回路と言語の境目の引き方を、数で示す (本命)。** v2 は、同じ機能を firmware (mruby)、マイクロ命令、回路のどこにでも置け、どこに置いても同じ検査で意味が同じことを確かめられる。
   メソッドの探索、GC、文字列、算術などを 1 つずつ動かし、「1,000 LUT 当たり何 cycle 減るか」の表と、選び方の決まりを作る。ZINC は機能ごとの LUT を測ったが、cycle との引き換えの表は無い (読んだ範囲)。それに ZINC の言語は静的な型なので、動的な型と、実行中に変わるクラスの分は、こちらの問いになる
2. **処理系の全部を、host の PC にも普通の CPU にも頼らずに。** 動的な型、メソッドの探索、block、例外、Fiber、GC、クラスの定義を、公式の test が通る広さで回路と firmware だけで走らせる (mruby の test 1,967 件。除いたのは 12 件、理由は `fpga/v2/accept/scope.tsv`)。
   PyXL と fpga_python は一部だけ。**ZINC は PC 無しでも動く**ので、ここは ZINC に対する強みにならない
3. **上流の処理系の更新に追随し続ける。** PyXL と fpga_python は CPython の 1 つの版に結び付いている。v2 は、写し元の C の関数の名前を firmware の行に付けてあり、
   上流の差分から直す写しを機械で挙げ、検査を回し直す (`rake picoruby:diff`、`picoruby:update`)。実際に 1 度、版を上げた。「言語を回路にすると古びる」という弱点への答えになる。**同じ物は、調べた中に無かった**
4. **突き合わせの深さ。** 命令ごとの {pc, ci} に加えて、終わりの記憶の全部を比べる。ZINC の記憶の比べ方は書かれていなかった

1 を問い、3 を特徴、2 と 4 を土台にするのが一番強い、という見立て。

## 主張する前に要る物

| 物 | なぜ | 場所 |
|---|---|---|
| 板で動かし、LUT、BSRAM、Fmax、電力を測る | ZINC も JOP も板で動いている。今の v2 はシミュレーションと yosys の数だけ | Mac |
| **同じ FPGA の、普通のソフトコア (RISC-V) の上の PicoRuby と比べる** | これが無いと「回路にする意味」に答えられない。遅かった時も、境目の研究なら理由を示せる | シミュレーションは cloud、板は Mac |
| Typed Architectures の形 (普通の CPU に少し足す) との比べ | 少しの回路で近い速さが出るなら、専用の CPU の意味を問われる | 後 |
| 境目を動かす実験 (3〜5 個の機能) | 1 の中身 | cloud |
| 大阪工業大学の物、JOP の論文、ZINC の blog、CiNii と IEEE Xplore を読む | 「初」「無かった」の裏付け | 人の手伝いが要る所がある (大学の図書館の契約、著者への問い合わせ) |

## ZINC から学ぶこと

ZINC は、始めにライブラリーの関数まで回路にした。コアは 44,000 LUT、約 440 状態になり、板の 83% を使った。共有の演算器にまとめ直そうとしたが、測ると小さくならず (レジスタの共有で +348)、
「**ライブラリーのコードはコードであるべき**」と決めて OCaml の firmware に移した。小数の文字列、字句解析、整数の文字列を移して 37,273 LUT。v2 の「C の関数は firmware (mruby)、機械は回路」と、別々に同じ形へ着いている。
(ZINC の LUT は Artix-7 の 6 入力、v2 の 7,782 は 4 入力の見積もりで、持つ機能も違うので、数はそのまま比べられない)

| | OCaml (ZINC) | mruby (v2) | だから v2 では |
|---|---|---|---|
| 型 | コンパイルの時に決まる。足し算は検査なしで足せる | 実行の時に決まる。演算の再定義もできる | 型の検査を回路が演算と同時にする |
| 値 | 32 bit に 1 bit の印 | 印と 64 bit の値で 16 バイト | 記憶の幅と cache が効く |
| VM | stack と accumulator | レジスタ (stack の上の枠) | 命令は少ないが、枠の写し (MOVE) が多い |
| 呼び出し | 関数の値へ飛ぶ | {クラス, 名前} で探す | メソッドの cache が要る |
| object の中 | 番号で直接 | 名前で表を引く | 場所を覚える cache が要る |
| クラス、定数 | 実行中に変わらない | いつでも変えられる | 覚えた物を捨てる決まりが要る |
| 小数 | 回路 (FPU 約 1,800 LUT) | firmware (掛け算 1 回 約 390 命令) | ゲームで使うなら移す候補 |
