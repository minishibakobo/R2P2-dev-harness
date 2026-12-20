# Handoff: 進行を Claude Code Web に一本化する (2026-12-20)

Mac (板) の session は user の離席の間止まる。その間は Claude Code Web の 1 つの session が v2 と Chromatic の両方を進める (CLAUDE.md の「並行開発」の「引き継ぎ」)。

- main の先頭: 2941a05 (PR #29 と PR #31 を merge した所)
- 決まり: CLAUDE.md の「並行開発」、装置の番地は docs/spec.md §10「Chromatic の装置の番地」
- 計画: [Chromatic](../plans/2026-12-16-chromatic-rite.md)、[S7-9 regexp](../plans/2026-12-19-fpga-v2-s7-9-regexp.md)
- 環境: 環境「R2P2-dev-harness」は setup script で Ruby (`.ruby-version`、YJIT 付き) と FPGA の simulator (`rake fpga:setup`) を入れる。`rake fpga:doctor` で確かめる

## 次にやること (順に)

1. **C3b 音を番地の bus の形で作る。** Chromatic の計画の C3b の行の通り。branch は main から `claude/chromatic-c3b`。
   - 参照: branch `claude/chromatic-c3b-wip` (止めた subagent の書きかけ、review も検査もしていない、装置ごとの port の形)。`posix-board-psg.patch`、`tools/chromatic/psg_ref.c`、音源の SV は使える所だけ使い、残りは作り直す。merge しない
   - 番地の表の code の正本を Ruby の 1 file に置き、SV の package と `tools/fpga/v2/layout.rb` の `MMIO_*` をそこから取る (約束の変更なので PR の文面に書く)
   - 確かめ: `rake fpga:rite:check`、`rake test:chromatic`、`rake fpga:tb`、`rake fpga:synth[rite_core]` (gw5a の予算)、`rake test`、`rake test:fpga`
   - main への draft PR にする。板の段 (Gowin の合成、SRAM に書く、音を聞く) は Mac に残し、PR に「板ではまだ」と書く
2. **S7-9 の残り。** S7-9 の計画の「状態」の節の「残り」の 1 (後戻りの上限の test を範囲外にする、案 (a)) と 3 (`rake fpga:v2:stress` の全部)。branch は main から `claude/v2-s79-rest`、main への draft PR

## 守ること

- merge しない。PR は draft で出し、merge は user が決める
- Gowin、`.lic`、`rake chromatic:build:*` と `chromatic:flash:*` は Mac の物。cloud では回さない
- 長い検査の数と所要時間は、計画の記録の表と commit message に残す
- 下限 (`fpga/v2/accept/*_min.txt`) は上げるだけ

## 開いている PR

- PR #32 (draft、cloud の 4a63d08 の検査の記録と `gem_same_min.txt` を 632 に): user の判断を待つ

## user に残す物理操作

- 板は C3 の像 (版 18.12) を SRAM に載せたまま。公式 (18.14) に戻すのはスイッチ off と USB 抜き
