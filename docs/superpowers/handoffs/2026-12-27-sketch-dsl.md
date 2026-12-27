# 引き継ぎ: p5.rb 互換の描く DSL (2026-12-27)

**設計だけ済み。コードはまだ 1 行も無い。** 設計の正は [設計 doc](../specs/2026-12-27-sketch-dsl-design.md)、管理は issue #107。ここには、始める人が要る事だけを書く。

## 決まった事 (user と)

- 記法は p5.rb との互換を最大限に。「p5.rb のスケッチを 1 字も変えずに動かす」が目標で、拡張はその上に足す
- 置き場はブラウザ (WebGL)、iPhone と Mac (Metal)、Chromatic。例はブラウザで、公式の VM と生成した VM を切り替えられる形
- GPU や Neural Engine など、CPU 以外も使う

## まだ決めていない事

- 名前 (仮に `sketch`) と、gem の置き場
- GPU で動かす時の 32 bit 小数 (答えが変わる) を、どう頼ませるか。案は `precision: :fast`

## 始め方 (段 1、cloud でできる)

1. **一番先に確かめる: `each` の中の `circle` を群れにできるか。** 設計の芯がここに掛かっている。今の群れは、整数の番号で外の配列へ書く形 (`screen[d.cell] = d.color`) までで、「列の後ろへ足す」形はまだ無い。書き手は `tools/vmgen/msl/flock.rb` (`Lower`) と `tools/vmgen/flock_vm.rb`、検査は `tools/vmgen/flock_vm_check.rb`。できなければ、設計を直してから進む
2. 絵の命令の列の形 (1 個 16 バイト) を決め、2 つの VM が同じバイトを出す検査を作る
3. WebGL2 の描き手。四角の instancing で (点での描画は iOS Safari で遅いという古い報告がある)
4. p5.rb の README の例を動かし、本物の p5.rb と並べて絵を比べる

使える物:

| 物 | 場所 |
|---|---|
| 2 つの VM を 1 つのページで交互に走らせる形 | `tools/vmgen/web/versus.rb`、`versus.html` |
| 公式の VM を wasm にする build | `tools/vmgen/web/official_build.rb`、`official/` (使い方は `versus.rb` の頭) |
| 粒の噴水 | `tools/vmgen/web/dots.rb` |
| p5.rb の本体 (読むだけ。LGPL の文書の写しを含むので、写さない) | <https://raw.githubusercontent.com/ongaeshi/p5rb/master/docs/lib/p5.rb> |

## 分担と順番

- 段 1 は cloud。段 2 (Metal) と段 4 (Core ML、カメラ) は Mac と実機
- 段 3 (`each` を GPU で動かす) は #104 の数を見てから
- 段 5 (Chromatic) は、絵の回路の形が決まってから
- Core ML を 1 回呼ぶ手間は、[Mac への引き継ぎ](2026-12-27-vm-mac.md)の「余りがあれば」で測る
