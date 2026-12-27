# 設計 G: iOS / Mac。GPU を「メソッドの置き場の 1 つ」にする mruby の処理系 (2026-12-26)

> subagent の調査と設計。まとめと決めた事は[設計](../../superpowers/specs/2026-12-26-vm-targets-design.md)。文中の `tmp/work/fable/` は作業の時の置き場で、repo には無い (G の試作だけ `tools/vmgen/msl/`)

印: [事実] 出典の URL か file と行。[測った] 今日この cloud の Linux (Xeon 2.3 GHz、4 vCPU) で走らせた数。[計算] もうある数からの算術。[推測] 根拠の弱い見込み。[記憶] 今日は確かめていない知識。
**iPhone でも Mac でも、まだ何も測っていない。Metal のコンパイラーにも 1 度も通していない。** 下の A18 の速さは全部 [推測]。

## 1. 結論

- **作る価値はある。ただし「GPU の VM」は作らない。** 作るのは、型の付いた純粋な関数 (`#:` の注釈) を **同じ木から CPU の C と Metal の言語の両方に出す変換器**と、メソッドごとに 通訳 / native / GPU を選ぶ**配役**。GPU は置き場の 1 つで、主役は CPU の VM のまま
- 変換器の試作は今日動いた: `bench_tick.rb` → Metal の言語 2,559 バイト。同じ文字列を C99 と C++17 としてコンパイルし、4 つの関数、11,265 本の並び (lane) で CRuby と突き合わせて、**違う答え 0** (64 bit をあふれる並びは「やり直し」の印を返す) [測った]
- **整数の計算で GPU が CPU (AOT と全コア) に勝つ幅は狭い見込み。** 式で書くと、1 回の呼び出しが 並び × 回数 ≥ 約 10^6 から、勝っても数倍 [推測]。GPU が確かに効く見込みがあるのは 2 つ: **(i) iPhone の上で打ったコード** (AOT が使えず、相手が通訳の 100 倍遅い所)、**(ii) 結果がそのまま画面に行く並んだ計算**
- 記憶の分け合いで本当に要るのは「写さない事」ではなく、**型を詰めた配列 (列) を共通のランタイムに持つ事**。写す値段は 1 要素 0.8〜2.4 ns で、10 万要素までは渡す固定の手間に隠れる [測った + 計算]
- GC、文字列、コンパイルを GPU でするのは作らない。mruby の大きさでは固定の手間が勝つ (5 章)

## 2. 誰が何に使うか

| 誰 | 何に | 今ある物で足りない理由 |
|---|---|---|
| iPhone 16e の上で Ruby を打つ人 (REPL、教材) | 打った数値の計算を、その場で速く | iPhone は実行時に CPU の機械語を作れない (brief)。Spinel の AOT は build の時だけ。残るのは通訳 (この機械で 286 ns / 回 [測った]) |
| mruby で app を書く人 (粒、音の前処理、画像、セル) | 同じ関数を大量の要素に | 上流の C の PicoRuby は 1 core の通訳。AOT は速いが 1 core。手書きの Metal (`picoruby-gpu_bench`) は Ruby と別に 2 度書く事になり、答えが合う保証は k 本が互いに同じかだけ (`PicoGPUBenchExports.swift` 67〜71 行目) |
| この研究 | 「同じ関数を、置き場だけ変えて、同じ答えで」を GPU まで延ばす | 置き場が 通訳、マイクロ命令、AOT の 3 つで、並べる置き場が無い |

足りているので作らない物: 1 本の普通の Ruby を速くする事 (AOT で足りる)、数値の配列の大きな計算 (Accelerate、MLX、Core ML の仕事)。

## 3. 先行例

今日読んだのは Apple の文書だけ。ほかは `docs/research/vm-placement-survey.md` の表 (検索の要約) と記憶で、**新しい検索はしていない**。

| 物 | 何をしたか | ここと違う所 | 深さ |
|---|---|---|---|
| Ikra (東工大) | Ruby の並列の節を CUDA に。物は列ごとの配列 | CRuby の拡張、NVIDIA。CPU と同じ答えの検査や、断った時の戻り先は不明 | 要約 |
| Aparapi | Java のバイトコードを OpenCL に。変えられなければ Java の thread pool に落ちる | 「断ったら CPU」の先例。64 bit、あふれの扱いは未確認 | 記憶 |
| Numba の `@cuda.jit`、Taichi (Metal の出口あり) | Python の型の付く部分を GPU に | 意味は「C の整数」に変わる (あふれは回る)。元の言語と同じ答え、を約束しない | 記憶 |
| TornadoVM (VEE 2019) | Java のバイトコードを OpenCL に。CPU、GPU、FPGA を実行中に選び直す | 配役の先例。平均 7.7 倍 | 要約 |
| FastR の GPU (VEE 2017) | R の通訳を部分評価して OpenCL を実行時に作る | 「実行時に届いたコードを GPU に」の先例 | 要約 |
| VectorVisor (ATC 2023) | wasm を OpenCL に変えて大量に並べる。system call は継続で CPU に返す | 「GPU の並びが CPU に仕事を返す」の先例 (5 章の (4)) | 要約 |
| GVM (OOPSLA 2019)、ProtonVM | バイトコードの通訳を GPU の thread ごとに | 候補 (b)。GC 無し、整数だけ | 要約 |
| mruby-gpu-narray | mruby から Vulkan を呼ぶ。配列は初めから GPU の記憶 | 呼ぶだけで変換しない。Raspberry Pi 5 では CPU に負けた記録 | 要約 |
| Maas 2012、FastCollect、「Trash Talk」(arXiv 2012.06281) | GC を GPU で。最後の物は内蔵 GPU でも得が無いと結論 | 否定の結果が先にある | 要約 |
| Pareas、Co-dfns | コンパイラーを GPU の上で | 得が出るのは MB の単位のソース | 要約 |
| ISPC、NEON | CPU の中で並びを横に | **GPU の本当の競争相手**。同じ木から出せる | 記憶 |
| `picoruby-gpu_bench` | `bench_tick.rb` を手で Metal に写し、実行時に source からコンパイル | 置き換える相手 | 本文 (`PicoGPUBenchExports.swift`) |

Apple の文書で今日確かめた事 [事実、本文]:

| 事 | 出典 |
|---|---|
| A18-series の GPU の family は **Apple9**、Metal 3 と 4 に対応。M3、M4 も Apple9 | [Metal Feature Set Tables](https://developer.apple.com/metal/Metal-Feature-Set-Tables.pdf) (2026-10-23 版) 1 ページ |
| Metal の言語に 64 bit の `long` / `unsigned long` がある。buffer に置けるのは Metal 2.3 から。`double` は無い | [Metal Shading Language Specification 4.1](https://developer.apple.com/metal/Metal-Shading-Language-Specification.pdf) 2.1 節、2.8 節の注 |
| 符号付きのあふれは未定義。符号無しは 2^n で回る。シフトの幅は下の log2(N) bit だけ見る。符号付きの右シフトは符号で埋める。割り算は 0 の方へ切り捨て、0 で割ると値は不定 (例外は無い) | 同 3.1 節 (演算子) |
| 計算用の kernel で再帰ができる (Metal 2.4 から)。関数へのポインターと表 (visible function table) がある (Metal 2.3 から、Apple6 以上) | 同 1 章、2.15 節、Feature Set Tables |
| 64 bit の atomic は Apple9 から (A18 は使える) | Feature Set Tables 4 ページ |
| 1 threadgroup の thread は 1024 まで。`setBytes` は 4 KB まで。buffer の引数は 31 本まで | 同 「GPU implementation limits」 |
| `makeBuffer(bytesNoCopy:)` は、**番地が page の境、長さも page の倍数、1 つの VM region の中**が条件 | [Apple](https://developer.apple.com/documentation/metal/mtldevice/makebuffer(bytesnocopy:length:options:deallocator:)) |
| storage mode `shared` は CPU と GPU が同じ記憶を見る。**どちらかが書いたら、もう片方が触る前に終わらせるのは app の責任** | [Apple](https://developer.apple.com/documentation/metal/mtlstoragemode/shared) |
| `maxBufferLength` は少なくとも 256 MB | [Apple](https://developer.apple.com/documentation/metal/mtldevice/maxbufferlength) |
| `makeLibrary(source:)` は同期で source をコンパイルする。iOS 8 から | [Apple](https://developer.apple.com/documentation/metal/mtldevice/makelibrary(source:options:)) |
| Metal 4 (iOS 26、macOS 26 から。Apple7 以上): 専用のコンパイルの文脈 (`MTL4Compiler`)、pipeline の保存 (pipeline dataset serialization)、command allocator、argument table。placement sparse buffer は Apple8 以上 | Feature Set Tables 4 ページ、[MTL4Compiler](https://developer.apple.com/documentation/metal/mtl4compiler)、[Understanding the Metal 4 core API](https://developer.apple.com/documentation/metal/understanding-the-metal-4-core-api) |
| `MTLBinaryArchive` (コンパイル済みの pipeline の入れ物) は iOS 14 から | [Apple](https://developer.apple.com/documentation/metal/mtlbinaryarchive) |
| 審査の指針 2.5.2: app は bundle の中で完結し、**機能を足したり変えたりするコードを download、install、実行してはいけない**。例外: 教育用の app は限られた場合に可で、その時ソースは user が全部見られて直せる事 | [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/) 2.5.2 |

確かめられなかった事: **A18 の core の数と記憶。** `www.apple.com` と `support.apple.com` はこの session から届かない (403)。[記憶] iPhone 16e の A18 は CPU 6 core (高性能 2 + 高効率 4)、GPU 4 core (iPhone 16 の A18 は 5 core)、記憶 8 GB、page は 16 KB。Mac の実機で `sysctl hw.perflevel0.physicalcpu hw.perflevel1.physicalcpu hw.memsize hw.pagesize` に当たる値を app から読んで確かめる (7 章)。

## 4. 設計

### 4.1 候補 (a)(b)(c) の答え

| 候補 | 決め | 理由 |
|---|---|---|
| (a) `#:` の付いた関数を Metal に変え、mruby から普通の関数として呼ぶ | **作る。本線** | 試作が動いた。CPU の native と同じ木から出るので、検査が 1 つで済む |
| (c) 端末の上で書いたコードを実行時に shader に | **(a) の次に作る。条件つき** | 変換器を mruby ソースコードで書けば (a) と同じ物が端末で走る (`PrismAST` が木を出す)。値打ちは「K = 1 でも通訳に勝つか」の 1 点で決まり、もうある `gpu_bench` で半日で測れる。審査は教育用の形 (ソースが見えて直せる) に限る |
| (b) 同じプログラムを大量に並べる VM (通訳を GPU に) | **製品としては作らない** | 足並みが揃うのは 1 割 (`vm-placement.md`)。物と GC を持つ並びは 1 本ごとに heap が要る。ただしマイクロ命令の手順の出口に Metal を足せば試せる形だけは残す (4.6) |

「GPU と一体」の意味をこう決める: **GPU 用の別の配列や別の言語を持たない。同じ heap、同じ関数のソース、同じ検査。違うのは、その関数が今回どこで走るかだけ。**

### 4.2 部品

```mermaid
flowchart TD
  src["app の .rb (mruby ソースコード)<br/>#: (Integer, Integer) -> Integer"] --> mrbc[mrbc → バイトコード]
  src --> front["生成器の前半 (ugen の前半を分ける)<br/>注釈、型、入れる前に読まないか、幅の区間"]
  front --> tree["小さい木<br/>式 3 種、条件 4 種、文 4 種"]
  tree --> c["C の本体 (C99 / C++17 / Metal に共通の部分だけ)"]
  tree --> ucode[マイクロ命令 (FPGA)]
  tree --> ref[参照の Ruby]
  tree -.後で.-> wgsl["WGSL (32 bit と示せた時だけ)"]
  c --> native["CPU の native<br/>build の時に clang"]
  c --> msl["Metal の kernel<br/>build の時 (metallib) か 実行時 (source)"]
  mrbc --> vm["CPU の VM (通訳)<br/>マイクロ命令の手順から生成"]
  vm --> cast{"配役<br/>メソッドの表: 通訳 / native / GPU"}
  cast --> native
  cast --> msl
  cast --> vm
  msl -- "trap の並び、検査の不一致" --> cast
  heap[("1 つの heap<br/>page の境に置いた 1 つの領域<br/>= 1 つの MTLBuffer")] --- vm
  heap --- native
  heap --- msl
```

- **生成器の前半** (共通): Prism の木 → 小さい木。`ugen.rb` の `scan` / `classify` / `Error` (行つき) / RuboCop への出口 (`problems`、64 行目) はこの役で、後半 (レジスタの割り当て、400 行目から) だけがマイクロ命令のための物。前半を分け、後半を増やす
- **C の本体**: C99、C++17、Metal の言語で同じ意味になる書き方だけを使う。だから **CPU の native と GPU の kernel は同じ文字列** (前置きも含めて)。違うのは kernel の外枠 約 10 行だけ
- **配役**: メソッドの表の 1 行に、バイトコード (必ずある)、native の入口 (build の時にあれば)、GPU の pipeline (初めて要る時に作る) の 3 つの欄。4.5 の式で選ぶ
- **glue**: `picoruby-gpu_bench` の Swift 109 行を、kernel ごとでなく 1 つの gem (device、queue、pipeline の表、buffer、dispatch) にする

### 4.3 変換の作り方 (試作で確かめた分)

試作: `tmp/work/fable/G/rb2msl.rb` (Ruby コード、453 行)。検査 `check.rb`、断る検査 `refuse.rb`。出た物 `out/bench_tick.metal`、記録 `out/check.log`。

**受ける範囲**: 整数の引数と結果、整数の局所変数と定数、`+ - * / % & | ^ << >>`、単項の `-`、比較、`&& || !`、`if / unless / elsif / while / until` (文と後置)、最後の式か最後の `return`。
**断る物** (行つきの Error。黙って別の意味にしない): Float、配列、文字列、メソッド呼び出し、ブロック、整数を条件に使う、入れる前に読む変数、64 bit を超える定数、途中の `return`、注釈と引数の数の食い違い。11 種とも断った [測った、`out/refuse.log`]。

**64 bit とあふれ**: mruby の整数は 64 bit で、あふれは RangeError か多倍長 (build による)。C と Metal は符号付きのあふれが未定義。そこで:
1. 値の幅を区間で追う (輪は止まるまで回し、8 周で止まらない端は開く。条件 `y > 32767` で絞る)
2. 64 bit に収まると示せた演算は、そのまま出す
3. 示せない演算は、符号無しで計算して戻し、あふれの検査を付ける。掛かった並びは **trap = 1** を返す
4. trap の並びは、**配役が CPU の VM でやり直す**。純粋な関数なので、初めからやり直してよい。VM が RangeError を上げるか多倍長にするかは VM の決め事で、変換器は知らなくてよい
5. 0 で割る、シフトの幅が 0〜63 の外、も同じく trap。余計な trap は遅くなるだけで、答えは違わない

`bench_tick` では、演算 21 個のうち検査が要ったのは **2 個** (`x - ema` と `ema + …`。区間は変数どうしの関係を見ないので `ema` が閉じない)。検査の値段は CPU で 2.74 → 2.80 ns / 回 (2%) [測った]。
32 bit と示せた変数は 10 個のうち 5 個 (`s y1 y2 sum x`)。示せなかったのは `seed n` (引数)、`i` (`n` まで数える)、`ema`、`y` [測った]。
- **読み**: Metal には `long` があるので 64 bit のまま出せる。**WGSL (設計 B) は、この区間だけでは `bench_tick` を 32 bit に落とせない。** 入口の番 (「`n` は 0〜2^31、外なら trap」を関数の頭に置く) か、注釈で幅を書くかが要る。入口の番は GPU でも効く (輪の数え役が 32 bit になる。手書きの `gpu_bench` は `int i` で、試作は `long`)

**突き合わせ** [測った]:

| 関数 | 並び | 同じ | trap | 違う |
|---|---|---|---|---|
| `tick` (`bench_tick.rb` そのまま) | 2,006 | 2,006 | 0 | 0 |
| `mix` (割り算、余り、動くシフト、`until`、`elsif`、`&& \|\| !`) | 6,003 | 3,230 | 2,773 | 0 |
| `lcg` (64 bit をあふれる掛け算) | 1,000 | 190 | 810 | 0 |
| `edge` (シフトの幅と 0 割りの端) | 2,256 | 40 | 2,216 | 0 |

- 2 通りにコンパイルした: (1) 本体だけを C99 として gcc (`-Wall -Werror`、未定義の動きの検査 `-fsanitize=undefined` つき)、(2) **Metal に渡す文字列の全部**を、`kernel` や `device` を空にする当て物 (`shim/metal_stdlib`、9 行) を付けて C++17 として (clang++ で文法、g++ で実行)。2 つの出力は全部の並びで同じ
- `mix` の小さい入力 3,000 本では trap は 9 本で、全部 CRuby も ZeroDivisionError だった (余計な trap は 0)
- **確かめていない事**: Metal のコンパイラーがこの文字列を通すか (`static inline`、`struct` の返し、`L` の付いた定数は仕様にあるが、通した事は無い)。Apple の GPU の 64 bit の掛け算と割り算が仕様どおりか。答えの正は CRuby で取った (あふれない範囲では host の PicoRuby と同じはずだが、比べていない)

**小数**: Metal に `double` が無く、mruby の Float は double。**v1 は整数と固定小数 (bench_tick は Q14) だけ。** Float を受けるなら型を別に書かせる (`Float32`)。足し引き掛け割りと sqrt は、fast-math を切れば CPU と同じ bit になる見込み [推測、未確認]。sin や exp は CPU の libm と GPU で合わないので、**同じ木から両方に出す自前の多項式**にする (基本の演算が合えば全体が合う)。合わなければ「許す誤差つきの突き合わせ」という別の約束になり、検査の価値が落ちる。

**検査の 3 段**:
1. build の時: 関数ごとに入力と答え (trap も) の表を host の PicoRuby で作り、C の本体で再生する (`check.rb` の形)
2. 端末で pipeline を作った直後: 同じ表を GPU で再生し、合わなければその関数の GPU の欄を消す (Metal のコンパイラーと driver は clang と別物なので)
3. 走っている間: N 回に 1 回、並びを 1 本 CPU でもやり直して比べる

**手書きの Metal (`gpu_bench`) を置き換えられるか**: 本体は置き換えられる見込み。生成物は手書きと同じ演算に、検査 2 個と 64 bit の数え役が足された物。Swift の側は kernel を知らない 1 つの gem になる。**ただし Metal で通して同じ答えを見るまで「置き換えた」とは書かない** (7 章の最初の実験)。

### 4.4 値の形、記憶、GC

**もう分かっている形** [事実]: v2 の記憶は 32 bit のバイト番地、値は 16 バイト `{tag u32, 0, 上位 32, 下位 32}`、語は big endian (`tools/fpga/v2/layout.rb` 4 行目、27〜29 行目)。枠は 64 バイト固定、配列は `{長さ, 容量, 中身の番地}` (同 36、180〜186 行目)。番地が heap の頭からの相対の数なので、**「番地でなく番号」はもう満たしている。**

**16 バイトの値のままでも GPU は読める** (Metal に `long` と struct がある)。渡しにくい理由は形ではなく 3 つ:
1. 配列の中身が heap の途中にあり、page の境に無い → **heap の全体を 1 つの buffer にして、番地 (相対) を渡す**。heap の領域は起動の時に `vm_allocate` で page の境に取る。estalloc はその中を配るだけなので変えない。配列ごとに page を揃える必要は無い
2. 1 要素に 16 バイトは、記憶の帯域を 2 倍使い、tag を毎回見る → **詰めた配列の型を共通のランタイムに足す** (`I64` / `I32` / `F32` の列。名前は未定)。中身は tag 無しで、kernel は `device long *` として読む。「物の配列」を GPU に渡したい時は、欄ごとに 1 本の列を user が持つ (列ごとの並べ方。Ikra と同じ)。物の iv の表を GPU にたどらせる事はしない
3. big endian → ARM も GPU も little endian。**語の向きを配置の引数にして、CPU / GPU 向けの像は little endian で作る**

**写すか、写さないか** [測った、`out/pack_bench.log`]: 16 バイトの値の配列を詰めた 64 bit の列に写す (全部 Integer かも見る) のは、25 万要素まで 0.75〜0.9 ns / 要素、100 万以上で 1.3〜2.4 ns。戻すのも同じ桁。
[計算] 渡す固定の手間を 200 µs とすると、**写す値段がそれを超えるのは約 10〜20 万要素から。** だから「写さない」は小さい配列では効かない。効くのは、(i) 100 万要素を超える時、(ii) 毎 frame 同じ列を渡し続ける時、(iii) 8 GB の中で 2 つ目の写しを持ちたくない時。**先に作るのは詰めた列。写さない buffer はその次。**

**GC と GPU の決まり**:
- mruby の GC は物を動かさない。だから番地は GPU が読む間も変わらない
- kernel は確保しない、参照を書かない (整数と小数だけ)。だから **write barrier も、GPU の側の GC も要らない**
- kernel に渡した列は、仕事が終わるまで GC の根に置く (仕事の表を根にする)。GC が見出しの色を書いても、kernel が読むのは中身だけなので当たらない (buffer は hazard tracking を切る)
- 同期の呼び出し (既定): CPU は終わるまで待つ。競い合いは起きない
- 非同期の呼び出し: 渡した列は終わるまで凍らせる (書けば FrozenError)。結果の列は終わるまで読めない
- 列の `resize` は中身の番地を変えるので、飛んでいる間は禁じる (凍結に含める)

**記憶の像**: 起動の後の像 (`board_image.rb`) はそのまま使う。iPhone では像を page の境の領域に読み込み (か `mmap` し)、それが heap = buffer になる。Metal 4 の placement sparse buffer (Apple8 以上) は「大きく予約して、育った分だけ page を当てる」に使える [推測。試していない]。

### 4.5 勝つ線 (式)

記号: `K` 並びの数、`n` 1 本の回数、`c_i` 通訳の 1 回、`c_a` AOT の 1 回 (1 core)、`P` 効く core の数、`c_g` GPU が 1 本だけを回す時の 1 回、`W` GPU が同時に回せる並びの幅、`F` 1 回渡す固定の手間 (encode、commit、起こす、待つ)、`S` shader を作る時間 (初回だけ)、`c_p` 写す 1 要素、`D` 要素の数。

```
T_通訳 = K · n · c_i
T_AOT  = K · n · c_a / min(P, K)
T_GPU  = F + D · c_p (写す時だけ) + n · c_g · max(1, K / W)      (初回は + S)
```

- **GPU が AOT と全コアに勝つ** (K ≥ W の時): `K · n > F / (c_a / P − c_g / W)`。まず `c_g / W < c_a / P` でなければ、いくら並べても勝てない
- K < W の時: `n · (K · c_a / P − c_g) > F`。つまり並びが `K > P · c_g / c_a` 本より少ないと、回数を増やしても勝てない
- **GPU が通訳に勝つ** (端末で打ったコード。AOT は無い): `n · (K · c_i − c_g · max(1, K / W)) > F`、初回は右辺が `F + S`。K = 1 なら `n > F / (c_i − c_g)`

数を入れる:

| 記号 | 値 | 区分 |
|---|---|---|
| `c_i` | 286 ns (host の PicoRuby、x86、-Os、debug hook つき。`out/interp_bench.log`)。`vm-placement.md` の -O3 の VM は粒 1 歩 65 ns | 測った (x86) |
| `c_a` | 2.80 ns (生成した C、-O2、1 thread)。4 process で全体 1.32 ns (4 vCPU で 2.1 倍) | 測った (x86) |
| `c_i / c_a` | 102 倍 | 計算 |
| A18 の `c_a`、`P` | 1〜2 ns、3〜4 (高性能 2 + 高効率 4 を高性能に直して) | 推測 |
| `c_g` | 10〜50 ns (GPU の 1 本は CPU より 1 桁遅い、64 bit は 32 bit の組で計算する) | 推測 |
| `c_g / W` (埋まった時の 1 本の 1 回) | 0.02〜0.2 ns | 推測 (幅が 1 桁ある) |
| `F` | 100〜500 µs。GPU が寝ていると ms | 推測 |
| `S` | 10〜100 ms。保存した pipeline があれば数 ms | 推測 |

[計算、推測の数から]:
- 通訳に対して、K = 1: `n > 300 µs / (200 − 30) ns` ≈ **2 千回** (通訳で 0.4 ms の仕事) から得。初回の `S = 50 ms` を入れると `n > 3 × 10^5`。**打ったコードが通訳で 50 ms より長く回るなら、shader に変える方が速い**、が見込み
- AOT と全コアに対して: `c_a / P` = 0.4 ns、`c_g / W` = 0.1 ns とすると `K · n > 300 µs / 0.3 ns` = **10^6**。得は最大で 4 倍。`c_g / W` が 0.2 ns なら 2 倍、0.4 ns を超えれば **負け**。NEON で CPU を横に並べれば、線はさらに奥へ動く
- 写す時は `D · c_p` が足される。D = 10^5 で 0.1〜0.2 ms、F と同じ桁

**AOT と複数のコアで足りる所**: 並びが数十本まで、1 回の呼び出しが 10^6 回より小さい、64 bit の掛け算や割り算が多い、分岐で並びがばらける、結果を CPU がすぐ使う、app が背景にいる (iOS は背景で GPU を使わせない [記憶])。
**GPU の線の向こう**: 並びが千本以上で 1 本が短い、32 bit か float32、結果が画面に行く (待たずに次の frame で使えば F は encode の分だけになる)、CPU を UI と音のために空けたい時。

### 4.6 CPU の VM と native との協調 (生成の元を 1 つに)

brief の骨組み 3 (VM は私たちの記述から生成) に合わせる:
- **CPU の通訳**は、マイクロ命令の手順 (`fpga/v2/ucode/*.rb`、約 2,200 語 [測った、`u` の行の数]) から C を出して作る。作りは設計 W・E の領分。G が頼むのは 3 つ: heap が page の境の 1 つの領域である事、little endian の像、メソッドの表に置き場の欄がある事
- **native と GPU**は、4.2 の小さい木から。firmware の `%a{place:microcode}` の関数 (34 個 [測った、grep]) も同じ前半を通るので、firmware の重い関数を CPU の native にする道も同じ生成器で開く
- **速さの見込み** [推測]: 手順をそのまま C にした通訳は、初めは上流の C の VM (-O3) より遅い (手順はレジスタの移し替えが細かい。命令ごとに 1 つの C の塊にまとめて、コンパイラーに畳ませるのが要る)。G の速さは通訳に頼らない (重い関数は通訳の外に出る) ので、ここで負けても G の結論は変わらない
- **(b) の試し方**: 手順の出口に Metal を足すと、通訳そのものが kernel になる (heap は `device uchar *`、並びごとに小さい heap)。作るのは (a) の後、実験として 1 度だけ

## 5. VM の形そのものを変える 4 つの案

置き換えでなく、今の形に足す物として見る。費用の µs は全部 [推測] (A18 で測っていない)。x86 で測った数は印を付けた。

### (1) heap を CPU と GPU の両方がじかに読む

| 項 | 中身 |
|---|---|
| 先行例 | mruby-gpu-narray (初めから GPU の記憶に置く)、Ikra (列ごと)。VM の heap の全体を GPU に見せた例は知らない [記憶。探していない] |
| 形 | 4.4 のとおり: heap = 1 つの buffer、番地は相対、詰めた列。v2 の配置がもうそうなっている |
| 起動と同期の費用 | buffer を作るのは起動の時に 1 度 (数十 µs〜ms)。呼ぶたびの費用は 0。同期は「終わるまで触らない」だけ |
| 何個から得か | 写す値段 0.8〜2.4 ns / 要素 [測った、x86] と F = 200 µs が並ぶのは **10〜20 万要素**。それより小さければ写しても同じ |
| 16e での最小の実験 | 64 MB の領域を `bytesNoCopy` で包み、中の 16 バイトの値の配列を番地で渡して合計を取る。(i) そのまま読む、(ii) 詰めた列を読む、(iii) 写してから読む、を N = 10^3〜10^7 で。答えが CPU と同じか |
| だめな条件 | malloc の pool が `bytesNoCopy` の条件 (page の境、1 つの region) を満たせない。N ≤ 10^5 でしか使われない。(i) が (ii) の 2 倍より遅い (なら 16 バイトの値は GPU に見せず、詰めた列だけにする) |
| 判定 | **作る (詰めた列が先、写さない buffer が次)** |

### (2) メソッドごとに 通訳 / 変換済み / GPU を割り振る配役

| 項 | 中身 |
|---|---|
| 先行例 | TornadoVM (実行中に選び直す)、Qilin (試し走りから割り振る。手の最良の 94%)、JVM の段階的なコンパイル [要約 / 記憶] |
| 形 | メソッドの表に 3 つの欄。選ぶのは 4.5 の式で、定数 (`F`、`c_a / P`、`c_g`、`W`) は初めての起動で測って保存する。`K` は呼ぶ時に分かる。`n` は分からないので、その関数の前の回の時間を覚えておく |
| 費用 | 選ぶのは比較 1〜2 回 (数 ns)。注釈の無いメソッドには何も足さない。GPU の欄を作るのは `S` (初回だけ、裏で) |
| 何個から得か | 4.5 の線そのまま |
| iPhone の非対称 | iPhone では「変換済み」は build の時にしか作れない。**端末で打った関数の選択肢は、通訳か GPU の 2 つだけ。** Mac は JIT の許しがあるので 3 つ目がある |
| 16e での最小の実験 | `bench_tick` を 3 通りで、K × n の格子を測る。初回の測りから予測した「入れ替わる K」が、実測の 2 倍以内か |
| だめな条件 | 熱や画面の描画で定数が動き、3 割を超える呼び出しで遅い方を選ぶ。GPU が勝つ窓が格子のどこにも無い |
| 判定 | **作る。GPU が無くても (通訳 / native の 2 択で) 要る部品** |

### (3) GC、文字列や配列の一括の処理、変換そのものを GPU で

| 仕事 | CPU の値段 | GPU の線 [計算] | 判定 |
|---|---|---|---|
| GC の印付け | 全体の GC が、生きた配列 1 万個で 158 µs、10 万個で 4.0 ms (16〜40 ns / 個) [測った、x86、`out/interp_bench.log`] | 印付けは深さの数だけ渡し直す。深さ 20、F = 200 µs なら固定で 4 ms = **CPU の 10 万個の分**。長い鎖 (深さ 10^5) では終わらない | **作らない**。否定の先例 (Trash Talk) とも合う |
| GC の掃除 | 枠を順に見るだけ。記憶の帯域で決まる | 同じ DRAM を読むので帯域は同じ。空きの鎖を作る所は順番の仕事 | **作らない** |
| 配列の一括 (`map` など) | — | (a) そのもの。詰めた列 + 型の付いたブロック | **(a) として作る** |
| 文字列 (数える、探す、置き換える) | NEON で毎秒 GB の桁 [記憶] | F = 200 µs の間に CPU は約 1 MB を読む。mruby の文字列が 1 MB を超える事はまれ | **作らない** |
| 命令の変換 (構文解析、コード生成) | mrbc は ms の桁、ソースは KB | Pareas が得をするのは MB の桁 [要約] | **作らない** |

- 先行例: Maas 2012、FastCollect、Trash Talk、Pareas、Co-dfns (全部 要約)
- 16e での最小の実験 (やめる根拠を数にする): 実際の app で `GC.start` の時間と物の数を測る。全体の GC が 2 ms より短ければ (物が 5〜10 万個より少なければ)、GPU に出す固定の手間の方が長い。**10 分で終わる**
- 判定がひっくり返る条件: mruby の heap が 100 万個を超え、鎖が浅く、GC が 1 回 50 ms を超える app が出た時

### (4) CPU と GPU が同じ枠や待ち行列を渡し合う

| 項 | 中身 |
|---|---|
| 先行例 | VectorVisor (GPU の並びが継続を保存して、system call を CPU に頼む) [要約]。Metal の `MTLSharedEvent` と完了の通知 [事実、Metal 4 の文書に名前がある] |
| 形 (CPU → GPU) | GPU の仕事を **task の 1 つ**として扱う。非同期で呼ぶと、今の task は I/O 待ちと同じ仕組み (`80_context.rb` の context の切り替え) で止まり、CPU はほかの task を回す。完了の通知が task を起こす |
| 形 (GPU → CPU) | trap の並びは「やり直しの行列」に番号を積む (64 bit の atomic が A18 で使える)。CPU が行列を引いて、通訳でやり直す。**純粋な関数なので、渡すのは引数だけ。枠の途中の状態は渡さない** |
| 作らない物 | 走っている途中の枠を GPU から CPU に引き継ぐ事 (局所変数と pc の対応が要る。バイトコードから kernel を作る形にしないと無理) |
| 費用 | 完了の通知で起きるまで 50〜200 µs。GPU が寝ていれば ms |
| 何個から得か | 仕事が 1 ms より長ければ、止めてほかの task を回す価値がある。100 µs より短ければ、ただ待つ方が速い |
| 16e での最小の実験 | 空の kernel を 1,000 回。commit から完了の通知までの時間の中央値と 99% の値を、画面が止まっている時と 60 fps で描いている時で |
| だめな条件 | 99% の値が 4 ms (1 frame の 1/4) を超える → 非同期は「結果は次の frame」の形に限る。中央値が 1 ms を超える → K = 1 の線 (4.5) が 5 倍奥に行き、(c) の値打ちが消える |
| 判定 | **trap の行列と、同期の呼び出しを作る。task としての非同期は、測ってから** |

## 6. mruby コア (FPGA) に還元できる物、共通の土台への要求

**還元できる物**:
1. **幅の区間** (試作の `Ranges`、約 130 行): `ugen.rb` は「整数は 64 bit で回り、桁あふれは見ない」(9 行目)。区間があれば、(i) あふれない事を示せた関数だけをマイクロ命令にする、(ii) 32 bit と示せた掛け算を短い手順にする、ができる
2. **詰めた列の型**: tag が無いので記憶が半分 (32 bit なら 1/4)。BSRAM が予算の GW5A-25 で一番効く。wasm の typed array、Watch の記憶にも同じ物が使える。**4 つの向き先で共通に得をするのはこれ**
3. **「trap → 元の置き場でやり直す」の約束**: マイクロ命令に変えられない時に Error で止まる今の形に、「走らせてから戻る」を足せる
4. **回路という置き場** [推測]: 小さい木は while / if / 整数だけなので、同じ木から Verilog の datapath も出せるはず。GPU の「並べる」に当たる物が、FPGA では「回路を並べる」

**共通の土台への要求**:
1. `ugen.rb` を前半 (注釈、型、入れる前に読まないか、関数の埋め込み、区間) と後半 (マイクロ命令、参照の Ruby、C、Metal、WGSL、wasm) に分ける。前半は Prism の Ruby の木に直に頼らない (端末では `PrismAST` が木を出すので)
2. 注釈は置き場の名前でなく性質を書く: 例 `%a{place:kernel}` =「純粋、型つき、どこに置いてもよい」。どこに置くかは向き先ごとの build と配役が決める。`place:microcode` は firmware の中の物として残す
3. 整数のあふれの決まりを 1 か所に書く: kernel の関数は 64 bit、あふれ・0 割り・幅の外のシフトは trap、trap は VM でやり直す。正は host の PicoRuby
4. 配置 (`layout.rb`) の引数に語の向きを足し、像の道具が little endian の像も出す。heap は page (16 KB) の境の 1 つの領域
5. 詰めた列の型を firmware のソースに 1 つ持つ (向き先ごとに作らない)
6. 検査に「kernel の表」を足す: 関数ごとの入力と答え (trap も)。host の PicoRuby が作り、全部の置き場が再生する。mruby の test 172 本はそのまま
7. メソッドの表に置き場の欄

**向き先ごとに違う物** (G だけが持つ): Metal の外枠 約 10 行、Swift の glue、配役の定数、buffer と GC の根の決まり、審査の形。

## 7. 予算と見込み

| 物 | 数 | 区分 |
|---|---|---|
| 変換器 | 453 行 (前半 約 300、C / Metal の出口 約 150) | 測った |
| 出る Metal | `bench_tick` で 2,559 バイト (前置き 1.2 KB は kernel の間で共通) | 測った |
| glue | Swift 約 200 行 + C 約 100 行 (今の `gpu_bench` は 109 + 61) | 推測 |
| app の大きさ | Metal は OS の物なので、足されるのは生成した文字列と glue だけ (数十 KB) | 推測 |
| 速さ (CPU、x86) | 通訳 286 ns、生成した C 2.80 ns、4 process 1.32 ns | 測った |
| 速さ (A18) | 4.5 の表 | 全部 推測 |
| 電力 | 分からない。GPU を起こすと、短い仕事でもしばらく寝ない。**同じ仕事の J を CPU と GPU で測るまで、電力で得とは書かない** | 未測定 |
| 記憶 | heap の buffer は写しを持たないので 0。pipeline 1 本あたりは未測定 | 推測 |

**Mac と iOS の違い**:

| | iPhone 16e | Mac (Apple silicon) |
|---|---|---|
| 実行時に CPU の機械語 | 作れない | 許しがあれば作れる。(c) の独自の値打ちは Mac では薄い |
| core | 6 (2 + 4) [記憶] | 8〜 。CPU が強い分、GPU の線は奥 |
| GPU の family | Apple9 [事実] | M3、M4 は Apple9、M1 は Apple7 [事実] |
| 背景での GPU | 使えない [記憶]。配役が CPU に落とす | 使える |
| 審査 | 2.5.2 (下) | App Store の外でも配れる |
| build の時の Metal のコンパイル | Mac の Xcode が要る (cloud の Linux では作れない) | 同じ |
| Intel の Mac、外付けの GPU | — | 記憶が分かれているので対象外 |

**審査** [事実は 2.5.2 の文だけ。通るかどうかは 未確認]:
- (a) build の時に app 自身の Ruby から作って bundle に入れた shader: 「bundle の中で完結」のまま。問題になる理由が見当たらない
- (c) user が打ったコードを shader に: 「コードの実行」に当たる。通すなら教育用の例外の形 (ソースが全部見えて直せる、ほかの目的に使わない)。**network から届いたコードで機能を変える使い方はしない。** shader を実行時に source から作る事そのものは、ゲームのエンジンが普通にしている [要約、survey 3.9]
- 開発用の build と TestFlight の外の実機では、審査は関係しない。研究は止まらない

**Metal 4 や最近の機能で効く物** (A18 は全部使える family。OS は iOS 26 以上):
- pipeline の保存 (Metal 4 の pipeline dataset、古い OS は `MTLBinaryArchive`): 2 回目からの `S` をほぼ消す。**(c) の線に一番効く**
- 専用のコンパイルの文脈 (`MTL4Compiler`): shader を裏で作る間、通訳で走り続けられる
- command allocator と argument table: `F` の encode の分を減らす [推測。どれだけかは未測定]
- 64 bit の atomic (Apple9): やり直しの行列
- placement sparse buffer: heap を育てる
- 使わない物: MTLTensor と機械学習の encoder (行列の仕事で、ここの仕事ではない)、ray tracing

## 8. 最小の試作

**cloud の Linux だけでできた物 (今日、済み)**: `tmp/work/fable/G/`
- `ruby check.rb` (約 2 秒): 変換、C99 と C++17 でコンパイル、4 関数 11,265 本を CRuby と突き合わせ → `ALL OK`
- `ruby refuse.rb`: 11 種を断る → `ALL REFUSED`
- `out/pack_bench`、`out/interp_bench.rb`: 写す値段、通訳と GC の値段

**cloud の Linux で次の 1 日**: 正を CRuby から host の PicoRuby に替える。入口の番を足して `n` と `i` を 32 bit に。前半を `ugen.rb` の前半に載せる。並びを thread で分けた C を出して `c_a / P` を測る。

**Mac が要る (半日)**: `out/bench_tick.metal` と `out/mix.metal` を `xcrun metal` に通す。小さい Swift で `out/*.in` の並びを流し、cloud で作った答えと比べる。`S`、`F`、`c_g`、`W` を測る。
**iPhone 16e が要る (半日)**: `PicoGPUBenchExports.swift` の `kernelSource` を生成物に替える。`parity: ALL OK` を見る。K ∈ {1, 64, 4096, 65536} × n ∈ {10^2, 10^4, 10^6} の表。5 章の (1)(3)(4) の実験。core と記憶の数を読む。

| | 通過の条件 | やめる条件 |
|---|---|---|
| 1. Metal が生成物を通す | 文字列を変えずに通る。直すとしても前置きの 5 行まで | 本体の書き方を Metal 用に分けないと通らない → 「同じ文字列」をやめ、出口を 2 つにする (検査の価値が落ちる) |
| 2. 答え | 全部の並びで、trap = 0 なら CPU と同じ | 64 bit の掛け算か割り算が合わない → GPU は 32 bit と示せた関数だけ |
| 3. 打ったコード (c) | K = 1、n = 10^5 で、GPU が通訳の **3 倍以上**。`S` が初回 100 ms 以下、保存があれば 5 ms 以下 | 1.5 倍より下 → (c) を作らない |
| 4. 並べた計算 (a) | K · n ≤ 10^8 のどこかで、GPU が AOT × 全コアの **2 倍以上**。その時 `F` ≤ 1 ms | 1.2 倍より下 → **整数の関数の GPU の置き場を作らない。** G は「native + 配役 + 詰めた列」になり、GPU は画面に行く float32 の仕事だけに残す |
| 5. 同期 | 完了までの中央値 300 µs 以下、99% が 2 ms 以下 | 99% が 4 ms を超える → 非同期は次の frame の形だけ |

## 9. 一番の危険と、強い反論

**一番の危険: GPU の置き場が要らない。** 整数の kernel は、AOT (通訳の 100 倍 [測った、x86]) と 6 core と NEON で足りてしまい、GPU が勝つ窓 (1 回に 10^6 回以上、勝っても数倍 [推測]) に入る mruby の app がほとんど無いかもしれない。窓に入る仕事 (粒、画像) は描画なので、書く人は初めから shader を書く。
- この反論が正しくても残る物: 変換器 (CPU の native の出口として)、区間と trap の約束、詰めた列、配役。**GPU の出口は外枠 約 10 行と glue なので、負けた時に捨てる物は小さい。** だから 8 章の 4. を早く測る
- 反論が一番弱い所: iPhone の上で打ったコード。相手が通訳なので線が 2 桁手前にある。ただしこれも K = 1 の `c_g` と `S` の実測しだいで、今は推測

**ほかの危険**:
1. **Metal に通していない。** 今日の「同じ答え」は gcc と clang の上の話。Metal のコンパイラー、Apple の GPU の 64 bit の割り算、fast-math の既定は別物
2. **純粋な関数しか受けない。** trap のやり直しは、副作用が無い事に頼る。配列に書く kernel を足すと「途中まで書いてから trap」が起き、結果の列を別に取って最後に入れ替える形が要る
3. **小数。** double が無い。Float32 を別の型にすると、「同じ Ruby のソースが同じ答え」が「型を選んだ時だけ」になる
4. **CRuby を正にした。** あふれた時の mruby の動き (RangeError か多倍長) は build で違う。trap はどちらでも正しいが、host の PicoRuby では確かめていない
5. **審査。** (c) は文面では例外の形に入るが、通した実績が無い
6. **heap の全体を GPU に見せる。** 生成した kernel しか走らせないが、番地の計算を間違えた kernel は heap のどこでも壊せる。kernel が書けるのは結果の列だけ、を生成器の側で守る (番地は列の頭 + 番号、番号は長さで切る)
