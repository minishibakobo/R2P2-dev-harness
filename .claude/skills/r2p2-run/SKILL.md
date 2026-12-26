---
name: r2p2-run
description: ワンチップ mruby (FPGA v2) の build・合成・検査を、Haiku の subagent に任せて回す手順。何を変えたら何を回すか、かかる時間、結果の行の読み方、揺れの見分け方。
  「検査を回して」「合成して」「LUT を測って」「accept」「core_accept」「sys」と言われた時、firmware・マイクロ命令・回路・参照を変えた後、1 分以上かかる command を走らせる前に使う。
---

# r2p2-run: 走らせるのは Haiku、読むのは main

build と検査は決定論で、走らせる間に考える事は無い。main の会話を長い出力と待ち時間で埋めない。

## 規律

1. **1 分以上かかる command は、`runner` の subagent (Haiku) に渡す。** 無ければ Agent を `model: haiku` で起こし、`.claude/agents/runner.md` を読ませる。background で走らせ、main は次の仕事を続ける
2. **出力は全部 log に残す。** `tools/common/run_log.sh <名前> <command>` が `tmp/work/runs/<時刻>-<名前>.log` に書く (commit、変更の有無、command、rc、秒も)。後で読み返せる物だけを根拠にする
3. **判断は main がする。** Haiku の返事は「走ったか、結果の行は何か」まで。合否の意味、原因、次に何を変えるかは、main が log を開いて決める。数を doc や PR に書く前に、log の行を自分で見る
4. **渡す物は command そのもの。** 目的だけ渡して command を考えさせない。並べてよいか、順番も書く
5. 走っている間は、その検査が読む file を変えない。変えるなら写し (下の「比べる時」) で走らせる

## 何を変えたら、何を回すか

| 変えた物 | すぐ (main が直に、数十秒) | 採る前 (runner) | main へ入れる前 (runner) |
|---|---|---|---|
| firmware `fpga/firmware/` | 小さい再現を参照と host で | `fpga:v2:accept`、`fpga:v2:gem_accept` | `picoruby:check`、`fpga:v2:core_accept` |
| 参照 `ref.rb`、`layout.rb`、`image.rb` | 同じ | 上に `core_test.rb` | 同じ |
| マイクロ命令 `fpga/v2/ucode/` | `core_debug.rb run <小さい物>` が `same` | `core_test.rb`、`fpga:v2:sys` | `fpga:v2:core_accept` |
| 回路 `fpga/rtl/rite_v2_*` | 同じ | 上に `fpga:synth[rite_v2_sys]` | `fpga:v2:core_accept` |
| 検査の道具 | その検査を 1 本 | わざと壊した物が落ちること | その検査の全部 |

## command と時間 (4 CPU の cloud)

| command | 時間 | 良い時の行 |
|---|---|---|
| `bundle exec ruby tools/fpga/v2/core_test.rb` | 1〜2 分 | `0 failures, 0 errors` |
| `bundle exec rake fpga:v2:accept` | 2 分 | `1967 same as host` |
| `bundle exec rake fpga:v2:gem_accept` | 4 分 | `same as host` の数が範囲と同じ |
| `bundle exec rake fpga:v2:sys` | 3〜5 分 | 7 本とも `ok` |
| `bundle exec rake "fpga:synth[rite_v2_sys]"` | 1〜2 分 | `within budget` と LUT、BSRAM、depth |
| `bundle exec rake picoruby:check` | 15〜30 分 | 種類ごとに `ok` |
| `bundle exec rake fpga:v2:core_accept` | 25 分〜1 時間半 (ほかに走っている物が無ければ短い) | `172 of 172` |
| `bundle exec ruby tools/fpga/v2/riscv/compare.rb` | 約 10 分 | 表 (cycle の比) |

- **並べない**: `picoruby:*` 同士、`fpga:picoruby` を含む rake 同士 (共有の `vendor/` に patch を当てて戻す)。CPU は 4 つなので、`core_accept` の間に重い物を足すと、両方遅くなる (結果は変わらない)
- `rake a > log | tail` のように 2 つへ流さない。log が正

## 読み方と、踏んだ罠

- **LUT は揺れる。** 論理をほとんど変えなくても、yosys の選び方で ±5% (約 500) 動く。増えた理由を語る前に、変更を 1 つずつ外した写しで測る (2026-12-26: 9 bit の控えを足しただけで +530。マイクロ命令の読み元だと思ったのは外れで、控えを持たない形にしたら 0 に戻った)
- `DIFF` は、まず時刻のずれか不具合かを分ける。`fpga:v2:sys` のボタンは、置き直した数が出る
- 急に良くなった時は、先に相手と測り方を疑う (例: 相手の build が `-Os`、例外で終わった run を測っていた)
- 落ちたら、まず走らせ方を疑う: `invalid byte sequence in US-ASCII` は `LANG` が無い (run_log.sh が付ける)。`verilator failed` と `Text file busy` は、シミュレーターを同時に作った衝突
- `same` は、比べた命令の数まで見る。短すぎる run は何も言っていない

## 比べる時 (変更を外した写し)

```sh
d=tmp/work/wt_<名前>; mkdir -p $d && git archive HEAD | tar x -C $d
mkdir -p $d/build/fpga; for x in vendor .bundle build/picoruby-fpga build/fpga/tools; do ln -sfn $PWD/$x $d/$x; done
```

写しの中で外す所だけ変え、`cd $d && ../../../tools/common/run_log.sh synth-<名前> bundle exec rake "fpga:synth[rite_v2_sys]"`。
写しの中の rake は `vendor/` を共有するので、`picoruby:*` は走らせない。終わったら写しは消してよい (log は残る)。

## 渡し方の例

> `.claude/agents/runner.md` に従って、次を順に走らせて。並べない。
> 1. `tools/common/run_log.sh core_test bundle exec ruby tools/fpga/v2/core_test.rb`
> 2. `tools/common/run_log.sh sys bundle exec rake fpga:v2:sys`
