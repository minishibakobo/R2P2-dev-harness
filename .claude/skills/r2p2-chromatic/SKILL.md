---
name: r2p2-chromatic
description: >-
  R2P2-dev-harnessで、ModRetro Chromatic (Gowin GW5A-25) に自作のコア (rite_core、v2) を載せる作業の回し方。Chromaticを検出する、
  公式のchromatic_fpgaをGowinで合成する、SRAMに書く、ESP32のflashを吸い出す、公式に戻す、Gowinのライセンスや
  containerを用意するとき、Gowinの配布物やライセンスの申請をClaude in Chromeで進めるとき、「Chromatic」「ModRetro」「GW5A」「GWU2X」「Gowin」「gw_sh」「MR Updater」と言われたときに使う。
---

# r2p2-chromatic: ModRetro Chromatic に載せる

v2 を載せる順番は [引き継ぎ](../../../docs/superpowers/handoffs/2026-12-25-v2-first-game.md) (最初は `rake fpga:v2:gowin` でコアだけの大きさと Fmax を測る。板には書かない)。
rite_core の計画と資源の予算は `docs/superpowers/plans/2026-12-16-chromatic-rite.md`、事実は docs/spec.md §10 の「ModRetro Chromatic」。ここは回し方だけ。

- 実機で動いたとは、SRAM に載せて `rake chromatic:fwversion` の版を読み、ゲームや LED を目視するまで書かない。合成の exit 0 は中間の証拠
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

正は Linux x86_64 版 Gowin 1.9.12.04 (chromatic_fpga の README の 1.9.12.03 は配布が終わった)。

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
rake chromatic:build:marked        # 版だけ 18.13 にした公式 (SRAM に載ったかを FPGA の版で見分ける)
rake chromatic:build:rite          # Gameboy のコアを rite_core に差し替えた像、版 18.12。ROM は fpga/rite/lcd.rb (画面に文字と数え上げ、A を押す間だけ緑が消える)
rake "chromatic:build:rite[fpga/rite/button.rb]"  # 同じ像で ROM をボタンだけ (A を押す間だけ緑) にする
rake "chromatic:build:rite[fpga/rite/blink.rb]"  # 同じ像で ROM を Lチカ (緑が 500 ms ごとに点滅) にする
rake "chromatic:build:rite[fpga/rite/psg.rb]"    # 同じ像で ROM を音 (鳴り続け、A で高く B で低く、A の間は緑が消える) にする
rake chromatic:report              # 報告だけもう一度
```

`build:rite` の LED: 緑は ROM の pin 28、青は reset が解けていない、赤は rite_core が範囲の外で止まった。ボタンは pin 0〜8 (A、B、SEL、START、UP、DOWN、LEFT、RIGHT、MENU、押すと 1)。画面は ROM の `LCD.put` (20×9 の文字、x は 0〜19、y は 0〜8) が出る。

Linux の docker で、偽の Gowin (配布物の形だけ真似た tarball) を使い `image` → `install.sh` → 包みの `gw_sh` → `build:official` (ライセンスの ini、`GOWIN_MAC`、報告、復旧像) が端から端まで通るのを確かめた (2026-12-16)。docker の `--mac-address` で container の MAC が固定されるのも確かめた。Apple container は `--network default,mac=<MAC>` で固定され、amd64 + Rosetta の container の `eth0` に出る (2026-12-19)。
報告の読み取り (`tools/chromatic/gowin.rb`) は Gowin 1.9.12.04 の `impl/pnr/` の実物に合わせてある。

## 3. 板

```sh
rake chromatic:detect              # GWU2X で idcode 0x1281b (GW5A-25)。駄目なら openFPGALoader の gwu2x を先に疑う
rake chromatic:backup              # ESP32 の flash を flash_id で容量を見てから 2 回吸い出し tmp/chromatic-backup/ (機体固有、commit しない)
rake chromatic:flash:sram          # 最後の build の .fs を SRAM へ (--write-sram)
rake chromatic:fwversion           # ESP32 の console の fwversion: {"mcu":..,"fpga":"18.14","chromatic":..} (ESP32 が reset する)
```

- CDC のポートは製品名 `Chromatic*` (Mac は ioreg) と VID `374e` (Linux は sysfs) で選ぶ。`CHROMATIC_PORT` で上書き
- **ポートを開くと ESP32 が reset する** (FPGA が `ESP32_EN <= ~RTS`)。backup の後に ESP32 が起きたかは `rake chromatic:fwversion` が答えるかで見る
- **版はメニューを開かずに `rake chromatic:fwversion` で読む。** ESP32 は FPGA からの UART が途切れると light sleep に入り console の入力では起きないので、task は `mcu>` が出たらすぐ送る
- **メニュー (ESP32 が重ねる OSD) はカートリッジを挿さないと開かない。** 無いと画面は白いままでメニューボタンも効かない (top.v 453〜458 行と 783 行)
- **付属のカートリッジ (Codex Edition) にゲームは入っていない。** 起動で `System Ready` と `Press 'A' for your instructions` が出る。A で説明に進めば、載せた像でカートリッジが動いている
- Linux は GWU2X (33aa:0120) と CDC (374e) の udev の rule が要る (chromatic_mcu の README)

## 4. 公式に戻す

1. SRAM に書いたものは電源で消える。**スイッチ off に加えて USB も抜く** (USB がつながっていると充電のため FPGA に給電が続く)。入れ直して、`rake chromatic:fwversion` の `fpga` が公式 (18.14) か見る
2. 自作の build は版が公式より小さいので、MR Updater が更新を勧めて戻せる。Codex Edition のファームは公開ソースより新しいことがあるので、公式に戻すときは MR Updater を正にする
3. JTAG: GWU2X は自作の回路が壊れても残る。外部 flash に `tmp/chromatic-recovery/` の公式の `.fs` を書くのは人の承認を得てから一度だけ
4. 戻す順は FPGA が先、ESP32 が後 (ESP32 は FPGA の CDC 経由で書く)

## 5. ブラウザの作業は Claude in Chrome で (Mac)

Mac の Claude Code から、ブラウザが要る作業は Claude in Chrome (`mcp__claude-in-chrome__*`、人の Chrome と人のログインで動く) で進める。
人に「ページを開いて落として」とは頼まない。人がするのはログイン、送信の確認、届いたメールの添付の保存だけ。
GitHub (PR、issue、release) はブラウザでなく `gh api` を使う。

**始め方 (毎回):**

1. 道具を 1 回の ToolSearch でまとめて読む: `select:mcp__claude-in-chrome__tabs_context_mcp,mcp__claude-in-chrome__navigate,mcp__claude-in-chrome__computer,mcp__claude-in-chrome__read_page,mcp__claude-in-chrome__tabs_create_mcp,mcp__claude-in-chrome__tabs_close_mcp,mcp__claude-in-chrome__form_input`。`enable__mcp__claude-in-chrome` しか無ければ先にそれを呼ぶ
2. `tabs_context_mcp` → `tabs_create_mcp` で新しいタブを作ってそこで作業し、終わったら自分のタブを閉じる。人のタブは使わない
3. サイトの許可を求められたら、人に許可を頼んで待つ。拡張が応答しなければそう伝えて止まる (繰り返さない)

| 作業 | Claude がすること | 人がすること |
|---|---|---|
| Gowin EDA の Linux 版 1.9.12.04 を落とす | gowinsemi.com の配布のページ (Software for Linux のタブ) で `Gowin_V1.9.12.04 (Linux x64)` のリンク先 (`eda.gowinsemi.cn`) を読み、HEAD で大きさを見てから `curl` で `tmp/gowin-installer/` に落とし、大きさを照らす | ログインを求められたらログインする |
| Gowin のライセンスの申請 | 申請のページ (https://www.gowinsemi.com/en/support/license) を開き、Request Type (New License)、Type of License (Local)、Operating System (Linux)、Software (GOWIN EDA)、MAC (`GOWIN_MAC` を `XX-XX-XX-XX-XX-XX` で) を `form_input` で埋め、下の `select` の値を読んで確かめる (見た目の dropdown の label は変わらないことがある)。**送信の前に、入れた中身を人に見せて止まる** | 名前・連絡先など個人の欄、License Purpose、画像認証 (CAPTCHA) と送信。届いたメールの `.lic` を `tmp/gowin-license/` に保存する (repo の外、commit しない) |
| MR Updater (Chromatic Firmware Updater) の Mac 版を落とす | support.modretro.com の記事「Chromatic Firmware Updater」の Apple Silicon 版のリンク先を読み、`tmp/mr-updater/` に落とす。開く前に dmg を読み取り専用で mount し、app の `codesign` (ModRetro Inc. の Developer ID) と `spctl` (Notarized) を見る | 入れて GUI で更新を操作する。終わりの指示 (USB と電池を抜いて数秒待つ) に従う |
| 版や手順を上流のページで確かめる (Gowin の release notes、MR Updater の手順) | 読んで要点を記録 (docs/spec.md) に写す | 無し |

- 個人の情報 (名前、メール、住所)、パスワード、ライセンスの中身は Claude が打たない・残さない。画面の写し (gif) を repo に置かない
- 確認の dialog が出そうな所 (削除、送信の確認) はクリックする前に人に断る。dialog で拡張が止まったら、人に Chrome で閉じてもらう
- 2〜3 回失敗したら、試したことを伝えて人に聞く。同じ操作を繰り返さない
- cloud の session (Linux) には Chrome が無い。ブラウザの作業は Mac の session でする

## 6. 人に頼むこと

| 頼むこと | 理由 |
|---|---|
| Mac に openFPGALoader / esptool を入れる許可 | Mac をクリーンに保つ |
| USB の抜き差し、電源スイッチ | 物理操作。SRAM を消すのも抜き差し |
| MR Updater の操作 | 公式の Mac 版の GUI |
| Gowin と ModRetro のサイトへのログイン、ライセンスの申請の送信の承認、`.lic` の保存 | 本人のアカウントと個人の情報。ページの操作そのものは Claude in Chrome (5.) |
| カートリッジを挿す。ゲームの目視。板をカメラに向けて持つ | 物理操作。版は `rake chromatic:fwversion`、LED (本体の底面) は Mac の内蔵カメラ (agent-camera の MCP か CLI の `burst`) で Claude が見る。カメラの画角に板は入らないので、人が底面の LED の見える向きで持つ |
| 外部 flash と ESP32 の書き込みの承認 | 戻す道を壊し得る |

頼むことは 1 回の返答にまとめる。

## 7. 片付けと報告

`git status` で `vendor/`、`build/`、`tmp/` (backup、recovery、installer) が commit 対象に入っていないことを見る。`.fs` / `.bin` は commit も配布もしない (暗号化 IP を含む)。
合成の成功、SRAM への書き込み、目視は別の事実として書く。
