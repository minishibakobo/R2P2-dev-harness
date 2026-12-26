---
name: r2p2-run
description: ワンチップ mruby (FPGA v2) の build・合成・検査を、runner の subagent に任せて回す手順。何を変えたら何を回すか、かかる時間、結果の行の読み方、揺れの見分け方。
  「検査を回して」「合成して」「LUT を測って」「accept」「core_accept」「sys」と言われた時、firmware・マイクロ命令・回路・参照を変えた後、1 分以上かかる command を走らせる前に使う。
---

# r2p2-run: 走らせるのは runner、読むのは main

build と検査は決定論で、走らせる間に考える事は無い。main の会話を長い出力と待ち時間で埋めない。

## 進め方

1. **1 分以上かかる command は、`runner` の subagent に渡す。** background で走らせ、main は次の仕事を続ける。`runner` が無い環境では Agent を `model: haiku` で起こし、`.claude/agents/runner.md` を読ませる
2. **出力は全部 log に残す。** `tools/common/run_log.sh <名前> <command>` が `tmp/work/runs/<時刻>-<名前>.log` に、commit、変更の有無、command、rc、秒と一緒に書く
3. **判断は main がする。** `runner` の返事で分かるのは、走ったかと結果の行まで。合否の意味、原因、次の手は、main が log を開いて決める。数を doc や PR に書く前にも、log の行を自分で見る
4. **渡すのは command そのもの。** 並べてよいか、順番も書く。目的だけ渡すと、`runner` が command を作ってしまう
5. **走っている間は、その検査が読む file を変えない。** 途中で中身が変わると、どの版の結果か分からなくなる。変えるなら写し (下の「比べる時」) で。doc は変えてよい
6. 待っている間も、log に `FAIL` や `rc 1` が出ていないかを見る。落ちていれば残りを待たず、止めて直す

## 何を変えたら、何を回すか

| 変えた物 | すぐ (数十秒〜2 分) | main へ入れる前 |
|---|---|---|
| firmware `fpga/firmware/` | 小さい再現を参照と host で | 検査一式 |
| 参照 `ref.rb`、`layout.rb`、`image.rb` | 同じ | 検査一式 |
| マイクロ命令 `fpga/v2/ucode/`、アセンブラと片付け (`ucode.rb`、`ushare.rb`) | `core_debug.rb run <小さい物>` が `same`、`core_test.rb -n /programs/` | 検査一式 |
| 注釈 `%a{place:microcode}` の付け外し、生成器 `ugen.rb` | `rake fpga:v2:ugen`、上に加えて `gc_test.rb` と `ref_native_test.rb` | 検査一式 |
| 回路 `fpga/rtl/rite_v2_*` | マイクロ命令と同じに、`fpga:synth[rite_v2_sys]` | 検査一式 |
| 検査の道具 | その検査を 1 本。わざと壊した物が落ちること | その検査の全部 |

検査一式は `sh tools/fpga/v2/checks.sh a` と `sh tools/fpga/v2/checks.sh b`。2 つは同時に回してよい (合わせて約 25 分)。

`gc_test.rb` を早く回すのは、GC の stress の間だけ通る道があるため。ふつうの負荷と `core_test` が全部通っても、そこは走っていない。
## command と時間 (4 CPU の cloud)

| command | 時間 | 良い時の行 |
|---|---|---|
| `bundle exec ruby tools/fpga/v2/core_test.rb` | 1〜2 分 | `0 failures, 0 errors` |
| `bundle exec ruby tools/fpga/v2/gc_test.rb` | 2 分 | 同じ |
| `bundle exec rake fpga:v2:accept` | 1 分 | `1967 same as host` |
| `bundle exec rake fpga:v2:gem_accept` | 3 分 | `same as host` の数が範囲と同じ |
| `bundle exec rake fpga:v2:sys` | 2〜3 分 | 7 本とも `ok` |
| `bundle exec rake "fpga:synth[rite_v2_sys]"` | 1 分 | `within budget` と LUT、BSRAM、depth |
| `bundle exec rake picoruby:check` | 10 分 | 種類ごとに `ok` |
| `bundle exec rake fpga:v2:core_accept` | 12〜19 分 | `172 of 172` |
| `AWFY=<dir> bundle exec rake fpga:v2:ledger_measure` | 1〜2 分 | 元帳の PL (負荷の一部は repo に無い) |
| `bundle exec ruby tools/fpga/v2/riscv/compare.rb` | 10 分 | 表 (cycle の比) |

- **並べない**: `picoruby:*` 同士、`fpga:picoruby` を含む rake 同士 (共有の `vendor/` に patch を当てて戻す)。CPU は 4 つなので、`core_accept` の間に重い物を足すと、両方遅くなる (結果は変わらない)
- `vendor/` に触らない物 (合成、`core_test`、測る script) は、1 回の Bash で `&` と `wait` を使って並べると早い
- `rake a > log | tail` のように 2 つへ流さない。log が正

## 読み方と、踏んだ罠

- **LUT は揺れる。** 論理をほとんど変えなくても、yosys の選び方で ±5% (約 500) 動く。増えた理由を語る前に、変更を 1 つずつ外した写しを並べて合成する。理由だと思った所が外れることがある
- `DIFF` は、まず時刻のずれか不具合かを分ける。`fpga:v2:sys` のボタンは、置き直した数が出る
- 急に良くなった時は、先に相手と測り方を疑う (例: 相手の build が `-Os`、例外で終わった run を測っていた)
- 落ちたら、まず走らせ方を疑う: `invalid byte sequence in US-ASCII` は `LANG` が無い (run_log.sh が付ける)。`verilator failed` と `Text file busy` は、シミュレーターを同時に作った衝突
- **直した所の見張りが本当に効いているかは、回路をわざと壊した写しで見る。** 試験が気づかなければ、試験の穴か、その見張りが余分かのどちらか
- `same` は、比べた命令の数まで見る。短すぎる run は何も言っていない

## 比べる時 (変更を外した写し)

```sh
d=tmp/work/wt_<名前>; mkdir -p $d && git archive HEAD | tar x -C $d
mkdir -p $d/build/fpga; for x in vendor .bundle build/picoruby-fpga build/fpga/tools; do ln -sfn $PWD/$x $d/$x; done
```

写しの中で外す所だけ変え、`cd $d && ../../../tools/common/run_log.sh synth-<名前> bundle exec rake "fpga:synth[rite_v2_sys]"`。
写しの中の rake は `vendor/` を共有するので、`picoruby:*` は走らせない。終わったら写しは消してよい (log は残る)。

## 渡し方の例

> /home/user/R2P2-dev-harness の今の HEAD で、次の 2 つを同時に走らせて、両方が終わるまで待って。
> - `sh tools/fpga/v2/checks.sh a`
> - `sh tools/fpga/v2/checks.sh b`
>
> 7 個の log それぞれの path、`# rc` の行、結果の行を返して。rc が 0 でない物は、失敗した行と前後 15 行も。
