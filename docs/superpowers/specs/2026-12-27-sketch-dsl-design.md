# p5 のように描ける mruby の言語内 DSL (設計案、2026-12-27)

[p5.js](https://p5js.org/) と [p5.rb](https://p5rb.ongaeshi.me/) (CRuby の wasm + p5.js) の書き心地を、mruby で。同じスケッチが、ブラウザ、iPhone、Mac、Chromatic で動く。仮の名前は `sketch`。
**まだ作っていない。** 記法は、**p5.rb との互換を最大限に取り、その上に拡張を足す**と決めた (user、2026-12-27)。

## 芯: 普通の `each` が、そのまま GPU の一括描画になる

粒の噴水が速かったのは、`each` を「全員にこの仕事を」と受け取ったから。描くのも同じにする:

```ruby
canvas 720, 400

class Dot
  attr_reader :x, :y
  def initialize = (@x, @y, @vx, @vy = width / 2, height, rand(-3.0..3.0), rand(-9.0..-5.0))
  def step
    @vy += 0.1
    @x += @vx
    @y += @vy
  end
end

dots = Array.new(20_000) { Dot.new }

draw do
  background 28, 10, 22
  fill 255, 217, 102
  dots.each { |d| d.step }
  dots.each { |d| circle d.x, d.y, 4 }   # ← 2 万回の呼び出しでなく、1 回の一括描画になる
end
```

書く人は、instancing も shader も知らなくてよい。p5.js にも一括描画と、JS で shader を書く p5.strands はあるが ([2.x の更新](https://newreleases.io/project/github/processing/p5.js/release/v2.4.0))、専用の書き方に替える必要がある。ここは普通の `each` のまま、が売り。
同じ事は、群れにできない VM (公式の PicoRuby) でも同じ絵になる。遅いだけ。

## 形: 間に「絵の命令の列」を 1 枚はさむ

```mermaid
flowchart TD
  S["スケッチ (mruby ソースコード)<br/>canvas / draw / fill / circle"] --> V1["公式の VM"]
  S --> V2["生成した VM (群れ)"]
  V1 --> L[("絵の命令の列<br/>整数だけの、ただのバイト列")]
  V2 --> L
  L --> W["ブラウザ: WebGL2"]
  L --> M["iPhone、Mac: Metal"]
  L --> C["Chromatic: 160 × 144"]
  L --> T["検査: CPU で絵にして比べる"]
```

- **列が約束**: 図形の種類、位置、大きさ、色。1 個 16 バイトの固定の幅。描く順は列の順 (p5 と同じく、後から描いた物が上)
- VM の側は「列に足す」だけを知る。描く側は列だけを知る。**VM の切り替えも、置き場の追加も、互いに触らずにできる**
- 正しさ: 2 つの VM が同じ列を出すかを、バイトで比べられる。絵の見た目に頼らない
- 群れの `each` の中の `circle` は、列へ続けて書く計算になる。描く順が答えに出るので、番号の順に回す (今の「順に回す each」と同じ扱い。並べる事はしない)

## CPU 以外の計算機をどう使うか

| 計算機 | 使い道 | 書き方 | 見立て |
|---|---|---|---|
| GPU で描く | 図形を一括で。丸の縁も GPU が滑らかに | 何も書かない | **段 1 から。** WebGL2 と Metal で同じ列を読む |
| GPU で動かす | 順番が答えに出ない `each` (`d.step`) を、列のまま GPU へ | 何も書かない (個数を見て VM が選ぶ) | 段 3。GPU に 64 bit 小数は無いので、**32 bit では答えが CPU と変わる**。黙って変えない: `canvas 720, 400, precision: :fast` のように頼まれた時だけ。WebGL2 には計算専用の口が無く、transform feedback か、WebGPU にする |
| Accelerate (CPU の横並べと行列の部品) | 音の周波数 (`mic.spectrum`)、大きい配列 | 部品の中で使う | 段 4 |
| Neural Engine | **式の計算には使えない。** 入口は Core ML だけで、直に書く言語も口も無い ([Apple の forum](https://developer.apple.com/forums/thread/833036))。使えるのは出来上がった認識の model | 「感じる」側に置く: `camera.hands.each { \|h\| circle h.x, h.y, 40 }`、`mic.word` | 段 4。どの計算機を使うかは OS が選ぶので、「必ず Neural Engine」とは言えない |

だから役割は、**CPU = 筋書き、GPU = 描く・動かす、Neural Engine = 見る・聞く**。DSL に計算機の名前は出さない。

## p5 に足す、独自の物

1. **塊ごとの見た目**: `fill(:gold) { circle 10, 10, 5 }`。塊を出ると元に戻る。p5 の `push` / `pop` の閉じ忘れが無い
2. **出来事も Ruby の塊で**: `tap { |x, y| ... }`、`key(:a) { ... }`。Chromatic ではボタン
3. **画面の大きさに合わせた数**: `width`、`height`、`fit 160, 144` で、同じスケッチが小さい画面でも同じ構図になる
4. **測る道具が付いている**: `stats` で、1 コマの時間、群れになった `each`、ならなかった `each` とその理由を画面に出す

## p5.rb との互換 (user と決めた、2026-12-27)

**p5.rb のスケッチを、1 字も変えずに動かす事を目標にする。** 上の例の `canvas`、`draw do`、塊ごとの `fill` は拡張で、正は `createCanvas`、`def draw` の側。

[p5.rb の本体](https://github.com/ongaeshi/p5rb) (285 行) を読んで分かった事: p5.rb は図形の関数を 1 つも定義していない。`method_missing` で、呼ばれた名前をそのまま p5.js へ渡す。だから **p5.rb との互換 = p5.js の関数の名前と意味の互換**で、相手は大きい。段を切る:

| 層 | 中身 | いつ |
|---|---|---|
| 骨組み | `def setup`、`def draw`、`P5::init()`、`noLoop`、`loop`、`frameRate`、`frameCount`、`width`、`height`、`mouseX`、`mouseY`、`mousePressed` など | 段 1 |
| 図形と色 | `createCanvas background fill noFill stroke noStroke strokeWeight circle ellipse rect square line triangle quad point arc`、`text textSize`、`colorMode` | 段 1 |
| 動かす、数 | `push pop translate rotate scale`、`map constrain dist lerp random noise sin cos`、`PI`、`TWO_PI` など | 段 1 |
| 自由な形 | `beginShape vertex endShape bezier curve` | 段 2 |
| 無い物 | 画像、3D (`WEBGL`)、音、DOM | 呼ばれたら、**名前を言って止まる**。黙って飛ばさない |

- **検査**: p5.rb の README の例を 1 本目にし、同じスケッチを本物の p5.rb (CRuby の wasm + p5.js) と並べて、絵を比べる。動いた関数の一覧を表で出す。「互換」と言うのは、この表に載った分だけ
- **守れない所を先に書く**: (1) p5.rb の数は JS から戻ると全部小数 (`width` は `720.0`)。ここも合わせる。Chromatic だけは整数にするしかない。(2) 縁の滑らかさと `noise` の値は、1 画素、1 桁までは揃わない。(3) CRuby にあって mruby に無いメソッド、`require 'js'` から先の JS の呼び出しは対象外
- `method_missing` は遅いので、関数は普通のメソッドとして定義する。`each` の中の `circle` が群れになるのも、この形だから
- 拡張は p5 に無い名前か、p5 では塊を渡さない所だけに足す。p5 のスケッチの意味は変えない

## Core ML を Ruby から

出来上がった model を呼ぶのは、普通の gem で直に届く (C の関数 → Objective-C)。**VM の手間は問題にならない**: Ruby から C への 1 回の呼び出しは 1 µs 未満、Neural Engine の推論 1 回は ms の桁 (開発者の報告に 2.8 ms の例。[forum](https://developer.apple.com/forums/thread/850110))。重いのは別の所:

| 手間 | 大きさ | 避け方 |
|---|---|---|
| model の読み込みと準備 | 初めの 1 回だけ。小さい model でも 0.2〜0.4 秒という報告 ([TensorFlow](https://blog.tensorflow.org/2020/04/tensorflow-lite-core-ml-delegate-faster-inference-iphones-ipads.html)) | `setup` で済ませる |
| 1 個ずつ呼ぶ | 起こす手間が個数の分だけ | **群れごと 1 回で**。群れの列は、もう「個数 × 欄」の表の形をしている |
| 値の形の変換 | 列は 64 bit 小数、Neural Engine の中は 16 bit 小数 | 1 回の変換は要る。答えの精度も落ちるので、当たり判定などには使わない |
| 待つ | 数 ms で 1 コマの半分 | 待たずに次のコマで受け取る |

書き方の案。2 つ目が、群れとかみ合う独自の形:

```ruby
hands = model "HandPose"            # setup で 1 度
hands.see(camera) { |h| circle h.x, h.y, 40 }

brain = model "FishBrain"           # 入力 3 つ、出力 2 つの小さい model
brain.think fishes, from: [:x, :y, :hunger], to: [:vx, :vy]   # 全員の頭を 1 回で
```

小さい model と少ない個数では、CPU で計算した方が速い見込み。**どこから得になるかは測っていない。** どの計算機で走るかは OS が決める。ブラウザと Chromatic には無いので、そこでは名前を言って止まる。
model を「作る」(学習する) のは対象外。

## 段

| 段 | 作る物 | 終わりの線 | 場所 |
|---|---|---|---|
| 1 | 命令の列、上の互換の表の段 1、WebGL2 の描き手、VM を切り替える例のページ (p5.rb の README の例、噴水、総当たりの群れ) | 2 つの VM の列がバイトで同じ。スマホで、噴水 2 万個が毎秒 60 コマ | cloud |
| 2 | 同じ列を読む Metal の描き手 | 段 1 の 3 本が 16e と Mac で動く | Mac |
| 3 | `each` を GPU で動かす | 個数を変えて、CPU と入れ替わる線が言える。`precision: :fast` の時だけ | 両方。#104 の後 |
| 4 | Core ML を呼ぶ gem、カメラ、手、`think` | 手の動きに粒が付いて来る。`think` が CPU より得になる個数が言える | Mac |
| 5 | Chromatic | 図形を減らした版。絵の回路の形 ([設計案](2026-12-25-fpga-v2-graphics.md)) が決まってから | 両方 |

## 弱い所、先に確かめる事

- **ページの中で書き替えたスケッチは、群れにならない。** 群れの計算は build の時に作るため。例のページは「先に作った 3 本」だけ速い。書き替えも速くするには、wasm を実行時に作る (設計 B の本体。[ブラウザの調査](../../research/vm-targets/browser.md)) 必要がある
- 群れは今、整数と小数だけを扱う。色を名前で渡す `fill :gold` は `each` の外に置くか、先に数に直す
- Chromatic の mruby コアに小数の回路は無く、小数は firmware で計算する。粒の数は桁違いに少なくなる
- iOS の Safari は、点での描画や毎コマの `bufferSubData` が遅い、という古い報告がある ([WebKit 230749](https://bugs.webkit.org/show_bug.cgi?id=230749))。四角の instancing で描き、16e で早めに測る
- ライセンス: p5.js は LGPL 2.1 で、p5.rb にもその文書の写しが入っている。**コードも説明文も写さない。** 似せるのは書き方だけで、中身は自分で書く
