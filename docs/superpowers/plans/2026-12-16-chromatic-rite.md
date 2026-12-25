# rite_core を ModRetro Chromatic に載せる (計画)

PR #24 の `rite_core` (mruby のバイトコード `.mrb` を回路が直接実行する CPU) を、ModRetro Chromatic (Codex Edition) の FPGA (Gowin GW5A-25) に載せる。
mruby ネイティブの携帯機にする。使い方は R2P2 と同じ (電源投入 → shell、app の自動実行、mruby ソースコードで I/O)。
実行するのは FPGA の rite_core。ESP32 は前段 (shell、`.mrb` の受け渡し、無線、記憶) に使い、ESP32 で別の VM を主役にしない。

- 起点: PR #24 のブランチ `claude/r2p2-dev-harness-issue-4-9i7aup` の先頭 (f67b13f) + main。作業ブランチは `claude/determined-maxwell-v90vel`
- 反復の頭の表、関所、記録の決まりは [v2 の計画](2026-09-27-fpga-v2.md) の「反復で進める」「全段の決まり」「再発を止める仕組み」をそのまま使う
- 回し方は skill `r2p2-chromatic`、事実は docs/spec.md §10 の「ModRetro Chromatic」の節
- この計画は subagent の敵対的なレビューを 1 回通した (2026-12-16、blocker 4、important 11、minor 7。指摘は下の各節に入れた)

**2026-12-25 から、`rite_core` は凍結し v2 に一本化した。** C4 以降は rite_core には足さない ([引き継ぎ](../handoffs/2026-12-25-v2-first-game.md))。

## 調査の照合 (2026-12-16、cloud の session で上流を読んだ)

渡された「調査済みの事実」と違った所と、足した所。

| 項目 | 渡された事実 | 読んだ結果 |
|---|---|---|
| chromatic_mcu の版 | 0.13.8 | git の tag は `v4.6` (63ed3b6、2026-10-08)。`sdkconfig.defaults` の `CONFIG_APP_PROJECT_VER="0.13.8"`、`CONFIG_CHROMATIC_FW_VER_STR="4.6"`。0.13.8 は app の版 |
| system_monitor の `version` | 384 行目付近 | v18.14 では 484 行目 (`reg [13:0] version = { 1'd0, 1'd0, 6'd14, 6'd18 }`)。上流の README は 384 のまま |
| chromatic_fpga v18.14 | — | a01aa37。submodule `esp32t/src/Gameboy_MiSTer` は 44f43d5 |
| 公式の build の入口 | `gw_sh build.tcl` | 同じ。`evt1_x2.gprj` の file の一覧と `build_options.tcl` (`impl/evt1_x2_process_config.json`) を読み、`set_device GW5A-EV25UG256CC1/I0 -device_version A` → `run all`。上流は `impl/pnr/*` を git に入れていない (報告の実物は無い)。`"Generate_Plain_Text_Timing_Report": false` なので時間の報告は HTML だけ |
| Gowin の暗号化 IP | `usb2_0_softphy_encryption.v` | `pragma protect` は 6 本: `src/fifo1k/fifo1k.v`、`rtl/BSP/uart/fixed_point_divider/fixed_point_divider.v` (BSP の UART の下)、USB の softphy、`usb_device_controller.v`、`fifo_video.v`、`color_space_convertor.v`。USB をオープンなコアにしても BSP に暗号化 IP が残る。BSP には VHDL (`PSRAMController.vhd`、`MultiPortRamCtrl.vhd`、`overlay*.vhd`) もあり、Verilator / Icarus では BSP 全体を回せない |
| FPGA_LED の極性 | — | top.v 266〜296 行: 電源投入で R/G/B = 1 (消灯)、白は全 0。active low |
| `ESP32_EN` / `ESP32_IO0` | FPGA が握る | top.v 671〜702 行: 起動で `ESP32_EN_INT = 1` を 8 段の shift で遅らせて出す。USB の CDC の後は `ESP32_EN_INT <= ~UART_RTS`、`ESP32_IO0_INT <= (DTRRTS == 2'b00)`。**ポートを開いて RTS が立つと ESP32 が reset に落ちる** (DualKey の「開くだけでは reset しない」と逆) |
| 電源 | — | top.v 126〜131 行: 電源スイッチが off でも USB がつながっていれば FPGA に給電されている (`POWER_ON_FPGA` が high、充電のため)。**SRAM を消すにはスイッチ off に加えて USB を抜く** (C0 で確かめた。USB を挿したままのスイッチ off → on では 18.13 が残る) |
| USB の CDC | 製品名で選ぶ | `usbuvcuart_top.v` 352〜354 行: VID `0x374E`、PID `0x013F` (記述子の PID の下位は 0)、製品名の既定 `Chromatic - Player XX` |
| openFPGALoader | GWU2X 対応の build が要る | upstream v1.2.0 は既定 (`ENABLE_CABLE_ALL`) で `gwu2x` を持ち (`--list-cables` に `gwu2x 0x33aa:0120`)、`--list-fpga` に `0x0001281b GW5A-25` がある (Linux で build して確かめた)。Ubuntu 24.04 の apt の 0.12.0 は持たない。Mac の Homebrew の v1.2.0 は持つ |
| mruby 4.1.1 | 2026-12-09 | tag 4.1.1 はある。4.1.0 → 4.1.1 は 91 file (+4338 −741): vm.c、hash.c、array.c、class.c、symbol.c、variable.c、string.c、kernel.c、error.c、range.c、khash.h、mruby-compiler の codegen.c (+71) ほか。`ops.h` と `load.c` は同じ |
| picoruby master の mruby | 4.1 系 | 222e523 (2026-12-16) の `mrbgems/picoruby-mruby/lib/mruby` は 375c30b = mruby master の先頭 (`version.h` が 4.1.0 のままなだけ)。vm.c は 4.1.0 とも 4.1.1 とも違う。compiler は `picoruby/mruby-compiler2` b7be599。host の oracle は「mruby master + compiler2 + PicoRuby の gem」 |
| mruby-porting-kit | — | tag 無し。HEAD eb31334 (2026-09-23) に固定する |
| PR #24 の firmware-patches | 当たる | picoruby master では `gpio-pin-num-mrb-int.patch` は不要 (上流が同じ直しを入れた) で消した。`posix-board-clock.patch` は mruby の `task_hal.c` に当たらず、作り直す (C0-m) |
| `SUBMODULE_PINS` | PR #24 の固定 | コードには無い (設計文書の言葉だけ)。mrbc は `vendor/picoruby/bin/mrbc` (compiler2) だった。`PICORUBY_REF` の既定は `master` で固定されていなかった |
| chromatic_mcu から FPGA の flash を書く経路 | — | 無い (OTA / JTAG の grep は 0 件)。SRAM の版違いで勝手に書き換わる心配は無い |

## 守ること (不変条件)

rite_core を育てる間、電源管理、充電、メニュー、明るさの操作は、公式の ESP32 の firmware と BSP に任せて使う。電源と充電は誤ると電池と板を傷めるので、実績のある公式の作りを使い、作る対象を rite_core に絞る。BSP を公式のままにし、EMU の外を差し替えないのは、そのための手段。純正の機能を手放す範囲は C5 で表にして決める。

brief の「守ること」と「公式に戻す道」。機械で見られるものは `tools/chromatic/invariants.rb` が gw_sh の前に検査し、破れば合成させない (`rake test:chromatic` が検査そのものを確かめる)。

| 不変条件 | 機械の検査 |
|---|---|
| JTAG の端子を GPIO に転用しない | process_config の `"JTAG": false` |
| 公式の設定のまま: `SSPI` / `MSPI` が true、`BACKGROUND_PROGRAMMING` = `jtag_sspi_qsspi`、`Multi_Boot` が false | process_config |
| 充電と電源の論理 (`CHG_EN_FPGA`、`POWER_ON_FPGA`、BSP の充電 I2C、電池の ADC) を残す | top.v に `assign CHG_EN_FPGA` と `POWER_ON_FPGA` が残る (BSP は差し替えない) |
| `ESP32_EN` を High、`ESP32_IO0` を公式と同じ扱い | top.v に `ESP32_EN <=`、`ESP32_IO0 <=`、`ESP32_EN_INT <= ~UART_RTS` が残る |
| 自作の build の `version` は公式より小さい (MR Updater が更新を勧めて戻せる) | system_monitor.sv の版 < 18.14 (公式の build は = 18.14) |
| 書くのは SRAM だけ | `ChromaticLoader.safe!` が `-f` `--write-flash` `--external-flash` `--dump-flash` `--bulk-erase` `--unprotect-flash` `-o` などの argv を作らせない。SRAM は `--write-sram` を明示。`flash:sram` は `build/chromatic/` か `tmp/chromatic-recovery/` の `.fs` だけ受ける |
| 外部 flash の読み書きと ESP32 の書き換えは、人の承認を得てから一度ずつ | タスクを作らない (手で打つ) |
| 自作の top を電池パック (Power Core) で動かさない。開発中は単3電池か USB 給電 | 人の手順 (skill) |
| 戻す順は FPGA が先、ESP32 が後 (ESP32 は FPGA の CDC 経由で書くため) | 人の手順 (skill) |
| C1 以降、`POWER_ON_FPGA` = 1 (スイッチ off の充電中) の間は rite_core を reset に保つ | C1 の overlay の test |

C1 で RGB LED を rite_core に渡すと、公式の LED の表示 (充電中、電池低下、top.v 266〜296 行) が消える。C1 の表に書く。

## 反復の表

| 反復 | 範囲 | 確かめ | 人がすること | 状態 |
|---|---|---|---|---|
| **C0 足場と往復** | 下の「C0 の表」 | `rake chromatic:detect` が `0x1281b`。印を付けた公式 (版 18.13) を SRAM に載せて `chromatic:fwversion` の `fpga` が 18.13、電源断と USB 抜きで 18.14 に戻る | 下の「人に頼む物」 | 済 (Mac の実機、2026-12-19) |
| C1 RGB LED で Lチカ | overlay の top (BSP は公式のまま、`u_emu_system_top` を `fpga/boards/chromatic/chromatic_rite_emu.sv` に差し替え、EMU の出力は EMU が reset の時の値に固定)。rite_core は pClk (33.554432 MHz、`MS_CYCLES` 33,554)、reset は `cartridge_ready` (POWER_ON_FPGA と PLL の lock から決まり、カートリッジの有無に依らない) を pClk で受けてから。LED は active low で、緑 = `pins[28]`、赤 = error、青 = reset 中。版 18.12。ROM は R3 と同じ。公式の LED の表示と画面と音は消える (`appear_off` = 1) | `rake fpga:rite:check` 不変で green。不変条件の検査 (公式の top.v との差分の行を固定、EMU の出力の固定値)。差し替えの testbench。Gowin の合成が通り関所の表に数。SRAM で LED が 500 ms ごとに点滅、電源断で公式に戻る | 電源、目視 | 済 (Mac の実機、2026-12-20) |
| C2 ボタン | top.v が `button_debouncer` (GPL、公式のまま) で揃えて MCU のボタンと OR した `BTN_*` (押すと 1) を、wrapper が pClk の 2 段の flop で受けて rite_core の pin 0〜8 (A、B、SEL、START、UP、DOWN、LEFT、RIGHT、MENU) を外から駆動する。rite_core に外からの駆動 (`ext_drive` / `ext_level`) と `GPIO#read` を足し、host の板のモデルは `FPGA_BOARD_STIM` の `.stim` で同じく駆動する。ROM は `fpga/rite/button.rb` (A の水準を緑の pin 28 に写す)。版 18.12 のまま | `rake fpga:rite:check` で `.stim` 入りのピンの列が host と一致。差し替えの testbench (9 つのボタン → pin 0〜8、A で緑が点いて消える)。Gowin の合成が通り関所の表に数。板で A を押す間だけ緑が点く | ボタン (A)、LED をカメラに向けて持つ、電源 | 済 (Mac の実機、2026-12-20) |
| C3 画面 | mruby から `LCD.put(x, y, c)` (列 0〜19、行 0〜8、文字の番号) で 20×9 の文字の表 (BSRAM、pClk で書き hClk で読む) に書く。文字は Shinonome の 8×16 の ASCII (Public Domain) を ROM に焼く。wrapper は EMU と同じ Game Boy の画素の列 (`gb_lcd_*`、hClk 16.777 MHz の 4 clock に 1 dot、1 行 456 dot、154 行) を出し、公式の ST7785 の経路 (暗号化 IP を通らない) がそのまま LCD に出す。画面を出すため `o_emulator_reset` = rite_core の reset 中だけ 1、`boot_rom_enabled` = 0。`appear_off` が 0 になるので公式のメニュー (MENU) と明るさの操作 (MENU と LEFT / RIGHT) もゲーム中と同じに動く (`system_monitor.sv` 275〜288 行、196〜212 行)。MENU は公式の firmware のもので、rite_core の入力に数えない。host の板のモデルは同じ `LCD` を gem (`fpga/gems/picoruby-lcd`) で持ち、`lcd <ms> <x> <y> <c>` を pin の行と同じ列に出す。ROM は `fpga/rite/lcd.rb` (既定で文字と数え上げを出し、ボタンで表示が変わる) | `rake fpga:rite:check` で lcd の行も host と一致。画面の testbench のフレームが Ruby で描いた期待の画像と画素ごとに一致 (PNG を出す)。Gowin の合成が通り関所の表に数。板で画面に文字が出て、MENU 以外の 8 つのボタンで変わる | 画面をカメラに向けて持つ、ボタン、電源 | 済 (Mac の実機、2026-12-20。A と START で確かめた) |
| C3b 音 | mruby から picoruby-psg の `PSG::Driver.new(:pwm, left: 0, right: 1)`、`#mute(tr, flag)`、`#send_reg(reg, val)` (AY-3-8910 の register) で鳴らす。`driver.rb` (mrblib) はそのまま MRBLIB に足して回路が実行する。そのため rite_core に足す: keyword 引数の SEND (`c = n \| nk<<4`、組を Hash にして渡す)、`ENTER` の `**opt` (kdict。keyword が無ければ空の Hash)、Hash (鍵は Symbol だけ、中身は ivar の表に (object、鍵) で置く)、`GETIDX` (Hash#[]、無い鍵は nil)、`nil?` (Kernel と NilClass)、C の関数 `Driver.select_pwm` / `#send_reg` / `#mute` (関数の番号の幅 FW を 5 bit に)。装置への口は docs/spec.md §10「Chromatic の装置の番地」の表に揃える: rite_core の装置ごとの port (`pins`、`ext_*`、`lcd_*`) を 1 本の bus (番地、書く値、書く、読む値) に替え、C の関数 (GPIO、`LCD.put`、PSG) はその番地に読み書きし、wrapper と `rite_core_tb` が番地で GPIO・文字の表・音源に振る。番地の表の code の正本は Ruby の 1 file に置き、SV の package と v2 の `layout.rb` の `MMIO_*` はそこから取る (`layout.rb` を変えるのは約束の変更として同じ PR に入れ、cloud に知らせる)、ROM 16 KB (`driver.mrb` は 2,987 バイト、lcd の ROM は今 4,872 バイト)。`send_reg` / `mute` の 3 つ目の引数 (tick の遅れ) は 0 だけ (rp2040 の port は次の 1 ms の tick で反映、回路はすぐ)。`set_pan` ほかの Driver のメソッドは C3b の範囲の外 (呼ぶと error)。音源は wrapper に置き、picoruby-psg の `PSG_calc_sample` (ports/common/psg.c: 22050 Hz、3 つの矩形波、17 bit のノイズ、エンベロープ、音量表、pan 8、soft clip) を標本ごとに同じ値で計算し、`select_pwm` の `reset_psg` で始める。12 bit の l / r を 3 bit 上げて EMU と同じ `left` / `right` (16 bit の PCM、公式の `aud_system_top` が符号を返して codec へ直列に出す。標本は gClk / 64 = 131,072 Hz) に流す。`appear_off` が 0 の間だけ鳴る。host の板のモデルは posix の port で packet をその場で処理し (queue が溢れない)、`psg <ms> init <left> <right>`、`psg <ms> reg <reg> <val>`、`psg <ms> mute <tr> <flag>` を pin の行と同じ列に出す。ROM は `fpga/rite/psg.rb` (既定で音が鳴って画面に音程を出し、ボタンで音程が変わる) | `rake fpga:rite:check` で psg の行が host と一致。音源の testbench の標本の列が、同じ書き込みの列を host で `PSG_calc_sample` に通した列と一致。Gowin の合成が通り関所の表に数。板で音が鳴り、ボタンで音程が変わる | 音を聞く、ボタン、電源 | 済 (回路と host は cloud、2026-12-20。板は Mac の実機、2026-12-21) |
| C3c 音ゲー (今の命令だけ) | rite_core を変えずに、`fpga/rite/rhythm.rb` で 4 レーン (← → B A) の落ち物の音ゲーを作る。ノーツは 16 分音符 (120 ms) ごとに 1 行落ち、7 行目の判定線で押す。メロディ (ch A) はノーツが判定線に来た時に鳴り、ベース (ch B) は拍ごと、当たりの効果音は ch C のノイズとエンベロープ。判定はノーツが判定線にいる 120 ms の前半が GREAT (+2)、後半が GOOD (+1)、押さずに過ぎると MISS でコンボが 0。得点とコンボは 4 桁の BCD。書き方は今の rite_core の限りに合わせる: 配列が無いので譜面と音程は `==` の if の列、`ADDI` が無いので `x + one`、`SSEND0` が無いので自分のメソッドは引数付き、irep は mrblib と合わせて 32 (app は 10)、全 irep の名前の表は 256 (mrblib で 183、app は 73)、1 つの irep のレジスタは 32。rite_core に命令や表が増えたら rhythm.rb をその形に書き直し、記録の表に何が書けるようになったかを残す (ゲームで rite_core の育ちをたどる) | `rake fpga:rite:check` で `rhythm.stim` (GREAT、GOOD、MISS、GREAT、違うボタンで MISS) の psg・lcd の行が host と一致。Gowin の合成が通り関所の表に数。板で遊べる | 遊ぶ、電源 | 済 (回路を変えない版、Mac の実機、2026-12-21) |
| C3d 音ゲーの続き (今の命令だけ) | rite_coreを変えずに`rhythm.rb`を広げる。タイトル画面 (← →で曲、Bで速さNORM / FAST、Aで開始)、2曲目 (コードはDm Bb C F、ベースも曲ごと)、判定の窓を判定線の1行手前の後半まで広げる (6行目のsub 3〜4はGOOD、sub 5はGREAT)、メロディは譜面から引き、早押しで消したノーツも鳴る、1回のゲームは2周 (128行) と流し切りで、終わるとタイトルに戻る。表は今のrite_coreの大きさのまま | `rake fpga:rite:check`で`rhythm.stim` (2曲目、FAST、GREAT、早押しのGOOD、遅いGOOD、MISS、違うボタンでMISS、早押しのGREAT) の行がhostと一致。Gowinの合成。板で遊べる | 遊ぶ、電源 | 済 (Macの実機、2026-12-22) |
| C4 puts | 出口を LCD / FPGA の CDC / ESP32 経由から表で決める | host の PicoRuby と同じ出力 | 目視 | まだ |
| C5 ESP32 を前段に | R2P2-ESP32 の shell、`.mrb` を QSPI で渡してリセット。純正の電源管理 (`pwrmgr.c`) とメニューが失われる範囲を先に表に | shell から `run` した `.mrb` が rite_core で動く | ESP32 を書き換える承認、USB 抜き差し | まだ |
| C6a 64bit の Integer | 値を 64bit に。四則、比較、bit 演算、シフト、整数の pool (`LOADL`)、`!=`、`SETUPVAR` | `fpga/rite/int64.rb` | 合成と板 (Mac) | 回路と host は済 (記録 2026-12-24)。Gowin の合成と板はまだ |
| C6b 表の上限 | 音ゲーで使い切った表を倍に | `fpga/rite/tables.rb` | 合成と板 (Mac) | 回路と host は済 (記録 2026-12-24)。Gowin の合成と板はまだ |
| C6 以降 | 1 つずつ: PSRAM、Task、method cache、100 MHz、外部 flash から PC なしで起動 | 同上 | 同上 | まだ |
| L0 値と整数 (並行) | 下の「L0」 | Lean の証明、演算器のテストベクトル | 無し | 進行中 |
| L1 小ステップ意味論 / L2 メソッド探索 | brief の L トラックのまま | — | 無し | まだ |

## C0 の表

| 変える意味 | 確かめ (test と oracle) | 資源の関所 | 人がする物理操作 |
|---|---|---|---|
| 回路の意味は変えない。版の固定と、板に触る道具を足す | 下の「C0 の道具」の「確かめる所」の列 | 公式 v18.14 の Gowin の実合成の報告 (Logic・Register・BSRAM・DSP・Fmax) を spec に記録し、rite_core を入れた時の基準にする。yosys の見積もりは使わない | 下の「人に頼む物」 |

### C0 の道具 (rake の名前は `chromatic:`)

| タスク | 意味 | 走る所 | 確かめる所 |
|---|---|---|---|
| `test:chromatic` | argv の組み立て、出力の読み取り、不変条件の検査 (板も Gowin も不要) | どこでも | **cloud と Mac で green** |
| `chromatic:setup` | `vendor/chromatic_fpga` (v18.14 + Gameboy_MiSTer 44f43d5)、`vendor/chromatic_mcu` (v4.6)、`vendor/mruby-porting-kit` (eb31334) を commit の sha で取って照合する | ホスト | **cloud で通った** |
| `chromatic:doctor` | openFPGALoader と `gwu2x`、`gw_sh`、container の runtime、(Linux arm64) binfmt、(Linux) udev の rule、ライセンス、esptool、Verilator / Icarus、vendor の版 | ホスト | **cloud で動いた** (Gowin と esptool は無し) |
| `chromatic:image` | Gowin を走らせる x86_64 Linux の image `r2p2-gowin` (Mac は Apple container、Linux は docker / podman) | ホスト | **Mac で通った** |
| `chromatic:detect` | `openFPGALoader --cable gwu2x --detect`。idcode が `0x1281b` でなければ落ちる | ホスト (USB) | **Mac の板で通った** |
| `chromatic:build:official` | 公式の木を `build/chromatic/official/esp32t` に写し、不変条件を検査して `gw_sh build.tcl`。報告を表にし、`.fs` / `.bin` を sha256 付きで `tmp/chromatic-recovery/` に残す (戻す道 2 の像。`rake clean` で消えない) | Gowin のある所 | **Mac で通った** |
| `chromatic:build:marked[minor]` | 公式から `version` の minor だけを小さくした像 (既定 18.13)。SRAM に載ったのか flash のままかを FPGA の版 (`chromatic:fwversion`) で見分ける | 同上 | **Mac で通った** |
| `chromatic:report[dir]` | 報告の要約 (Logic / Register / BSRAM / DSP / Fmax)。読み取りの形は Gowin 1.9.12.04 の公式 v18.14 の報告の実物に合わせた | どこでも | **Mac で通った** |
| `chromatic:flash:sram[fs]` | `openFPGALoader --cable gwu2x --write-sram <fs>`。`build/chromatic/` か `tmp/chromatic-recovery/` の `.fs` だけ | ホスト (USB) | **Mac の板で通った** |
| `chromatic:backup` | ESP32 の flash を `flash_id` で容量を確かめてから `read_flash` で 2 回吸い出し、一致を確かめて `tmp/chromatic-backup/` に残す。lock (`tools/common/device_lock.rb`) と時間区切り (`tools/pico2w/tmo.rb`)。機体固有 (MAC、NVS) なので commit も共有もしない | ホスト (USB) | **Mac の板で通った** |

外部 flash の読み出し (`--dump-flash`) と書き込み、ESP32 の書き換えのタスクは作らない。要る時は人に諮り、承認を得て一度ずつ手で打つ。

### Gowin の回し方 (Linux と Mac)

正は **Linux x86_64 版 Gowin 1.9.12.04** の 1 本 (関所の数を OS で変えないため)。macOS 版 (1.9.12.04-1) は使わない。chromatic_fpga の README が確かめた 1.9.12.03 は配布が終わったので、公式の合成の報告は 1.9.12.04 の数として記録する (user が 2026-12-19 に決めた)。

| 形 | 使う時 | 決め方 |
|---|---|---|
| ホストの `gw_sh` | Linux x86_64 に Gowin を入れた時 | `GOWIN_SH=<path>` か PATH の `gw_sh` |
| container の `gw_sh` | Mac (Apple Silicon、Rosetta) と Linux arm64 (binfmt) | `tools/chromatic/container` を PATH に足すと包み (`gw_sh`) が効く。Mac は Apple container (`--arch amd64 --rosetta`)、Linux は docker か podman (`CHROMATIC_CONTAINER`)。image `r2p2-gowin`、volume `gowin` (`/opt/gowin`)。配布物の展開は `tools/chromatic/container/install.sh <dir>` |
| QEMU の Linux VM | ライセンスが MAC に紐づき、Apple container で MAC を固定できない時 | `GOWIN_HOST=<ssh 先>` で rsync して回す。QEMU は `-nic user,mac=<固定の MAC>` |

**ライセンス (順番が大事):**

1. Claude が固定する MAC を決める (locally administered の `02:xx:...`)
2. Apple container でその MAC を固定できるかを確かめる (docker / podman は `--mac-address`、`GOWIN_MAC` で渡す)。駄目なら QEMU に落とす
3. 人に「この MAC で `.lic` を申請」と頼む (node-lock なら MAC を後から変えると取り直しになる)
4. `.lic` は `GOWIN_LICENSE=<path>` で渡す (dir を読み取り専用で載せる)。License Server なら `GOWIN_LICENSE_SERVER=<port>@<host>`。image の入口 `gowin-run` が `IDE/bin/gwlicense.ini` に書く (Gowin 1.9.12.04 の Linux 版で通った)

USB は container に渡さない。板に触るもの (detect、flash、backup) はホストで動かす。

### C0 の確かめる順

1. `openFPGALoader --list-cables` に `gwu2x` があるか (`rake chromatic:doctor`)。無ければ v1.2.0 をソースから build する (Mac に入れる許可を人に取る)
2. `rake chromatic:detect` が `0x1281b`。駄目なら openFPGALoader の GWU2X 対応を疑う (ケーブルより先に)
3. `rake chromatic:backup` で出荷時の ESP32 を吸い出す (書かない)
4. MR Updater で公式の最新に更新 (人)
5. もう一度 `rake chromatic:backup` (更新後の像)
6. Gowin とライセンスを通す (上の順)。`rake chromatic:build:official` で公式 v18.14 を合成し、使用量と Fmax を記録する。報告の読み取りを実物で直す
7. カートリッジを挿す (無いとゲームが動かず画面は白いまま、top.v 453〜458 行)。`rake chromatic:build:marked` → `rake chromatic:flash:sram` → `rake chromatic:fwversion` の `fpga` が 18.13。ゲームが動くのを目視 (付属のカートリッジは `Press 'A' for your instructions` で A を押すと画面が進む)
8. スイッチ off → USB を抜く → 数秒 → 入れ直す。`rake chromatic:fwversion` の `fpga` が 18.14 に戻る (USB を抜かずに戻るかも記録する)

### C0-m: mruby 4.1 系に固定し直す

| 変える意味 | 確かめ |
|---|---|
| **コーパスと ROM の mrbc は host の oracle と同じ picoruby の mruby-compiler2 (b7be599、`rake fpga:picoruby` が build する)。** brief は mruby 4.1.1 の tag の mrbc だったが、試すと oracle と compiler が分かれて意味が変わった (素の raise が `$!` を上げ直さない、test/t の 2 file を compile できない、41 本の命令列が全部違う)。user が compiler2 に決めた (2026-12-16)。mruby 4.1.1 の tag は porting-kit の照合にだけ使った | `rake fpga:corpus` で作り直し、`docs/fpga-opcodes.md` と乖離表に命令の出現の変化を書く。`rake fpga:rite:check`、`fpga:test`、`test:fpga`、`fpga:v2:pins` が green |
| picoruby を commit で固定する (`PICORUBY_REF` の既定を 222e523 に)。oracle が日ごとに動かないように | `rake setup` の後の HEAD |
| `posix-board-clock.patch` / `posix-board-gpio.patch` を picoruby の mruby の `task_hal.c` に作り直す (意味は同じ) | `rake fpga:picoruby` が通り、`fpga:rite:check` のピンの列が前と同じ |
| 乖離表の正本は picoruby 222e523 の mruby 375c30b + compiler2 b7be599。firmware の `# C:` もこの tree を指す。上流の改名と新しい C (raise の cause、const_get の inherit、frozen の to_s、bounded の hash、load.c の nlocals) は写した (D110〜D113 が写していない所) | 乖離表の行。`rake fpga:v2:accept` の範囲内の数が減らない |
| 一度きりの照合: 4.1.1 の `bin/mruby` でコーパスと porting-kit の fixture を走らせて picoruby の出力と比べ、`mrbc -v` の dump を 4.1.1 の mrbc と compiler2 で比べる。常設の 2 本目の oracle にはしない | 照合の表 (この計画の記録に貼る) |
| porting-kit: `fixtures/` (`.mrb` `.dump` `.out`) と `dataset/opcodes.jsonl` を物差しに使う。基準は 4.1.0-rc2 なので 4.1.1 で mrbc し直して違う所を記録。`mrbtest/` は `fpga:v2:accept` (mruby の test/t を assert ごと) と重なるので取り込まない。`stages.md` は反復の順の参考に読む | 同上 |

### 人に頼む物 (1 回でまとめて頼む)

Mac の Claude Code では、ブラウザが要る作業 (配布物を落とす、申請の form、上流のページを読む) は Claude が Claude in Chrome で進める (skill `r2p2-chromatic` の 5.)。人はログインと送信の承認だけ。


| 物 | 理由 |
|---|---|
| Mac に入れる許可: openFPGALoader (v1.2.0、gwu2x 入り。brew の版が gwu2x を持たなければソースから) と esptool | Mac をクリーンに保つ規律の例外 |
| 板を USB でつなぎ、電源スイッチ on (単3電池か USB 給電。Power Core は使わない) | detect と backup |
| MR Updater で公式の最新に更新 (出荷時の ESP32 を吸い出した後) | 戻す道の起点を最新にする |
| Gowin のサイトへのログイン。Linux 版 1.9.12.04 は Claude が Claude in Chrome で落として `tmp/gowin-installer/` に置く | 配布はログインが要る |
| ライセンスの申請の送信の承認と `.lic` の保存 (`tmp/gowin-license/`)。申請の form は Claude が Claude in Chrome で、Claude の決めた MAC で埋める | node-lock。個人の情報は人が確かめる |
| カートリッジを挿し、SRAM 版 (18.13) でゲームが動くかの目視。電源断と USB 抜き | 完了の線引きは実機。版は Claude が `chromatic:fwversion` で読む |
| (任意) 外部 flash の読み出し (書かない) の承認 | Codex Edition が公開ソースより新しければ、読み出しが唯一の実物になる |

## 資源の予算 (式は 2026-12-17 に user と決め、数は 2026-12-19 の公式 v18.14 の合成で決めた)

関所の正を PERIDOT-Air (Cyclone IV、LE 6,272) から ModRetro Chromatic (GW5A-25) に移した。PERIDOT-Air は R3 (今の Lチカ) で凍結し、`rake fpga:rite:build` の前だけそのコアの割り当て (LE 4,000) を見る。R3 の rite_core は 3,991 LE で、PERIDOT-Air には新しい機能を載せない。

rite_core の予算は「板 × 0.9 − (公式 − EMU)」。EMU は公式の top の `u_emu_system_top` (Gameboy のコア、rite_core と差し替える所)。module ごとの数は合成の報告 (`impl/gwsynthesis/evt1_x2_syn_rsc.xml`) にしか無いので、公式と EMU の両方を合成の数で引く (公式の Logic は合成で 16,137、配置配線の後で 16,234)。

| 資源 | GW5A-25 | 公式 (合成) | EMU (合成) | EMU の外 (BSP ほか) | rite_core の予算 | 今 (yosys 0.33 の synth_gowin) |
|---|---:|---:|---:|---:|---:|---:|
| Logic (LUT + ALU + ROM16) | 23,040 | 16,137 (14,405 + 1,623 + 109) | 7,515 (6,983 + 532 + 0) | 8,622 | 12,114 | 10,258 (LUT 9,167 + ALU 1,091、2026-12-24) |
| Register | 23,595 | 8,525 | 3,598 | 4,927 | 16,308 | 3,137 |
| BSRAM (18 Kbit) | 56 | 44 | 29 | 15 | 35 | 14 (ROM と装置は別。ほかの小さい表は SSRAM 36 個) |
| DSP | 28 (配置配線の単位) | MULTALU27X18 4、MULT12X12 9、MULTADDALU12X12 3 | MULTALU27X18 4、MULT12X12 2 | MULT12X12 7、MULTADDALU12X12 3 | EMU が使う MULTALU27X18 の 4 個 (64bit の乗算) | 0 |
| 段数 (`synth -lut 4` の ltp) | — | — | — | — | 13 (100 MHz の目安) | 9 (部品の中を数えない。Integer の演算器 `rite_int` は 22) |

- 予算は rite_core とデバイス (C2〜C5) の合計で、余白の 1 割は板全体から先に引いてある
- DSP は配置配線の報告 (11.5 / 28) と合成の primitive で単位が違うので、換算せず EMU が空ける primitive の数で持つ
- 参照 v2 (`fpga/v2`) の起動とヒープ (912 KB) は BSRAM (35 × 18 Kbit ≒ 79 KB) に入らない。どこを PSRAM に置くかは v2 の RTL の形を決める時に決める
- yosys 0.33 の `synth_gowin` は GW5A の family を持たず、汎用の Gowin で写す。LUT1 のうち定数 (INIT 00 / 11) と素通し (INIT 10) は、幅の広い mux (MUX2_LUT5) の入力に置かれた残骸なので数えない (rite_core で 2,313 個)。SSRAM (RAM16*) は LUT の場所を使うので別に出す
- 測りの正は Gowin の実合成の報告 (`rake chromatic:report`)。yosys の数は段ごとの目安
- yosys の数は版で変わる。予算は CI の yosys 0.33 (Ubuntu の apt) の数で決めた。Mac の Homebrew の yosys 0.72 では rite_core が LUT 4,417 / FF 1,957 / BSRAM 3 / depth 7 (0.33 は 6,160 / 1,957 / 3 / 6)。Cyclone IV では 0.72 が 1,894 LE、0.33 が 3,991 LE、Quartus の実数が 4,822 LE (2026-12-19)

## L0: 値と整数を Lean で書く

置き場所 `fpga/lean/` (lake、toolchain は `fpga/lean/lean-toolchain` で固定)。rake は `fpga:lean:build` / `fpga:lean:vectors` / `fpga:lean:check`。Lean は Linux ならホストか container、Mac は Apple container (elan と toolchain を volume に、Mac に elan を入れない)。

| 定理 | 使い道 | 証明の道具 |
|---|---|---|
| 32bit × 2 回 + 桁上げの加減算と比較 = 64bit | rite_core の 64bit の Integer の方式 | `bv_decide` |
| `<<` / `>>` (負の数で向きが変わる、入らなければ RangeError) | numeric.c | `bv_decide` か `Int` |
| floor の除算と剰余の恒等式 (`a = b * q + r`、`r` は 0 か `b` と同符号、`abs r < abs b`)、0 除算、MIN / -1 | vm.c `OP_DIV` / numeric.c | 乗算と除算は SAT では終わらない公算が大きいので `Int` 上で証明して `BitVec.toInt` で橋渡しする |
| `+ - *` の桁あふれの判定 = 数学的な結果が 64bit に入らない | RangeError | 同上 |
| 値の表現 (タグ + 64bit) | L1 の前に | 後段 |

ベクトルは `fpga/lean/vectors/int64.txt` に吐き、CRuby の独立な実装と `test:fpga` で突き合わせる。`fpga/tb` の演算器の tb で使うのは 64bit の演算器を作る時 (C6)。`rake fpga:test` に入れるのは L0 の証明が通ってから。

## ライセンスの境界

- rite_core と道具 (`tools/chromatic/`、`fpga/rtl/`、`fpga/lean/`) は MIT のまま。GPL のコードと、その派生 (BSP の写し、合成の報告の抜粋の fixture) は置かない
- chromatic 由来の patch と overlay は `fpga/boards/chromatic/` に置き、そこに `LICENSE` (GPL-3.0) を置く (C1 で作る)
- `.fs` / `.bin` (bitstream) は commit も配布もしない (暗号化 IP 6 本を含み、GPL の対応するソースを揃えられない)。`build/` と `tmp/` は `.gitignore` 済み
- 将来配布するなら、暗号化 IP 6 本 (USB だけでなく BSP の UART の `fixed_point_divider` と `fifo1k` も) の置き換えを反復の頭の表で検討する
- mruby / PicoRuby から写したものは `THIRD_PARTY` に出所と著作権表示

## 記録

| 日付 | 反復 | 記録 |
|---|---|---|
| 2026-12-16 | C0 (cloud) | `rake chromatic:*` と `test:chromatic` (32 件 green)。`chromatic:setup` / `doctor` が cloud で通った。openFPGALoader v1.2.0 を Linux で build し gwu2x と GW5A-25 を確かめた。板と Gowin のものは未 |
| 2026-12-16 | C0-m | picoruby を 222e523 に固定、コーパスの mrbc を mruby 4.1.1 (350774d、`rake fpga:mruby`、`vendor/mruby`) に。`posix-board-clock.patch` を mruby の ticker thread 方式の `task_hal.c` に作り直した (意味は同じ)。`fpga:rite:check` (blink 6 pin change、`blink.pins` 不変)、`fpga:tb` (5 本、Verilator と Icarus)、`fpga:check`、`fpga:v2:pins` は green。命令の種類の増減は無く未対応の命令は出ない (SETGV 856→272、GETGV 237→94、EXCEPT/RAISEIF 310→169 ほか)。4.1.1 の mrbc と compiler2 は 41 本とも命令列が違う (4.1.1 が 1417 少ない、D109)。乖離表 D106〜D109。porting-kit の fixture 15 本は 4.1.1 の mrbc で `.mrb` がバイト一致、`bin/mruby` の出力も 15 本一致 (host picoruby は gem の差で 13 本)。`build_config/fpga-tools.rb` の HEAP を 64 MB に (mml の変換が 16 MB を超えた)。**`test:fpga` は赤**: (1) int64 の文言 (`to_i` と `to_f`)、(2) tasks.rb の oracle が止まらない (board の時計と spin task、未調査)、(3) firmware_test の `# C:` が上流の改名 9 件と presym の場所の移動で落ちる、(4) inventory_test 3 件。(3)(4) は firmware を picoruby master に移す仕事で、C1 の前に片付ける。`fpga:test` は未実行。load.c の irep 拒否、mrc_int、特殊変数の移動の影響は未読 |
| 2026-12-16 | L0 | `fpga/lean` (Lean 4.37.0、Mathlib 無し)。半分ずつの加減算と比較 = 64bit、`+ - *` の桁あふれ = 64bit に入らない、floor の除算と剰余の恒等式、シフトを `sorry` 無しで証明。ベクトル 4500 本を CRuby の独立な実装と `test:fpga` で突き合わせ。`rake fpga:lean:check` green。(後のレビューで `0 % 0` と `x << MIN` の定義が C と違うと分かり直した。下の行)。C を読んで: MIN / -1 は `/` と divmod が RangeError、`%` は 0。`mrb_num_shift(0, 63)` は MIN を返す (呼ぶ側が 0 を先に除く)。Mac の container の包みは未実行 |
| 2026-12-16 | C0-m の続き | host の板のモデルの時計が走っているコードにも時間を与える (16 命令で 1µs、code fetch hook) ようにした。譲らない task (tasks.rb の spin) で host の oracle が止まらなかった不具合は 2026-09-28 の板のモデルから。int64 の文言 (`to_i`)、上流の改名と新しい C を firmware に写し、presym の新しい形と inventory を直した。**コーパスと ROM の mrbc を compiler2 に替えた** (user の決定)。D106〜D109 は消えた (4.1.1 の tag との違いで、正本との違いではない)。D100 を host の時計に合わせて書き直した。Linux の docker で偽の Gowin を使い `chromatic:image` → `install.sh` → `gw_sh` → `build:official` を通し、`--mac-address` で MAC が固定されるのを確かめた |
| 2026-12-16 | C0-m の続き (accept) | compiler2 にして `rake fpga:v2:accept` が全 51 file で回った: 範囲内 891 (下限 756 → 891 に上げた)、host と同じ 597。`rake test:fpga` green |
| 2026-12-16 | L0 の見直し | レビュー (モレ・ムラ・ダブリ) で、`0 % 0` (正しくは ZeroDivisionError) と `x << MIN` (正しくは 0 か -1) の定義が C と違い、CRuby の照合も同じ誤りを写していたと分かった。直した上で、照合を host の PicoRuby (oracle) に替え、10560 行で不一致 0。比較 (`== > >=`)、ADDI 系、ビット演算、halves の `==` を足し、シフトの仕様を 1 本にそろえ、共有の補題を `Lemmas.lean` に 1 回だけ置いた。網羅表と公理は `MrbInt.lean` の頭。`**` と乗除算・シフトの halves は後段 |
| 2026-12-16 | RTL の見直し | レビュー (FPGA の書き方) で rite_core を整理した: 幅を `$clog2` で導出、番号に名前、`proc_t`、繰り返しの式を wire に、状態を動かす macro を `RITE_GOTO_*` に、ROM_BYTES の検査、`rite_ram` の同時読み書きを simulation で x に (使われていないのを確かめた)。ピンの列と命令ごとの trace は前後で同じ。yosys 3,994 → 3,991 LE、depth 6。戻り先の小さい enum は +90 LE で予算 4,000 を超えるので見送り、書き戻しの mux の分割は 1 命令の cycle が増えるので見送り。`rake fpga:test` green (Icarus の peridot_air_top_tb は単独で 14 分) |
| 2026-12-17 | 予算の見直し | 関所の正を GW5A-25 に移した (user)。`rake fpga:synth` は既定で yosys の `synth_gowin` で数え、rite_core は LUT 6,160 / 8,000、FF 1,957、BSRAM 3、depth 6。PERIDOT-Air は R3 で凍結し、`fpga:rite:build` の前だけ LE 4,000 を見る (今 3,991)。C0 で公式の実合成が取れたら予算を決め直す |
| 2026-12-17 | accept の取り戻し | picoruby master で止まっていた hash (0 → 56/58)、kernel (0 → 44/48)、string (0 → 102/104) を直した (inspect の再帰と iv の表の読み直し、`__send__` の alias の再帰、send のキーワード、`h_rehash` の `h_repair`、compare_by_identity、`__check_frozen`、`mrb_obj_as_string` ほか)。accept 全 51 file: 範囲内 889 (string の 2 件を D116 で範囲外に: GC が無く 3.2 億命令でヒープが尽きる。単独では通る)、host と同じ 597 → 802。下限は範囲内 889、host と同じ 802。命令数の上限は 2 億 → 4 億。参照は YJIT で 78.7 万命令/秒。`test:fpga`、`fpga:test` green |
| 2026-12-17 | S6-4 GC と後続 | 参照 v2 の firmware に gc.c の mark & sweep と GC module、iv の枠が無い型の側の表 (giv) を写した (D20 / D21 / D23 / D81 / D89 / D90 / D92 を今ある、D88 / D114 を削除、新しい行 D130〜D135)。AbstractMethodError と autoload も写した。`rake fpga:v2:accept` は 51 file、範囲内 886、host と同じ 845 (下限 802 → 845)。gc 27/27、hash 57/57、kernel 47/47、autoload 20/20、abstractmethoderror 4/4。`rake test:fpga`、`rake fpga:test` (fuzz 300 本で GC 86 回) green |
| 2026-12-18 | S6-4 GC のレビューと stress fuzz | 参照 v2 の GC (e2bca7e) を gc.c / variable.c / khash.h と行ごとに比べた (結論を知らない subagent 2 本)。観測できるバグは無し。乖離表に D136 (write barrier を呼ぶ所は S6-6)、D137 (ref の collecting 中の確保検査)、D138 (MRB_FL_OBJ_SHAPED を立てない)、D139 (nomem_err が NULL の道) を足し、D21 / D24 の文言を直した。`__fpga_gc_each_live_object` を C の is_dead に合わせ、ref の collecting 検査を new_array_fast にも掛けた。`rake fpga:v2:fuzz[count,seed,gc_stress]` を足し、stress 1 (確保ごとに full GC) で seed 1〜4 × 100 本が全部 host と同じ (1 seed 約 75 億命令)。gc_test に stress の test。accept は範囲内 886、host と同じ 845 のまま。`rake test:fpga`、`rake fpga:test` green |
| 2026-12-19 | C0 (Mac、板) | 本体の USB-C を Mac (M 系) に直結。`USB2.0 Hub` の下に `GWU2X` と `Chromatic - Player 01`、CDC は `/dev/cu.usbmodem0123456783` の 1 つ。Homebrew の openFPGALoader v1.2.0 が gwu2x を持つ。`chromatic:detect` は idcode `0x1281b` (0.37 秒)。ESP32 は `ESP32-U4WDH` rev v3.1、flash 4 MB。`chromatic:backup` は 460800 baud で 2 回とも途中 (先頭、0x10a000 の手前、約 24 秒) で `Invalid head of packet (0xBD)`。同じ 460800 baud でも 64 KB は 1.5 秒で読めた。115200 baud に下げて 4 MB を 3 回 (370.3 / 370.5 / 370.2 秒) 読み、3 回とも一致。backup 全体は約 12 分半 (flash_id と 2 回の読み)。Apple container は `--network default,mac=<MAC>` で MAC が固定される (arm64 と amd64 + Rosetta の `eth0`)。cache 済みの image で起動から終了まで 1.14 秒、初回の取得込みで約 7 秒。`chromatic:doctor` 0.48 秒、`test:chromatic` 0.62 秒 (32 件 green)、`rake test` 3.58 秒 (build 済み)。`chromatic:setup` の所要時間は未計測。backup の後、カートリッジ無しで画面は白いまま (user が目視)。RTS で reset して読んだ起動 log は、離してから 0.49 秒で `POWERON_RESET`、1.30 秒で `mcu>` (20 秒の間に再起動なし。8 秒の 1 回目の capture では 2 回起動したが再現せず、理由は未確定)。backup の app は `mcu_fw` 0.13.5 (stackchan-picoruby の `FlashIdentity` で読んだ) |
| 2026-12-19 | C0 (Mac、準備) | Chromatic Firmware Updater (Mac 版 68,759,547 byte、21.72 秒で取得。app は ModRetro Inc. の Developer ID で署名、Notarized) で v4.6 に更新 (user)。更新後の `chromatic:backup` は 747.36 秒 (370.2 / 370.4 秒、2 回一致)、ESP32 の app は 0.13.5 → 0.13.8。Gowin は 1.9.12.03 が配布に無く (404)、user の決定で Linux 版 1.9.12.04 (966,430,263 byte、117.01 秒で取得) を container に install (49.15 秒、2.9 GB)。image に足りない 5 つの library を足して作り直し (148.80 秒)、`gw_sh` はライセンスの確認まで進む (1.48 秒)。ライセンスは Local、Linux、MAC `02-52-32-50-00-01` で申請 (`.lic` は未着)。picoruby を 222e523 に `rake refresh` (5.61 秒)、`fpga:picoruby` 56.69 秒、`rake test` 37.37 秒 (picoruby-test の作り直し込み)。`test:fpga` は Mac で 2 件落ち (oracle の外部 timeout、inventory の host 依存)、直して 0 failures / 7 skips (518.32 秒)。`fpga:rite:check` blink ok (26.22 秒)、`fpga:lean:check` 13,600 本一致 (116.56 秒、初回の toolchain 込み)。Homebrew で yosys 0.72 と sv2v 0.0.13 (15.13 秒)、`fpga:synth[rite_core]` は LUT 4,417 / FF 1,957 / BSRAM 3 / depth 7 (100.07 秒)。`fpga:rite:build` は Quartus Lite が rite_core の elaboration の `$error` を読めず落ち、`` `ifndef SYNTHESIS `` と qsf の `SYNTHESIS=1` で通した: 4,822 LE / 1,893 register / slack 4.006 ns (1,091.66 秒)。`fpga:tb` は Mac の Icarus 13.0 (enum の代入に cast を求める) と Verilator 5.054 (新しい警告で止まる) で 4 本落ち、CI (Ubuntu) は pass。`rake chromatic:fwversion` (ESP32 の console の `fwversion`) を足し、`{"mcu":"v0.13.8","fpga":"18.14","chromatic":"v4.6"}` を 3 回とも読んだ (2.01 秒)。メニューを開いて版を目視する手順はこれに替えた (user の決定) |
| 2026-12-19 | S6-5 / S6-6 の検証 | PR の 8091487 で `rake fpga:v2:stress` と `stress[inc]` (incremental と write barrier) が通った。stress 1 で accept の 11 file が 482/482。小さいヒープ (352 KB) は 787/884 で、落ちたのは全部 NoMemoryError。host も hash・module・string は 1 MB、array・basicobject・range は 4 MB の pool で同じく尽きるので容量の差で、小さいヒープの下限を別に持つことにした (`same_min_small.txt`) |
| 2026-12-19 | S7-2〜S7-5 gem の test | picotest を参照 v2 で走らせ、gem の test を host と test method ごとに比べる `rake fpga:v2:gem_accept` を足した。require・env・machine (uptime_us は板のモデルのタイマー)・base64・mruby-pack の C を写し、json・uri・picooptparse・env・require・midibase・midibase-mml・base64・marshal・yaml の 14 class で範囲内 221 件が全部 host と同じ (下限 221)。範囲外は `gem_scope.tsv` に D 番号 (D30 / D38 / D106 / D111) で置く。乖離表に D106〜D110。起動が約 1,330 万命令・ヒープ 310,848 バイトに増え、命令数の上限を 1,000 万 → 1 億 (accept は 4 億 → 6 億、hash が約 4.2 億)、小さいヒープを 912 KB に。accept 884/884、fuzz 100/100、check、stress、stress[inc] が通った。小さいヒープは 879/884 (違う 5 件は全部 NoMemoryError、下限 879) |
| 2026-12-19 | C0 (Mac、公式の実合成) | `.lic` (Local、MAC `02-52-32-50-00-01`) が届き、`gw_sh` がライセンスを通った (`GOWIN_MAC` を外すと hostid not match)。Gowin 同梱の freetype と Ubuntu の fontconfig の食い違いを `LD_PRELOAD` で避け、上流の `-gen_text_timing_rpt` (1.9.12.04 が知らない唯一の option、値は false) を写した木から除いた。`chromatic:build:official` は 279.00 秒で通り、Logic 16,234 / 23,040、Register 8,525、CLS 10,131 / 11,520、BSRAM 44 / 56、DSP 11.5 / 28、I/O 125 / 191、PLLA 2 / 6。8 つの時計の Fmax は全部制約を満たす (最小の余裕は hclk 22.921 / 16.777 MHz)。報告の読み取りを実物に合わせて直した。予算の決め直し (「23,040 × 0.9 − (公式 − EMU)」) は EMU の数が要るので未 |
| 2026-12-19 | C0 (Mac、SRAM の往復) | `chromatic:build:marked` (版 18.13) は 290.25 秒、Logic 16,201 / 23,040、Register 8,525、CLS 10,210、BSRAM 44、DSP 11.5、8 つの時計の Fmax は全部制約を満たす。書く前の `fwversion` は 18.14 (2.24 秒)、`chromatic:flash:sram` は 1.82〜1.84 秒、書いた後は 18.13 (2.04 秒)。付属のカートリッジは `System Ready` / `Press 'A' for your instructions` を出し、A で説明に進んだ (user が目視。公式でも同じ画面で、このカートリッジにゲームは入っていない)。スイッチ off と USB 抜きで 18.14 に戻った (2 回)。USB を挿したままのスイッチ off → on は起動の画面をやり直すが 18.13 のまま。1 回目の `flash:sram` は USB が外れていて `No USB devices found` (何も書かれない)。最初の build は Claude が PATH から `/usr/local/bin` を落として `container` が見つからず 0.74 秒で落ちた |
| 2026-12-19 | C1 合成 (Mac) | `chromatic:build:rite` は 209.81 秒 (testbench 込み)。全体は Logic 12,389 / 23,040、Register 6,776、CLS 8,734、BSRAM 36、DSP 2 / 28、I/O 125、PLLA 2。`u_emu_system_top` の下 (rite_core と差し替え) は合成で LUT 4,357 + ALU 551、Register 3,001、BSRAM 14 (ROM 4) で、予算 (Logic 12,114、BSRAM 35) に入る。8 つの時計の Fmax は全部制約を満たす (pclk 82.514 / 33.555 MHz)。rite の SystemVerilog は sv2v 無しで Gowin が読み、ROM は `$readmemh` で BSRAM の初期値に入った。公式の sdc の `set_multicycle_path` 2 行が EMU の中の cell を指して pnr を `ERROR (TA2003)` で止めたので、その 2 行を除く。白紙の subagent の敵対的レビューで、板を傷める所は無し。指摘 (reset 中も緑が点く、`POWER_GOOD` を flop を通さず非同期の clear に使う、検査が文字の型だけ、testbench が黙って skip) を直した。`fpga:tb` の 5 本は Mac の Icarus 13 / Verilator 5.054 で落ちていたのを cast などで直し、両方で green (603.05 秒)、CI も pass |
| 2026-12-20 | C1 (Mac、板) | `chromatic:detect` は `0x1281b`。`chromatic:flash:sram` で rite の像を書き (1.80 秒)、`fwversion` は `{"mcu":"v0.13.8","fpga":"18.12","chromatic":"v4.6"}` (5.13 秒)。本体の底面の LED が緑で点滅 (user が目視)。Mac の内蔵カメラ (camera-daemon の burst、8 枚を 250 ms ごと、2.71 秒) の LED の所の切り抜きで、t = 0 / 255 ms 点、502 / 751 ms 消、1000 / 1252 ms 点、1502 / 1753 ms 消。周期 1000 ms、点 500 ms / 消 500 ms で blink.rb と同じ。青と赤はどの枚にも写らない。スイッチ off と USB 抜きで 18.14 に戻った (2.05 秒)。カメラの画角に板は入らないので、user が板を持って向けた |
| 2026-12-19 | S7-6a (cloud) | program を main の task の context で走らせる (`__fpga_vm_exec`、RETURN_IF_TASK_STOPPED を vm.c と同じ所で、D103/D133 を消し D105/D82 を直す、D140/D141 を足す)。accept 884/884、gem_accept 221/221、fuzz 100/100、stress / stress[inc] ok。起動後のヒープ使用は 638,296 B (task の固定の stack と ci で約 320 KB 増、D140) で、SMALL_HEAP を 1,872 KB に付け直し small は 880/884。cloud の Ruby を YJIT 付き 3.3.6 に替え、accept は 1.8 倍速い |
| 2026-12-20 | C2 合成 (Mac) | rite_core に外からの駆動 (`ext_drive` / `ext_level`) と `GPIO#read` (F_READ) を足し、host の板のモデルに `FPGA_BOARD_STIM` を足した。`fpga/rite/button.rb` と `button.stim` (ms 0 で pin 0〜8 を 0、A を 510 / 1510 ms に押し 1250 / 1750 ms に離す) で、`rake fpga:rite:check` は blink 6 行、button 18 行とも host と一致 (79.84 秒)。最初は rtl の緑が 1 ms ずつ遅れた (520 に対し 521): testbench の 1 ms が 20,000 cycle で、起動とループの 1 周目 (button.rb で 20,000 cycle 超) が 1 ms に収まらなかった。testbench の 1 ms を Chromatic の pClk と同じ 33,554 cycle にして揃った。白紙の subagent の敵対的レビューで板を傷める所は無し。指摘 (止まる program の後の刺激を rtl が出さない、同じ ms の刺激の記録の順、`.stim` に無いボタンが 1 (押した) になる) を直し、対照の program 2 本で host と一致を確かめた。`fpga:synth[rite_core]` は gw5a LUT 4,513 (変更前 4,417)、cycloneiv LE 1,893 (変更前 1,894)、どちらも予算内。差し替えの testbench は A で緑が 101 ms に点き 161 ms に消えて PASS、`test:chromatic` 49 runs green。`fpga:tb` の 5 本は Verilator と Icarus の両方で green (16 分 44.57 秒、rite_core_tb の 1 ms が長くなった分 603.05 秒から延びた)。`chromatic:build:rite` は 244.90 秒 (testbench 込み)。全体は Logic 12,412 / 23,040、Register 6,883、CLS 8,741、BSRAM 36、DSP 2、I/O 125、PLLA 2。8 つの時計の Fmax は全部制約を満たす (pclk 77.735 / 33.555 MHz)。netlist に `btn_q` の 9 bit が残る。1 回目の build は Mac の再起動の後で Apple container の service が止まっていて `XPC connection error` で落ち、`container system start` で通った。Claude が `fpga:tb` を走らせている最中に `git stash` で基準を測り、その回を捨てて回し直した。`test:fpga` は `synth_test.rb` の `test_adder_depth_is_the_depth_unit` だけ落ちる (FF 96 が 0。変更前の HEAD でも同じ、Mac の Homebrew の yosys 0.72)。`rake test` green。板ではまだ |
| 2026-12-20 | C2 (Mac、板) | `chromatic:detect` は `0x1281b` (0.61 秒)。`chromatic:flash:sram` で C2 の像を書き (2.01 秒)、`fwversion` は 1 回目が 0.34 秒で読めず、続けた 2 回目で `{"mcu":"v0.13.8","fpga":"18.12","chromatic":"v4.6"}`。A を押す間だけ底面の LED が緑に点き、離すと全部消えた (user が目視)。カメラ (agent-camera の burst、48 枚を 250 ms ごと) は底面の LED と A が画角に入らず判定できなかった。目視のテストは既定で点け、入力で消すか色を変える方が、電源や書き込みの失敗と見分けられる (user の指摘、次の反復から) |
| 2026-12-20 | C3 調査 (公式の画面の経路) | 上流の source を行で読んだ (sim はしていない)。EMU の `gb_lcd_*` は hClk (16.777 MHz、`evt1_x2.sdc` の hclk = exclk/2) の領域で、Game Boy の core は hClk の 4 clock に 1 回の `ce` (1 dot) で動き、`lcd_clkena` は 1 clock 幅。1 行 456 dot、1 フレーム 154 行 (70,224 dot、16.74 ms)。見える行で mode[1] は mode 2 (80 dot) と mode 3 の間 1、clkena は 160 回。LCD の画素は PSRAM を通らず、`ST7785_panel_master` の line buffer が流れをそのまま受ける (要るのは行ごとに 160 の clkena、フレームごとの vsync の立ち上がり、行ごとの mode[1] の立ち下がり、`LCD_INIT_DONE`)。PSRAM の `0x10000 + 320 n` は frame blend 用の前のフレームだけ。`appear_off` (= `o_emulator_reset` | `POWER_ON_FPGA`) は画素を黒にし背光を消し、`boot_rom_enabled` = 1 は背光の PWM を 0 に保つ (top.v 811 行)。`lcd_on_int` と `lcd_off_overwrite` は top.v で使われない。暗号化 IP は PSRAM へ書く `fifo1k` だけで、画面の経路には無い。`cartridge_ready` はカートリッジの有無に依らない。build に入る video.v は `rtl/EMU/CORE/video.v` (Gameboy_MiSTer の方ではない) |
| 2026-12-20 | C3 合成 1 回目 (Mac) | `LCD.put`、文字の表と font、Game Boy の画素の列、wrapper の結線 (287f64e)。`fpga:rite:check` は blink 6、button 18、lcd 1,332 行が host と一致 (123.72 秒)。画面の testbench のフレームは Ruby の期待の画像と 23,040 画素一致、公式の `ST7785_panel_master` に流しても line buffer が同じ。wrapper の testbench は板と同じ 1 ms で「RITE CORE」のフレームが一致、`test:chromatic` 56 runs green (21.2 秒)。`fpga:tb` 5 本が Verilator と Icarus で green (971.69 秒)。`chromatic:build:rite` は 242.88 秒、全体は Logic 13,367 / 23,040、Register 7,345、BSRAM 44 / 56、DSP 6.5 / 28、8 つの時計の Fmax は全部制約を満たす (pclk 83.512 / 33.555、hclk 76.934 / 16.777 MHz)。rite_core は ROM を 4 KB → 8 KB (起動の像と kernel.rb・gpio.rb で約 3.7 KB、lcd.mrb 1,188 byte)、ivar の枠を 32 → 64 (GPIO 10 個で 32 を超えた)。lcd.rb の設定の間に `sleep_ms 4` を 3 回置いて rtl の ms を host に揃えた (ROM の読み込み約 15.5k cycle、`GPIO.new` 1 個約 3.6k cycle、1 ms は 33,554 cycle)。白紙の subagent の敵対的レビューで板を傷める所は無し。指摘: `appear_off` が 0 になり公式のメニューと明るさの操作が生きる (設計の指針どおりで直さない、MENU は lcd.rb から外す)、`fpga:synth[rite_core]` が既定の 4 KB の ROM で数えていた、vsync の立ち上がりが公式より遅い (0 行目の 5 dot、公式は 153 行目の終わり)。直して 2 回目を回す。CI の host job は `inventory_test` (fpga v2 の表に `LCD.put` が増えた) で落ち、別 session が 29a7e0e で直した |
| 2026-12-20 | C3 合成 2 回目 (Mac) | lcd.rb から MENU を外し (`.stim` の ms 0 の pin 8 は板と同じに残す)、rite_core の `ROM_BYTES` の既定を 8,192 に、vsync を公式と同じ 153 行目の 451 dot で立ち上げ 0 行目の 451 dot で下げる (0 行目の mode[1] より 5 dot 先)。画面の testbench に「vsync は vblank の間に立ち上がる」を足した。`fpga:rite:check` は blink 6、button 18、lcd 1,232 行が host と一致 (118.56 秒)、`test:chromatic` 56 runs green (18.80 秒)。8 KB の ROM で測り直した関所は gw5a LUT 4,756 / 8,000 (FF 1,998)、cycloneiv LE 1,633 / 4,000、M9K 15 / 15。`fpga:tb` は回し直していない (rite_core_tb は `ROM_BYTES` を 8,192 と渡すので既定値の変更が効かない)。`chromatic:build:rite` は 786.68 秒 (1 回目の 242.88 秒より長い、理由は未確認)、Logic 13,240 / 23,040、Register 7,345、BSRAM 44 / 56、DSP 6.5 / 28、8 つの時計の Fmax は全部制約を満たす (pclk 79.4 / 33.6、hclk 75.6 / 16.8 MHz) |
| 2026-12-20 | C3 (Mac、板) | `chromatic:detect` は `0x1281b` (0.40 秒)、`chromatic:flash:sram` で 5b40a2f の像を書き (1.79 秒)、`fwversion` は `{"mcu":"v0.13.8","fpga":"18.12","chromatic":"v4.6"}` (2.06 秒)。LCD に紺の地に白い文字で「RITE CORE」、4 桁の 16 進の数、8 つの「.」が出た。数は約 20 ms に 1 つ (カメラの連続撮影で 3 秒に 152、20 秒に 987)。START を押す間は 5 行目の 4 文字目が「S」、底面の緑の LED は点いたまま (カメラ)。A を押す間は 5 行目の 1 文字目が「A」になり緑が消えた (user が目視、カメラの枚には A を押した所が写らなかった)。1 回目の撮影 (80 枚を 250 ms ごと) はボタンを押していない。カメラは user が本体の画面を Mac の内蔵カメラに向けて持った |
| 2026-12-20 | C3b 調査 (keyword 引数と音の経路) | `PSG::Driver.new` は C の関数でなく mrblib の `driver.rb` (`def initialize(type, **opt)`、`case type when :pwm`、`opt[:left].nil?`、`Driver.select_pwm`)。host の mrbc の出力で、呼ぶ側は `SEND :new n=1\|nk=2`、`initialize` は `ENTER 0x40002` (kdict)、`GETIDX`、`SEND0 :nil?`、`GETCONST Driver`。今の rite_core は SEND の nk を範囲の外とし (`oc[7:4] != 0`)、ENTER は kdict を範囲の外とし (`aspec & 0x801FFE`)、Hash・`GETIDX`・`nil?` を持たない。irep の pool の文字列と catch handler は今も読み飛ばせる (`play_prs` は読むだけで実行しない)。picoruby-psg の音源は AY の回路の写しでなく、22050 Hz で 1 標本ずつ計算する C (`PSG_calc_sample`)。`reset_psg` は 3 つの track を mute で始めるので、鳴らすには `mute(tr, 0)` が要る。rp2040 の port は packet を 1 ms の tick で処理し、posix の port は処理しない (queue の 256 で溢れる)。公式の `aud_system_top_8_16.sv` は `left` / `right` (16 bit) を `-left` にして TLV320 の codec へ 32 bit の frame で直列に出す (gClk は exclk / 4 = 8.388608 MHz、BCLK は gClk / 2、標本は 131,072 Hz、`evt1_x2.sdc` から計算)。ヘッドホンが無い時は (L + R) / 2 をスピーカーへ。音量の値が 0x76 を超えると 0 を送り、`appear_off` の間は `AUD_DIN` が 0 |
| 2026-12-20 | 並行開発の約束 (Mac) | PR #29 (PR #24 を含む) を main に merge した (5adbc00、4a63d08 の CI は host と fpga が green)。cloud と Mac の受け持ち、file の持ち主、両方が頼る約束を CLAUDE.md の「並行開発」に、装置の番地の表を docs/spec.md §10「Chromatic の装置の番地」に書いた。v2 が使う GPIO・時計・乱数の番地はそのままにし、画面 (0x0400_0100) と音 (0x0400_0200〜0x0400_0208) を足した。番地の時刻は v2 と同じ tick (4 ms)。v2 の firmware が rite_core と違い C の関数を mruby ソースコードと MMIO で持つ (板の時計 D160、乱数 D161) ので、2 つの core の食い違いを番地の表で 1 つにする。C3b の書きかけ (git stash、review していない) は装置ごとの port の形なので、bus の形に作り直す。Ruby は CI・cloud・Mac とも `.ruby-version` (4.0.10) にした。Mac の 4.0.10 は YJIT 付きで作り直し、`rake test` は 4 つの suite とも失敗 0 (4.33 秒) |
| 2026-12-19 | S7-7 と merge 後の回帰 (cloud) | S7-7: BINARY の文字列 (String#b、mruby-encoding、pack / base64、D111 を狭め D40 を消す) と板の IO・kernel.rb (`p` が host と同じ、D110 を狭め D150 を足す)。S7-6a と merge した版で fuzz 100/100、gem_accept 223/223、accept 884/884 (YJIT で 26 分)、起動後のヒープ 669,200 B で SMALL_HEAP 1,960 KB の small は 881/884、stress (起動 16.6 億命令) と stress[inc] は全部 ok |
| 2026-12-19 | S7-6b / S7-6c (cloud) | mruby-task の Task の API・Task::Queue・Task#raise・GC.scheduler_driven を写し、D38 を消す (D141 は写さない物だけ、D142 は TaskTest / Fiber を使う task.rb の 50 件、D143 は回るだけの task を待つ 1 件)。accept は test/task.rb・queue.rb・gc_task.rb を足して 54 file、範囲内 976 件が全部 host と同じ。gem_accept 225/225 (midibase-mml 11/11)、small (1,940 KB) 886、fuzz 100/100、stress / stress[inc] ok |
| 2026-12-20 | S7-8 (cloud) | picoruby-time・logger・mruby-random・picotest の Double の C と mruby-sprintf を写す (D107 を消し、D160 板の時計、D161 乱数の MMIO 0x0400_002C、D162 sprintf の float 書式は未)。S7-8 の版で gem_accept 353/353、accept 976/976、small 887、fuzz・check・stress・stress[inc] ok。起動は約 1,562 万命令、ヒープ 704,488 B、SMALL_HEAP 2,064 KB。merge した版の ref_test・softfloat_test は cloud で回し切らず、CI と Mac の側で確かめる |
| 2026-12-20 | C3b 回路と host (cloud) | 番地の表の code の正本 `tools/fpga/mmio.rb` から SV の `rite_mmio_pkg` と v2 の `layout.rb` の `MMIO_*` を取る。rite_core の装置ごとの port を 1 本の bus (`io_addr`、`io_wdata`、`io_we`、`io_rdata`) に替え、`fpga/rtl/rite_mmio.sv` が GPIO の latch・文字の表・音源に振る (GPIO の 1 bit は latch を読んで書き戻す。`GPIO_init` は DIR を先に入力にし、ピンの変化は host と同じ 1 回)。書きかけ (`claude/chromatic-c3b-wip`) から keyword 引数の SEND、kdict、Hash、`GETIDX`、`nil?`、PSG の C の関数、`posix-board-psg.patch`、音源の SV と psg.c との比べ方を取り、lint、非同期の reset、testbench の DUT との競りを直した。driver.rb を mrblib に足すと起動が 1 ms を超え、4 本とも host より 1 ms 遅れた (blink の pin 28 が host 0、rtl 1) ので、rite_core の ms を app (最後の .mrb) の開始から数えるようにした。`fpga:rite:check` は blink 6、button 18、lcd 1,232、psg 58 行が host と一致 (120.92 秒、main の 3 本は 136.86 秒)。`psg_test` は 11 本の書き込みの列で標本の列が psg.c と一致 (12.4 秒)、`test:chromatic` 67 runs green (16.44 秒)。`fpga:tb` 5 本が Verilator と Icarus で green (948.39 秒)。`fpga:synth[rite_core]` は gw5a LUT 6,751 (LUT 5,650 + ALU 1,101) / 8,000、FF 1,986、BSRAM 3 (ROM は blackbox)、depth 6 (89.97 秒。C3 の 4,756 から +1,995、keyword 引数・Hash・bus)。`rake test` green (23.67 秒)。`rake test:fpga` (549.12 秒) は cloud の container の LANG が無く 7 file が US-ASCII で落ち、`LANG=C.UTF-8` で回し直して rite_image_test (C の関数の数の上限を FW 5 bit の 32 に直した) 以外は green。firmware_test の gc_calls 表の 2 行の差は main でも同じ (この反復と関係なし)。ROM の大きさは blink 7,067、button 7,093、lcd 8,026、psg 7,924 バイト (16 KB の ROM、起動の像 601、kernel.rb 599、gpio.rb 2,663、driver.rb 2,987)。Chromatic の testbench は cloud の Verilator 5.020 が知らない `PROCASSINIT` で build できなかったので、知っている版の時だけ flag で渡す。板 (Gowin の合成、BSRAM の数、SRAM に書く、音を聞く) はまだ |
| 2026-12-20 | C3b 合成 (Mac) | 1 回目の `chromatic:build:rite[fpga/rite/psg.rb]` は gw_sh の前の testbench で落ちた (15.60 秒)。PR #34 で ms を app の開始から数えるようにしたのに、`chromatic_rite_emu_tb` は POWER_GOOD をフレームの 40,000 pclk 前に解いて ms ≥ 1 を求めていた。起動 (34,078 pclk) がその余白に入らず、フレームの頭が ms 0 になった。testbench が起動の長さを 1 回測ってから合わせる形に直し、app の前に rite_core が止まれば FAIL にした。不変条件の「音は無音」を「音は rite_core と同じ reset の `chromatic_rite_psg` からだけ」に替えた。この 2 つの検査は `vendor/chromatic_fpga` が無いと skip されるので、cloud では走っていなかったと見ている (未確認)。白紙の subagent の敵対的レビューで blocker は無し (important は testbench の hang の 1 件で、直した)。`test:chromatic` 67 runs green (35.02 秒)。2 回目の build は 304.49 秒 (testbench 込み)。全体は Logic 15,288 / 23,040、Register 8,614、CLS 9,931 / 11,520、BSRAM 44 / 56、DSP 6.5 / 28、I/O 125、PLLA 2。8 つの時計の Fmax は全部制約を満たす (pclk 70.998 / 33.555、hclk 75.844 / 16.777 MHz)。合成の報告の `u_emu_system_top` の下は Logic 6,823 (LUT 6,112 + ALU 711) / 予算 12,114、Register 4,092 / 16,308、BSRAM 20 / 35。内訳は core が LUT 4,884 + ALU 582・Register 3,103・BSRAM 18、psg が LUT 1,097 + ALU 102・Register 814、mmio が LUT 81・Register 128、video が LUT 49 + ALU 27・Register 26・BSRAM 2 |
| 2026-12-21 | C3b (Mac、板) | `chromatic:detect` は `0x1281b` (0.34 秒)。`chromatic:flash:sram` で C3b の像を書き (1.92 秒)、`fwversion` は `{"mcu":"v0.13.8","fpga":"18.12","chromatic":"v4.6"}` (1.89 秒)。スピーカーから音が鳴り続け、画面に `PSG TONE` と `008E` が出た。A を押す間は音が高くなって `006B` になり緑が消え、B を押す間は音が低くなって `00BE` になった (user が耳と目で確かめた)。`rake chromatic:fwversion` は Ruby 4.0.10 に `serialport` gem が無く `LoadError` で落ちた (4.0.10 を YJIT 付きで作り直した時に抜けたと見ている)。gem が入っている rbenv の 4.0.5 の ruby で、同じ script (`tools/pico2w/tmo.rb 30 <ruby> tools/chromatic/fwversion.rb <port>`) を直接回して読んだ |
| 2026-12-21 | C3c 音ゲー (Mac) | `fpga/rite/rhythm.rb` を今の rite_core の限りに合わせて書き直した 3 回: (1) top-level の局所変数が 40 近くで irep の nregs が `NREGS_MAX` 32 を超えた、(2) irep が mrblib 22 と合わせて 38 で `NIREP` 32 を超えた、(3) 全 irep の名前の表が mrblib 183 と合わせて 276 で `NSMAP` 256 を超えた (どれも .mrb を読む所で `RITE_GOTO_PERR`、`error_op` は命令でなく ROM のバイト)。命令は mrbc の dump で rite_core の `opnd_bytes` と突き合わせ、`SSEND0` (引数無しの自分のメソッド) だけ無かったので引数を付けた。`rhythm.stim` で host と rtl が 267 行一致 (38.0 秒)。ステップは 120 ms (20 ms × 6、仕事は 1 ms に収まる)。`chromatic:build:rite[fpga/rite/rhythm.rb]` (`tools/fpga/rake_built.rb` 経由) は 231.68 秒。全体は Logic 15,289 / 23,040、Register 8,614、CLS 10,005 / 11,520、BSRAM 52 / 56、DSP 6.5 / 28、8 つの時計の Fmax は全部制約を満たす (pclk 70.086 / 33.555、hclk 75.994 / 16.777 MHz)。`u_emu_system_top` の下は Logic 6,823、Register 4,092、BSRAM 28 / 35 (core 26)。ROM の中身 (10,445 バイト) が 8 KB を超え、合成が 16 KB の ROM を全部置いたので core の BSRAM が 18 → 26 (psg.rb の ROM は 7.9 KB で上の半分が 0 だった)。`flash:sram` 1.91 秒、`bundle exec rake chromatic:fwversion` は書いた直後の 1 回目が CDC のポート無しで落ち、2 回目で `fpga` 18.12 (2.24 秒)。user が遊んで想定どおりに動いた。難易度は難しい (判定の窓は判定線にいる 120 ms だけで、早押しを数えない) |
| 2026-12-22 | C3d 音ゲーの続き (Mac) | `rhythm.rb`にタイトル画面、2曲目、速さ (NORM 20 ms、FAST 16 msのtick)、判定線の1行手前の早押しを足した。rite_coreは変えない。`mrbc -v`で数えた表は、irep 10 (mrblibと合わせて32 / 32)、名前の対応表71 (mrblibと合わせて254 / 256)、nregsの最大30 / 32、`.mrb` 5,082バイト。`st + 57`はmrbcがADDI (rite_coreに無い) にするので`57 + st`に書いた。`rhythm.stim`は2曲目とFASTを選び、GREAT、早押しのGOOD、遅いGOOD、MISS、違うボタンでMISS、早押しのGREATを押す。hostの行で916、1044、1332、1572、1764、1844 msにそれぞれ出て、早押しで消したノーツのメロディも鳴る。`fpga:rite:hex` 4.92秒 (ほかのappと生成のpackageは変わらず)。`fpga:rite:check`はblink 6、button 18、lcd 1,232、psg 58、rhythm 403行がhostと一致 (197.46秒)。`chromatic:build:rite[fpga/rite/rhythm.rb]`は229.74秒、testbenchはPASS、Logic 15,289 / 23,040、BSRAM 52 / 56、pclkのFmax 70.086 / 33.555 MHz (資源はC3cと同じ。ROMの16 KBを丸ごと置くため)。`chromatic:detect` 0.49秒、`flash:sram` 1.91秒、`chromatic:fwversion`は`fpga` 18.12 (2.19秒)。userが板で遊んで動いた |
| 2026-12-24 | C6a 64bit の Integer、回路と host (cloud) | 演算器 `fpga/rtl/rite_int.sv` は 32bit の加算器 1 つを 2 回使う (加減算と比較 3 cycle、乗算と除算は 1 bit ずつで約 135 cycle)。除算とシフトは L0 で証明した方式、乗算は絶対値の足し込みで L0 の `HalvesMul` (部分積) とは違うので、証明でなくベクトルで確かめた。`rite_int_tb` が `int64.txt` の 7,560 行 (例外の行も) を Verilator と Icarus の両方で一致。rite_core に足した命令: LOADL (整数だけ)、LOADI32、ADDI、SUB、SUBI、ADDILV、SUBILV、MUL、DIV、LE、GT、GE、SETUPVAR。C の関数: Integer#% ^ ~ <<、BasicObject#!=。RangeError と ZeroDivisionError は例外が無いので error で止まる (`rite_core_test`)。`-@` は mruby では mrblib の numeric.rb なので無い (`0 - x` と書く)。host と一致: blink 6、button 18、lcd 1,232、psg 58、rhythm 403、int64 1,472 行。資源は yosys 0.33 で 6,751 → 10,279 LUT。`fpga:synth[rite_core]` の仮の上限 8,000 を、予算 12,114 から 10,500 に決め直した: 装置込みの実測 6,823 (C3b) に増分約 3,500 を足して約 10,400。**Gowin の実合成と板はまだ** (Mac) |
| 2026-12-24 | C6b 表の上限、回路と host (cloud) | rite_core の表を広げた: 名前の対応 256 → 512、irep 32 → 64、子 irep 64 → 128、クラス 32 → 64、メソッド 64 → 128、定数 32 → 64、object 16 → 64、ivar 64 → 128、枠 8 → 16 段、レジスタの窓 64 → 128 本 (1 つの irep の nregs は 32 → 64)。名前の種類は 256 のまま (音ゲーで 143)。`tables.rb` が irep 59、名前 268、nregs 54、枠 11 段、クラス 38 を使って host と一致。`fpga:rite:check` は並べて走り (7 本で 75 秒)、表の使った数も出す。音ゲーは名前 254 / 512、irep 32 / 64 になった。資源は LUT 10,279 → 10,258 (定数との大小比較を bit の検査に書き換えて減らした)、BSRAM 7 → 14、SSRAM 129 → 36。装置込みの実測 (C3b の BSRAM 20) に足すと BSRAM は約 31 / 35 で、ROM を 32 KB にする余地 (+8) は無い。LUT の残りも yosys の数では約 1,700 なので、次に大きい物を足す前に Gowin の実測が要る。`attr_reader` の読み手は、`@` を付けた名前を探す回路が要るのでまだ呼べない。**Gowin の実合成と板はまだ** (Mac) |
