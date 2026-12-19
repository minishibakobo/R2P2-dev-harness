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

まだ無い。公式 v18.14 の Gowin の実合成の報告 (Logic・Register・BSRAM・DSP・Fmax) が C0 の記録の対象。


## 未確認の事実

- Gowin のライセンスが MAC に紐づくか。`gwlicense.ini` の名前と書式
- Gowin の報告 (`impl/pnr/*.rpt.txt`、`*_tr_content.html`) の実際の形 (読み取りは推定で書いた)
- スイッチ off + USB 抜きで SRAM が消えて flash の公式に戻るか (USB を挿したままだと給電が続く見込み)
- ESP32 の backup が 460800 baud で化ける仕組み (115200 baud で回避した。spec §10)
- Gowin 1.9.12.04 で公式 v18.14 を合成した数が、README の 1.9.12.03 の build と同じか (1.9.12.03 は配布が終わった)
- カートリッジが無い時に `rake chromatic:fwversion` の `fpga` が届くか

## 次に人がする物理操作 (1 回にまとめる)

計画の「人に頼む物」の表のとおり。2026-12-19 に、detect、2 回の backup (出荷時と MR Updater で v4.6 にした後)、Gowin 1.9.12.04 の配布物と container への install、`.lic` の申請 (MAC `02-52-32-50-00-01`) まで済んだ。残りは: 届いた `.lic` を `tmp/gowin-license/` に置く → `chromatic:build:official` (Claude) → カートリッジを挿して `build:marked` を SRAM に載せ、`chromatic:fwversion` の `fpga` が 18.13 (Claude)、ゲームを目視 (人) → スイッチ off と USB 抜き (人) で `fpga` が 18.14 に戻る (Claude)。
