---
name: r2p2-chromatic
description: >-
  R2P2-dev-harnessで、ModRetro Chromatic (Gowin GW5A-25) にrite_coreを載せる作業の回し方。Chromaticを検出する、
  公式のchromatic_fpgaをGowinで合成する、SRAMに書く、ESP32のflashを吸い出す、公式に戻す、Gowinのライセンスや
  containerを用意するとき、「Chromatic」「ModRetro」「GW5A」「GWU2X」「Gowin」「gw_sh」「MR Updater」と言われたときに使う。
---

# r2p2-chromatic: ModRetro Chromatic に載せる

計画は `docs/superpowers/plans/2026-12-16-chromatic-rite.md`、事実は docs/spec.md §10 の「ModRetro Chromatic」。ここは回し方だけ。

- 実機で動いたとは、SRAM に載せてメニューや LED を目視するまで書かない。合成の exit 0 は中間の証拠
- **書くのは SRAM だけ。** 外部 flash (`-f` / `--write-flash`) と ESP32 の書き換えは、人の承認を得てから一度ずつ手で打つ。rake にはそのタスクが無い
- **JTAG を GPIO に転用しない、充電と電源の論理と `ESP32_EN` を残す、自作の build の版は公式より小さく。** gw_sh の前に `tools/chromatic/invariants.rb` が検査して止める
- 自作の top を電池パック (Power Core) で動かさない。単3電池か USB 給電
- コマンドは harness root で打つ。Linux でも Mac でも同じ rake

## 1. 状態を見る (毎回最初に)

```sh
rake chromatic:setup     # vendor/ に chromatic_fpga v18.14、chromatic_mcu v4.6、mruby-porting-kit を sha で取る (commit しない)
rake chromatic:doctor    # openFPGALoader と gwu2x、gw_sh、container、ライセンス、esptool、udev / binfmt、vendor の版
rake test:chromatic      # 道具の test (板も Gowin も要らない)
```

openFPGALoader は gwu2x 入りが要る (`openFPGALoader --list-cables` に `gwu2x 0x33aa:0120`)。upstream v1.2.0 は既定で入る。Ubuntu の apt の 0.12.0 は入っていない。Mac に入れるのは人の許可を取ってから。

## 2. Gowin (合成)

正は Linux x86_64 版 Gowin 1.9.12.03。

| 機械 | 回し方 |
|---|---|
| Linux x86_64 | Gowin を入れて `GOWIN_SH=<.../IDE/bin/gw_sh>` か PATH に |
| Mac (Apple Silicon) | `rake chromatic:image` → 配布物を `tmp/gowin-installer/` に置いて `tools/chromatic/container/install.sh tmp/gowin-installer` → `PATH="$PWD/tools/chromatic/container:$PATH" rake chromatic:build:official` (Apple container + Rosetta) |
| Linux arm64 | Mac と同じ形を docker / podman で (`CHROMATIC_CONTAINER=podman`)。binfmt の qemu-x86_64 が要る |
| MAC 固定が要るのに container で固定できない | QEMU の Linux VM (`-nic user,mac=...`) に Gowin を入れ、`GOWIN_HOST=<ssh 先>` |

ライセンス: `GOWIN_LICENSE=<.lic>` (dir を読み取り専用で載せる) か `GOWIN_LICENSE_SERVER=<port>@<host>`。MAC は `GOWIN_MAC=02:...`。
**申請の前に固定する MAC を決め、container で固定できるかを確かめてから、人にその MAC で申請してもらう。**

```sh
rake chromatic:build:official      # 公式 v18.14。報告 (Logic / Register / BSRAM / DSP / Fmax) と、tmp/chromatic-recovery/ に .fs .bin と sha256
rake chromatic:build:marked        # 版だけ 18.13 にした公式 (SRAM に載ったかをメニューの版で見分ける)
rake chromatic:report              # 報告だけもう一度
```

報告の読み取り (`tools/chromatic/gowin.rb`) は実物を見ずに書いた。最初の合成の後に `impl/pnr/` の実物に合わせて直す。

## 3. 板

```sh
rake chromatic:detect              # GWU2X で idcode 0x1281b (GW5A-25)。駄目なら openFPGALoader の gwu2x を先に疑う
rake chromatic:backup              # ESP32 の flash を flash_id で容量を見てから 2 回吸い出し tmp/chromatic-backup/ (機体固有、commit しない)
rake chromatic:flash:sram          # 最後の build の .fs を SRAM へ (--write-sram)
```

- CDC のポートは製品名 `Chromatic*` (Mac は ioreg) と VID `374e` (Linux は sysfs) で選ぶ。`CHROMATIC_PORT` で上書き
- **ポートを開くと ESP32 が reset する** (FPGA が `ESP32_EN <= ~RTS`)。backup の後にメニューが戻るかを見る
- Linux は GWU2X (33aa:0120) と CDC (374e) の udev の rule が要る (chromatic_mcu の README)

## 4. 公式に戻す

1. SRAM に書いたものは電源で消える。**スイッチ off に加えて USB も抜く** (USB がつながっていると充電のため FPGA に給電が続く)。入れ直して、メニューの FPGA の版が公式 (18.14) か見る
2. 自作の build は版が公式より小さいので、MR Updater が更新を勧めて戻せる。Codex Edition のファームは公開ソースより新しいことがあるので、公式に戻すときは MR Updater を正にする
3. JTAG: GWU2X は自作の回路が壊れても残る。外部 flash に `tmp/chromatic-recovery/` の公式の `.fs` を書くのは人の承認を得てから一度だけ
4. 戻す順は FPGA が先、ESP32 が後 (ESP32 は FPGA の CDC 経由で書く)

## 5. 人に頼むこと

| 頼むこと | 理由 |
|---|---|
| Mac に openFPGALoader / esptool を入れる許可 | Mac をクリーンに保つ |
| USB の抜き差し、電源スイッチ | 物理操作。SRAM を消すのも抜き差し |
| MR Updater の操作 | 公式の Mac 版の GUI |
| Gowin の配布物とライセンスの取得 | ログインが要る |
| メニューの版、ゲーム、LED の目視 | 板の外から観測する手段が無い |
| 外部 flash と ESP32 の書き込みの承認 | 戻す道を壊し得る |

頼むことは 1 回の返答にまとめる。

## 6. 片付けと報告

`git status` で `vendor/`、`build/`、`tmp/` (backup、recovery、installer) が commit 対象に入っていないことを見る。`.fs` / `.bin` は commit も配布もしない (暗号化 IP を含む)。
合成の成功、SRAM への書き込み、目視は別の事実として書く。
