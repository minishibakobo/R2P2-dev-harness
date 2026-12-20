# Handoff: rite_core を ModRetro Chromatic に載せる、反復 C0 (2026-12-16)

ブランチ `claude/determined-maxwell-v90vel` (PR #24 の先頭 f67b13f + main から切った)。draft PR にこの要約を載せる。
計画: [plans/2026-12-16-chromatic-rite.md](../plans/2026-12-16-chromatic-rite.md)。回し方: skill `r2p2-chromatic`。事実: docs/spec.md §10 の「ModRetro Chromatic」。

## やったこと (cloud の session、Linux x86_64。板も Gowin も無い)

| 物 | 状態 |
|---|---|
| 上流の照合 | 渡された事実と違った所を計画の「調査の照合」に書いた (mcu は tag v4.6 = app 0.13.8、version は 484 行目、picoruby の mruby は 4.1.0 でなく mruby master の先頭、4.1.0 → 4.1.1 は 91 file、暗号化 IP は 6 本、USB 給電中は FPGA に給電が続く、CDC を開くと ESP32 が reset) |
| 計画 | C0 の表、不変条件、Gowin の回し方、ライセンスの順、人に頼む物。subagent の敵対的なレビュー 1 回 (blocker 4 件を直した) |
| `rake chromatic:*` | setup / doctor / image / detect / build:official / build:marked / report / flash:sram / backup。Linux と Mac で同じ rake。Gowin はホスト・container (Apple container / docker / podman)・ssh の 3 通り |
| `rake test:chromatic` | 32 件 green。argv (SRAM のみ、flash の flag を拒む)、openFPGALoader の出力 (v1.2.0 の実物の形)、ポート選び (ioreg / sysfs)、container の argv、不変条件 (vendor の公式の木で通ることも見る)、報告の読み取り (形は推定) |
| `rake chromatic:setup` / `doctor` | cloud で通った (vendor に 3 つを sha で取得) |
| openFPGALoader | upstream v1.2.0 を Linux で build し、`gwu2x` と GW5A-25 (`0x1281b`) を持つのを確かめた |
| C0-m mruby 4.1 | picoruby を 222e523 に固定。コーパスと ROM の mrbc は host と同じ compiler2 (user の決定)。clock の patch を作り直し、走るコードにも時間を与えるようにした (tasks.rb の oracle が止まらなかった)。firmware を picoruby master の C に追いつかせた (D110〜D113 が残り)。`test:fpga` と accept の結果は計画の記録 |
| L0 Lean | `fpga/lean`。64bit の整数の意味を `sorry` 無しで証明、ベクトル 4500 本。`rake fpga:lean:check` green |
| PR #24 の firmware-patches | `gpio-pin-num-mrb-int.patch` は picoruby master が同じ直しを入れたので消した |

## 関所の数

公式 v18.14 の Gowin 1.9.12.04 の実合成の報告 (Logic・Register・BSRAM・DSP・Fmax) は spec §10。rite_core を入れた C1 の数と予算は計画の記録と「資源の予算」。


## 未確認の事実

- ESP32 の backup が 460800 baud で化ける仕組み (115200 baud で回避した。spec §10)
- Gowin 1.9.12.04 で公式 v18.14 を合成した数が、README の 1.9.12.03 の build と同じか (1.9.12.03 は配布が終わった)
- カートリッジが無い時に `rake chromatic:fwversion` の `fpga` が届くか

## 次に人がする物理操作 (1 回にまとめる)

C0 は 2026-12-19 に Mac の実機で済んだ (detect、2 回の backup、Gowin 1.9.12.04 と `.lic`、公式 v18.14 の実合成、18.13 の SRAM の往復。spec §10)。C1 (RGB LED の Lチカ) は 2026-12-20 に Mac の実機で済んだ (18.12 を SRAM に載せ、底面の緑の LED の 500 ms ごとの点滅を user の目視とカメラの連続撮影で確かめ、スイッチ off と USB 抜きで 18.14 に戻った。spec §10)。C2 (ボタン) は 2026-12-20 に Mac の実機で済んだ (18.12 を SRAM に載せ、A を押す間だけ底面の LED が緑に点くのを user が目視。spec §10)。C3 (文字の画面) は 2026-12-20 に Mac の実機で済んだ (`LCD.put` の 20×9 の文字が LCD に出て、A と START で表示が変わった。spec §10)。次は C3b (音、picoruby-psg の `PSG::Driver#send_reg`)。板の前は host との突き合わせ、音源の testbench、Gowin の合成まで Claude が進め、板では本体の USB-C を Mac に挿して電源を入れる → Claude が `chromatic:flash:sram` で載せる → 音を聞き、ボタンで音程が変わるかを答える → スイッチ off と USB 抜きで 18.14 に戻す。目視の program は既定で何かを出し、入力で変える (全部消えた状態を正常にしない)。rite_core の予算は計画の「資源の予算」(Logic 12,114、BSRAM 35 ほか)。
