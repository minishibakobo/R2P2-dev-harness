# Handoff: 進行を Mac の session に戻す (2026-12-20)

進行を Claude Code Web の session から Mac (板) の session へ戻す。cloud の session は止まるので、v2 の持ち主の file (CLAUDE.md の「並行開発」の「file の持ち主」) も、Mac が引き継いでよい (同じ節の「引き継ぎ」)。

- main の先頭: c1b0522 (PR #39 まで)。この doc と段 2 の測定は PR (branch `claude/v2-gem-tests`) に入れた
- 決まり: CLAUDE.md の「並行開発」。装置の番地の正本は `tools/fpga/mmio.rb` で、docs/spec.md §10「Chromatic の装置の番地」の表と `tools/fpga/mmio_test.rb` で揃えている
- 計画: [Chromatic](../plans/2026-12-16-chromatic-rite.md)、[S7-9 regexp](../plans/2026-12-19-fpga-v2-s7-9-regexp.md)、[mruby 4.1 のカバー率](../plans/2026-12-19-fpga-v2-mruby41-coverage.md)

## cloud の session でしたこと (PR はどれも merge 済み)

| PR | 中身 |
|---|---|
| #34 | C3b 音を番地の bus の形で作った (回路と host)。番地の表の code の正本 `tools/fpga/mmio.rb`、`fpga/rtl/rite_mmio.sv`、`chromatic_rite_psg.sv`。ms は app の開始から数える。数は Chromatic の計画の記録の表 (2026-12-20 C3b 回路と host) |
| #36、#38 | S7-9 の残りの 1〜3。後戻りの上限の test を D116 で範囲外にし、走らせない (`NOT_RUN`)。全 gem の gem_accept は範囲内 633/633、`gem_same_min.txt` を 633 に。stress を全部通した |
| #32 | 4a63d08 の検査の記録 |
| #37 | Rakefile は UTF-8 の locale が無い時に `LC_ALL=C.UTF-8` にする。vm_table の関数の見つけ方を cloud の gcc の行番号の印に強くした。String#+@ / -@ / dedup |
| #35、#39 | GitHub Actions は手で回す時だけ (`workflow_dispatch`)。user が使いすぎを止めたため。CI を増やす変更は user に聞く |

## 次にやること

1. **C3b の板の段 (Mac にしかできない)。** Chromatic の計画の C3b の行の「板はまだ」の所: Gowin の合成、関所の表に LUT と BSRAM の数、SRAM に書く、音を聞いてボタンで音程が変わるかを見る。cloud の yosys の見積もりは gw5a LUT 6,751 / 8,000 で、予算に近い
2. **mruby の gem の test を accept に入れる (カバー率の計画の段 2)。** 測定は済み (計画の「段 2 の測定」の節、`fpga/v2/inventory/mruby_gem_tests.tsv`)。次の一手もそこに書いた。全量の測定は cloud の 4 core で約 97 分かかる。Mac で回すなら gem を絞る
3. **優先度の低い残り:** S7-9 の 4 の残り (gc_calls の「足りない」5 行、D172 を通る test)、S7-9 の 5 (起動の命令の数が減った理由)、C3b の音の出口を wrapper の sim で確かめる、C4 の表

## 守ること

- merge は user が許した (「merge できるところは順次やって」)。確かめてから merge する
- 下限 (`fpga/v2/accept/*_min.txt`) は上げるだけ
- 長い検査の数と所要時間は、計画の記録の表と commit message に残す

## 開いている PR

- `claude/v2-gem-tests` (この doc、段 2 の測定の結果と測る道具)
