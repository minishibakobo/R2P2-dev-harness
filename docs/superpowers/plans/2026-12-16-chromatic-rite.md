# rite_core を ModRetro Chromatic に載せる (計画)

PR #24 の `rite_core` (mruby のバイトコード `.mrb` を回路が直接実行する CPU) を、ModRetro Chromatic (Codex Edition) の FPGA (Gowin GW5A-25) に載せる。
mruby ネイティブの携帯機にする。使い方は R2P2 と同じ (電源投入 → shell、app の自動実行、mruby ソースコードで I/O)。
実行するのは FPGA の rite_core。ESP32 は前段 (shell、`.mrb` の受け渡し、無線、記憶) に使い、ESP32 で別の VM を主役にしない。

- 起点: PR #24 のブランチ `claude/r2p2-dev-harness-issue-4-9i7aup` の先頭 (f67b13f) + main。作業ブランチは `claude/determined-maxwell-v90vel`
- 反復の頭の表、関所、記録の決まりは [v2 の計画](2026-09-27-fpga-v2.md) の「反復で進める」「全段の決まり」「再発を止める仕組み」をそのまま使う
- 手順 (回し方) は skill `r2p2-chromatic`、事実は docs/spec.md §10 の「ModRetro Chromatic」の節

## 調査の照合 (2026-12-16、cloud の session で上流を読んだ)

渡された「調査済みの事実」と違った所と、足した所。

| 項目 | 渡された事実 | 読んだ結果 |
|---|---|---|
| chromatic_mcu の版 | 0.13.8 | git の tag は `v4.6` (63ed3b6、2026-10-08)。`sdkconfig.defaults` の `CONFIG_APP_PROJECT_VER="0.13.8"`、`CONFIG_CHROMATIC_FW_VER_STR="4.6"`。0.13.8 は app の版で、tag は v4.6 |
| system_monitor の `version` | 384 行目付近 | v18.14 では 484 行目 (`reg [13:0] version = { ..., 6'd14, 6'd18 }`) |
| chromatic_fpga v18.14 | — | a01aa37。submodule `esp32t/src/Gameboy_MiSTer` は 44f43d5 |
| 公式の build の入口 | `gw_sh build.tcl` | 同じ。`build.tcl` は `evt1_x2.gprj` の file の一覧と `build_options.tcl` (`impl/evt1_x2_process_config.json` の IDE の設定) を読み、`set_device GW5A-EV25UG256CC1/I0 -device_version A` → `run all`。`build_evt1_x2.sh` は `GOWIN_SH` で gw_sh を差し替えられ、`impl/pnr/evt1_x2.{fs,bin}` を `build/` に写す |
| FPGA_LED の極性 | — | top.v は電源投入で R/G/B を 1 にし、状態で 0 にする。`FPGA_LED_EN = !POWER_ON_FPGA`。極性 (active low らしい) は C1 で確かめる |
| `ESP32_EN` | FPGA が握る | top.v 671〜683 行: `ESP32_EN_INT = 1` を 8 段の shift で遅らせて `ESP32_EN` に出す。`ESP32_IO0 <= ESP32_IO0_INT` (初期値 1) |
| mruby 4.1.1 | 2026-12-09 | tag 4.1.1 はある。4.1.0 → 4.1.1 で変わったのは `src/vm.c` (+93 −59) と `version.h` だけ。`ops.h` と `load.c` は同じ |
| picoruby master の mruby | 4.1 系 | 222e523 (2026-12-16) の `mrbgems/picoruby-mruby/lib/mruby` は 375c30b、`version.h` は 4.1.0 |
| mruby-porting-kit | — | tag 無し。HEAD eb31334 (2026-09-23) に固定する |
| PR #24 の firmware-patches | 当たる | picoruby master では `gpio-pin-num-mrb-int.patch` は不要 (上流が同じ直しを入れた) で消した。`posix-board-clock.patch` は mruby 4.1 の `task_hal.c` に当たらず、作り直す (C0-m) |
| `SUBMODULE_PINS` | PR #24 の固定 | コードには無い (設計文書の言葉だけ)。mrbc は `vendor/picoruby/bin/mrbc` (picoruby の submodule の mruby-compiler) だった |

## 反復の表

| 反復 | 範囲 | 確かめ | 人がすること | 状態 |
|---|---|---|---|---|
| **C0 足場と往復** | 下の「C0 の表」 | `rake chromatic:detect` が `0x1281b`。SRAM 版の公式でカートが起動し、電源を切ると戻る | 下の「人に頼む物」 | 進行中 |
| C1 RGB LED で Lチカ | overlay の top (BSP は公式のまま、`EMU` を外して rite_core)。`pins` → `FPGA_LED_R/G/B`、`MS_CYCLES` は 33.55432 MHz。ROM は R3 と同じ | `rake fpga:rite:check` 不変で green。Gowin の合成が通り関所の表に数。SRAM で LED が 500 ms ごとに点滅、電源断で公式に戻る | 電源、目視 | まだ |
| C2 ボタン | `BTN_*` を GPIO 入力 (`button_debounce.v` を写す) | `.stim` 入りのピンの列の比較 | ボタン、目視 | まだ |
| C3 画面 | 文字のタイル 20×18 を BSRAM、ST7785 の経路。Verilator でフレーム → PNG / HTML | エミュレーターの画像 = host の期待値 | 目視 | まだ |
| C4 puts | 出口を LCD / FPGA の CDC / ESP32 経由から表で決める | host の PicoRuby と同じ出力 | 目視 | まだ |
| C5 ESP32 を前段に | R2P2-ESP32 の shell、`.mrb` を QSPI で渡してリセット | shell から `run` した `.mrb` が rite_core で動く | ESP32 を書き換える承認、USB 抜き差し | まだ |
| L0 値と整数 (並行) | Lean 4 の `BitVec` で 64bit の Integer の演算 | `bv_decide` の証明、演算器のテストベクトル | 無し | 進行中 |

## C0 の表

| 変える意味 | 確かめ (test と oracle) | 資源の関所 | 人がする物理操作 |
|---|---|---|---|
| 回路の意味は変えない。版の固定 (mruby 4.1.1、picoruby master、chromatic_fpga v18.14、chromatic_mcu v4.6、porting-kit eb31334) と、板に触る道具を足す | `rake test:chromatic` (minitest、板も Gowin も不要: argv の組み立て、報告の読み取り、版の固定、IDCODE の判定)。`rake fpga:rite:check` と `fpga:test` は不変で green。`rake chromatic:detect` が `0x1281b`。公式 v18.14 の SRAM 版でカートが起動 | 公式 v18.14 の Gowin の実合成の報告 (LUT・REG・BSRAM・DSP・Fmax) を `docs/spec.md` に記録し、rite_core を入れた時の基準にする | 下の「人に頼む物」 |

### C0 の道具 (rake の名前は `chromatic:`)

| タスク | 意味 | 走る所 |
|---|---|---|
| `chromatic:setup` | `vendor/chromatic_fpga` (v18.14 + Gameboy_MiSTer 44f43d5)、`vendor/chromatic_mcu` (v4.6)、`vendor/mruby-porting-kit` (eb31334) を版を固定して取る。commit しない (GPL-3.0 / MIT) | ホスト (Linux / Mac) |
| `chromatic:doctor` | openFPGALoader と `--list-cables` の `gwu2x`、Gowin の `gw_sh` (ホストか container か)、ライセンスの置き場所、esptool、container の runtime (Mac は `container`、Linux は `docker` / `podman`)、Verilator / Icarus を表で出す。必須が欠ければ落ちる | ホスト |
| `chromatic:detect` | `openFPGALoader --cable gwu2x --detect`。idcode が `0x1281b` でなければ落ちる | ホスト (USB) |
| `chromatic:build:official` | `vendor/chromatic_fpga/esp32t` で `gw_sh build.tcl`。終わったら `impl/pnr/` の報告から LUT・REG・BSRAM・DSP・Fmax を読んで表にする。成果物は `build/chromatic/official/evt1_x2.{fs,bin}` | Gowin のある所 (下の「Gowin の回し方」) |
| `chromatic:flash:sram[fs]` | `openFPGALoader --cable gwu2x <fs>` (SRAM、電源を切ると消える)。既定は最後の build の `.fs`。`--write-flash` は使わない | ホスト (USB) |
| `chromatic:backup` | ESP32 の flash 4 MB を `esptool read_flash` で 2 回吸い出して一致を確かめ、`tmp/chromatic-backup/` に残す。ポートは製品名で選ぶ (Mac は `ioreg`、Linux は `/dev/serial/by-id` と sysfs) | ホスト (USB) |
| `chromatic:report[dir]` | 合成の報告の要約だけを出す (再合成しない) | どこでも |

`--write-flash` と ESP32 の書き換えのタスクは C0 では作らない (人の承認を得てから一度ずつ。作る時も 1 回ごとに承認)。

### Gowin の回し方 (Linux と Mac)

| 形 | 使う時 | 決め方 |
|---|---|---|
| ホストの `gw_sh` | Linux x86_64 に Gowin を入れた時、Mac に macOS 版を入れた時 | `GOWIN_SH=<path>` か PATH の `gw_sh`。Mac は `/Applications/GowinEDA.app` の中も探す |
| container の `gw_sh` | Mac (Apple Silicon) と Linux arm64。Linux 版 Gowin を x86_64 の image に入れる | `tools/chromatic/container` を PATH に足すと包み (`gw_sh`) が効く。Mac は Apple container (`--arch amd64 --rosetta`)、Linux は `docker` か `podman` (`CHROMATIC_CONTAINER` で選ぶ)。image `r2p2-gowin`、volume `gowin` (`/opt/gowin`) |
| QEMU の Linux VM | ライセンスが MAC に紐づき、container で MAC を固定できない時 (Mac) | ssh 先を `GOWIN_HOST=<ssh 先>` で渡すと rsync して回す (PERIDOT-Air の `FPGA_QUARTUS_HOST` と同じ形) |

- 版は 1.9.12.03 を正にする。macOS 版に 1.9.12.03 が無ければ 1.9.12.02_SP2 で回し、警告と使用量を比べる。合わなければ Linux 版 1.9.12.03 を container で回す
- ライセンス: `.lic` の置き場所は `GOWIN_LICENSE=<path>` (container には読み取り専用で載せる)。MAC に紐づくかは未確認。docker は `--mac-address` で固定できる。Apple container が MAC を固定できるかは未確認 (C0 で確かめる)。できなければ QEMU (`-nic user,mac=...`) か License Server
- USB は container に渡さない。板に触るもの (detect、flash、backup) はホストで動かす

### C0 の確かめる順

1. `openFPGALoader --list-cables` に `gwu2x` があるか。無ければ同じ版をソースから build する (Mac に入れる許可を人に取る)
2. `rake chromatic:detect` が `0x1281b`。駄目なら openFPGALoader の GWU2X 対応を疑う (ケーブルより先に)
3. `rake chromatic:backup` で ESP32 の flash を吸い出す (書かない)
4. Gowin のライセンスと `gw_sh` を通す (`rake chromatic:doctor`)
5. `rake chromatic:build:official` で公式 v18.14 を合成し、使用量と Fmax を記録する
6. `rake chromatic:flash:sram` で SRAM に載せ、カートが起動するのを目視。電源を切って公式に戻るのを目視

### C0-m: mruby 4.1 系に固定し直す

| 変える意味 | 確かめ |
|---|---|
| コーパスの mrbc を mruby 4.1.1 の tag から build したものにする (`vendor/mruby`、`rake fpga:mruby`)。host の oracle は picoruby master (mruby 4.1.0 + gem) のまま 1 本。4.1.0 → 4.1.1 の vm.c の差は乖離表の D で持つ | `rake fpga:corpus` で作り直し、`docs/fpga-opcodes.md` と乖離表に命令の出現の変化を書く。`rake fpga:rite:check`、`fpga:test`、`test:fpga`、`fpga:v2:pins` が green |
| `posix-board-clock.patch` と `posix-board-gpio.patch` を picoruby master の mruby 4.1 の `task_hal.c` に作り直す (意味は同じ) | `rake fpga:picoruby` が通り、`fpga:rite:check` のピンの列が前と同じ |
| 4.1 の VM の変更 (OP_CALL の Proc の確認、ADDILV / SUBILV、GETIDX0 / SETIDX の String、load.c の irep の拒否、mrc_int、特殊変数) を `vm.c` の差分と並べ、参照 (`tools/fpga/v2/ref.rb`)、firmware、rite_core に効く所を乖離表に足す | 乖離表の行。`rake fpga:v2:accept` の範囲内の数が減らない |
| mruby-porting-kit の `fixtures/` と `dataset/opcodes.jsonl` を物差しに足す。基準は 4.1.0-rc2 なので、4.1.1 で mrbc し直して違う所を記録 | porting-kit の fixture の `.mrb` を 4.1.1 の mrbc で作り直したものと比べた表 |

### 人に頼む物 (1 回でまとめて頼む)

| 物 | 理由 |
|---|---|
| MR Updater で公式の最新に更新 (先に) | 戻す道の起点を最新にする |
| Gowin EDA のライセンス (`.lic`) の取得と、Gowin EDA (Linux 版 1.9.12.03、あれば macOS 版 1.9.12.03) の配布物を `build/gowin-installer/` に置く | 配布とライセンスはログインが要る |
| openFPGALoader が `gwu2x` を持たなければ、ソースから build して Mac に入れる許可 | Mac をクリーンに保つ規律 |
| 電源スイッチ (単3電池か USB 給電、Power Core は使わない) | 物理操作 |
| SRAM 版の公式でカートが起動するかと、電源断で戻るかの目視 | 完了の線引きは実機 |

## L0: 値と整数を Lean で書く

置き場所 `fpga/lean/` (lake)。rake は `fpga:lean:build` / `fpga:lean:vectors` / `fpga:lean:check`。Lean は Linux ならホストか container、Mac は Apple container (elan と toolchain を volume に、Mac に elan を入れない)。

| 定理 | 使い道 |
|---|---|
| 32bit × 2 回 + 桁上げの加減算 = 64bit の加減算 | rite_core の 64bit の Integer の方式 |
| floor の除算と剰余の恒等式 (`a = b * q + r`、`r` の符号は `b` と同じか 0) | vm.c の `OP_DIV` / `Integer#%` の意味 |
| 桁あふれの判定 = 数学的な結果が 64bit に入らないこと | RangeError |
| 0 除算 | ZeroDivisionError |

ベクトルは `fpga/lean/vectors/*.txt` に吐き、`fpga/tb` の演算器の tb で使う。`rake fpga:test` に入れるのは L0 の証明が通ってから。

## ライセンスの境界

- rite_core と道具は MIT のまま
- chromatic 由来の patch と overlay は `fpga/boards/chromatic/` に置き、そこに `LICENSE` (GPL-3.0) を置く
- `.fs` / `.bin` (bitstream) は commit も配布もしない (Gowin の暗号化 IP `usb2_0_softphy_encryption.v` を含み、GPL の対応するソースを揃えられない)。`.gitignore` で止める
- mruby / PicoRuby から写したものは `THIRD_PARTY` に出所と著作権表示

## 記録

| 日付 | 反復 | 記録 |
|---|---|---|
