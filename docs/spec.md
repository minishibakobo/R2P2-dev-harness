# 設計仕様

決めた事と、その理由。まだ決めていない事は §10。

## 1. 何を作るのか

bash0C7 が個人で **PicoRuby の装置を作るための知見と rake タスクを集約する** repo。
中心は、実機を焼いて確かめる rake タスクと、実機で踏んだ罠 (§6、§7)。
その上に載せる装置の実例が、**PicoRuby を USB 周辺機器にするライブラリ** (`gems/`) と example (`examples/`)。

最初の実例に USB CDC-MIDI と HID mouse を選んだのは、**USB descriptor の C を変えずに届く**ため。
ライブラリの形、rake の共通の名前、無人で確かめる経路を先に固め、中身は後から差し替える。

| 項目 | 決定 |
|---|---|
| 対象 | Pico 2 W が主。ESP32 (M5Stack Chain DualKey) は、板を触る rake タスクだけ |
| Mac の役 | 相手役と開発機。USB 機器になるのは板の側 |
| USB descriptor | v1 では変えない。ゲームパッドは [issues/gamepad.md](issues/gamepad.md) |
| 上流の repo | 直接は変えない。`vendor/` に取り、置き換えずに上に載せる |
| 完了の線引き | 実機で通ること。host のテストだけでは完了としない |

## 2. ライブラリの形

初期化・メインループ・片付けにメソッドがあり、具体の処理はブロックで渡す。

```ruby
require "usb/peripheral/cdc_midi"

USB::Peripheral::CDCMIDI.new(idle_ms: 0).run do |dev|
  note = 60

  dev.setup do
    puts "USB MIDI connected"
  end

  dev.tick do |d|
    d.note_on(0, note, 100)
    d.wait(180)
    d.note_off(0, note)
    note = 72 <= note ? 60 : note + 1
  end

  dev.teardown do
    # 既定の後始末のあとに呼ばれる
  end
end
```

状態は呼び出し側の local 変数に置く。`instance_eval` はしない: device の ivar と app の状態が同じ名前空間に入ると、
ライブラリが ivar を 1 つ足しただけで app が壊れる。

ライブラリが引き受けるもの:

| 項目 | 中身 | 実体 |
|---|---|---|
| 接続待ち | `connected?` が真になるまで待つ | `#wait_for_connection` |
| USB task の駆動 | `Machine.tud_task` を回す | `#pump` |
| 切断の検出 | `connected?` が偽になったら tick を止め、再接続を待つ | `#session` |
| 例外 | tick が raise しても、後始末と teardown を通してから投げ直す | `#session` の `ensure` |
| 後始末 | host に残した状態を戻す | `#restore_host_state` |
| 待つ | app が待つ時の入口。1ms 刻みで `#pump` を挟む | `#wait` |

subclass が実装するのは `#connected?` と `#restore_host_state` の 2 つ。`#pump` と `#idle` は、テストで差し替える下回り。

**`#wait` は keep-alive ではない。** Pico 2 W では `tud_task()` を `usb_pump_worker()` が単独で持ち、1ms の alarm が毎回起こすので、
app が素で眠っていても USB は止まらない。`#wait` を置くのは、待ちの入口を 1 つにし、`tud_task` の持ち主が違う port へ移す時に 1 か所だけ直せばよくするため。

### teardown は要る

USB は host 主導なので、デバイスの側から畳む手続きは無い。要るのは、host に残した状態を戻すため:
MIDI なら鳴らしっぱなしの note、HID なら押しっぱなしのボタン。ライブラリが既定の後始末を持つので、app が何も書かなくても残らない。

**Ctrl-C では走らない。** `ensure` が守るのは、tick の中で例外が起きた時だけ。R2P2 の shell の Ctrl-C は、`picoruby-sandbox` が
app の task を外から止めるので、Ruby の `ensure` を通らない。`rake rp2040:run` などが送る Ctrl-C も同じで、押しっぱなしのボタンや note が host に残り得る。
直すには全 app の Ctrl-C の挙動を変えるので、この repo では扱わない。

## 3. 置き場所と取り込ませ方

```
gems/picoruby-usb-peripheral/             器。依存なし
gems/picoruby-usb-peripheral-cdc-midi/    CDC-MIDI の結線
gems/picoruby-usb-peripheral-hid-mouse/   HID mouse の結線
gems/picoruby-ble-dev-bridge/             BLE の REPL と DFU の切り分け (issues/ble-dev-bridge.md)
examples/rp2040/                          example
build_config/                             上流の build_config に gems/ を足す
firmware-patches/                         上流にまだ入っていない直し
rakelib/、tools/                          rake タスクと道具 (CRuby)
vendor/                                   rake setup が置く。commit しない
```

- **器と結線は別の gem。** 器に MIDI の依存を持たせると、HID だけの build にも MIDI が付いてくる
- **上流の build_config は複製しない。** `load` して `conf.gem gemdir:` を足す。複製すると、上流の変更に追従できず静かに古くなる
- 上流の `rake test:gems:picoruby` は `gemdir:` の gem を拾わないので、picotest を回すのはこの repo (§5)
- 上流の r2p2 の task は build_config の path を自分で決める。`--rakelibdir build_config/r2p2_rakelib` で、その method を差し替える

**`vendor/` は、決めた commit に `firmware-patches/` を当てた形で置く** (`tools/common/pinned_checkout.rb`)。
同じ版なら触らない。手の変更か、人が作った checkout なら、上書きせずに止まる。
`vendor/picoruby` を直に編集して試すのはよい (指紋に入るので作り直される)。残す変更は `firmware-patches/` に移す。

## 4. rake

ターゲットが増えても、同じ名前で同じことが起きる。

| タスク | 意味 |
|---|---|
| `rake setup` | `vendor/picoruby` を `picoruby.lock` の版にする。ほかの task も最初に回す |
| `rake host_tools` | host の PicoRuby (picotest の VM と、板へ送る `.mrb` を作る mrbc) |
| `rake test` | 板無しの速い検査。`test:lint` / `test:tools` / `test:host` / `test:mruby` |
| `rake check` | `rake test` と、2 つの板の firmware、ESP32 の QEMU を並べて回す。板無しで確かめられるのはここまで |
| `rake clean` | build した物を捨てる |
| `rake <target>:build` / `flash` | firmware を作る / 焼く |
| `rake <target>:upload[src,dst]` | `.rb` を `.mrb` にして送る (`HARNESS_SEND_RB=1` ならそのまま) |
| `rake <target>:run[app,secs]` | 送って走らせ、ログを取る |
| `rake <target>:reboot` | 再起動する |
| `rake rp2040:verify` | build → flash → run → 判定。**判定する相手役が無いので、理由を言って落ちる** |

- 出来ない事は、黙って通さずに落とす。「実機の task が無い」が「実機は要らない」に読み替えられると、完了の線引きが消えるため
- **Rakefile は picorake (PicoRuby で動く rake) でも動かす。** command は shell の文字列にせず引数に分け、gem が要る物は CRuby の子 process で走らせる

### 再 build は、入力の中身が変わった時だけ

上流の build は mtime しか見ない。取り直した木は前の `.o` より古いことがあり、何も compile せずに「成功した」と言う。
compiler が変わっても作り直さない所や、`libmruby.a` が変わっても link し直さない所 (Pico 2 W の CMake) もある。
そこで build の前に、入力の中身の指紋を取る (`tools/common/build_inputs.rb`):
木の commit と手の変更、patch、build_config、gem、compiler の版と header、結果を変える環境変数、できた物の digest。

- 前と同じなら省く
- 同じ顔ぶれの file の中身だけが違えば、続きから build する。Pico 2 W の `.bin` は、一から作った物と byte 単位で同じになる
- ほかの違いなら、前の出力を捨てて作り直す。compile は ccache が引き受ける (Mac の host には無い)

host の build は `build/host/<platform>/` に置く。Mac の host と container は同じ harness を見るので、分けないと互いの実行 file を起動しようとする。
取った commit、archive、ESP-IDF は `~/.cache/r2p2-dev-harness/` に残し、worktree の間で使い回す。消してもよい。

## 5. テスト

**2 層。実機で通って初めて完了。** 実機が無い環境では、その旨を書いて完了とは言わない。

- **host の層 (`rake check`):** C に依らない所。C の向こう側 (`USB::CDC._midi_write` など) は、テストで差し替える
- **実機の層:** 板に焼き、Mac を相手役にして、両側のログで判定する

### 何を、どの層で守るか

1 つの振る舞いは、それを見られる一番安い層で 1 回だけ守る。足す時はこの表で空きを探す。

| 振る舞い | 層 |
|---|---|
| Ruby の書き間違い | `test:lint` (RuboCop の Lint だけ) |
| 入力が変われば作り直し、同じなら省く | `tools/common/build_inputs_test.rb` |
| `vendor/` が決めた commit と patch になる。人の checkout と手の変更は壊さない | `tools/common/pinned_checkout_test.rb` |
| 板の lock (待ち、再入、持ち主の死、例外) | `tools/common/device_lock_test.rb` |
| 板の port を製品名で選ぶ | `tools/common/board_port_test.rb` |
| 止めた command の子を残さない | `tools/common/process_group_test.rb` |
| 時間切れで process group ごと止める。signal で死んだ command を成功にしない | `tools/pico2w/tmo_test.rb` |
| 端末の問い合わせに答え、prompt を雑音と見分ける | `tools/common/term_test.rb` |
| shell の生死 (Pico 2 W) | `tools/pico2w/shell_ok_test.rb` (pty) |
| 起動の状態の判定 | `tools/pico2w/boot_state_test.rb` |
| PicoModem の frame と、file が欠けずに届くこと | `tools/common/picomodem_test.rb` |
| 板へ送る物の選び方 | `tools/common/mrbc_test.rb` |
| container の mount、環境変数、作り直しの条件 | `tools/container/*_test.rb` |
| UART から script の出力だけを取り出す。panic、版の食い違い | `tools/esp32/qemu_board_test.rb` |
| QEMU の起動の合否 | `tools/esp32/qemu_verdict_test.rb` |
| 器の順番、切断、例外でも片付ける | `gems/picoruby-usb-peripheral/test` |
| host に残した note とボタンを戻す | 結線の gem の `restore_host_state` の test (呼ばれることは器の test が守る) |
| REPL の行と DFU の切り分け | `gems/picoruby-ble-dev-bridge/test` |
| mruby のソースコードが compile できる | `test:mruby` (example と板に置く script)。gem は host の build |
| firmware が build でき、ESP32 が shell まで起動する | `rake check` |
| 板での `exit`、例外、`require`、引数 | `esp32:qemu:check` |

- どの検査も、数えた物が 0 件なら落とす。picotest も minitest も、1 件も走らなければ成功で終わるため
- picotest は test file をまず CRuby で load する。USB の定数に触る fake は、method の中で `Class.new` する
- **守れていない所:** `rp2040:flash` / `reboot` の手順、ESP32 の `shell_ok.rb` と reset (実機でだけ確かめられる)、Mac の container の中の `qemu_vm`、`gems/*/sig/`

### 実機での確認

PicoRuby 4.1.0 (09dbb9d) と R2P2-ESP32 bdb575a の firmware で見た結果。

| | Pico 2 W | DualKey (ESP32) |
|---|---|---|
| build | 通る | 通る |
| BOOTSEL を押さない flash | 通した (52 秒)。shell が動いている板を `Machine.reboot(bootloader: true)` で落とした。app が走っている時は**未確認** | — |
| flash | BOOTSEL の板にも通した | 上流の firmware を esp_flash で通した。全部 (24 秒) と、app だけ (18 秒。`/home` は残った) |
| upload / run / reboot | 通した | 通した。reset から shell まで約 4 秒 |
| 同じ製品名の板を 2 枚挿すと止まる | **未確認** | **未確認** |
| HID mouse (`bootsel_click.rb`) | 60 秒・10 回の押下の全部で press と release が対で出て、Mac でクリックが効き、押している間は LED が点いた。最長 5 秒の長押しは、4.1.0 より前の firmware で、Mac が長押しとして扱わなかった (原因は未調査) | — |
| CDC-MIDI (`midi_scale.rb`) | **未確認** | — |
| BLE の REPL と DFU (`ble_dev_bridge.rb`) | **未確認** | — |

CDC-MIDI は 3 本目の CDC に MIDI のバイト列を流す。Mac からは MIDI 機器でなくシリアルポートに見えるので、受信はそのポートを読む。
判定は、送った event が届くことと、teardown の後に note が残らないこと。
mouse のインタフェースは app に関わらず列挙されるので、列挙は判定に使えない。

## 6. Pico 2 W を無人で触る

人にしか頼めないのは 3 つ:

1. **bootloader へ落ちる口の無い firmware からの書き込み。** USB を抜き、BOOTSEL を押したまま挿し、離す。初回と、PicoRuby が 2026-12-24 より前の時だけ
2. **固まった (wedge した) 板の USB の抜き差し**
3. Mac の Bluetooth の許可 (BLE を使う時)

### flash

R2P2 は VID 0x16c0 で reset interface を持たない。picotool は動作中の板を列挙できず、`picotool reboot` も 1200-baud touch も効かない。
BOOTSEL の間は ROM の bootloader なので picotool から見える。そこで `Machine.reboot(bootloader: true)` を板の上の script から呼ぶ。`rake rp2040:flash` の手順:

1. `picotool info` が通れば、すでに BOOTSEL (中断した run が置き去りにした)
2. `usbboot_app.rb` を送って走らせる。port が落ちるのは正常
3. 30 秒で BOOTSEL に来なければ、shell が答えるなら人に BOOTSEL を頼み、答えないなら wedge として抜き差しを促して落ちる
4. `picotool load -x`。`/Volumes/RP2350` への `cp` は、マウントが終わる前に走ると `Device not configured` で落ちるので使わない
5. 起動の状態を `boot_state.rb` で判定する。app が上がっていれば止めない。列挙から shell まで約 4 秒、WiFi の自動接続が時間切れになる板では約 14 秒かかるので、30 秒まで待つ

### 罠

- **ポートを `/dev/cu.usbmodem*` の glob で選ばない。** 挿し直すと名前が変わり、もう 1 種類の板と取り違える。`ioreg` の製品名で引く (`tools/common/board_port.rb`)
- **shell は入力を Ruby として評価しない。** script を `/home/` に置いて、その path を打つ
- **行エディタは端末へ `\e[6n` と `\e[5n` を問い合わせ、返事まで打鍵を捨てる。** 答えないと command 行が黙って消え、prompt だけが返る (`tools/common/term.rb`)
- **wedge した板への serial の open は macOS で返らず、SIGTERM も効かない。** `tmo.rb` が process group ごと SIGKILL する
- **shell の生存は `$>` で見る。** 固まる板も起動の banner は出す
- **起動時に app が自動で走る。** `/home/app.mrb` → `/home/app.rb` → DFU の順。その間 shell は黙り、Ctrl-C で app が止まって `$>` が出る。
  `/home` は firmware を焼き直しても残るので、固まる app を置くと毎回の起動で固まる
- **マスストレージは出ない。** file の転送は PicoModem だけ
- **DTR/RTS では reset されない。** ESP32 用の `Deploy::Picomodem.upload` を使うと、起動の banner を待って時間切れになる
- **起動時の compiler の heap。** heap 396 KB に compiler の確保が収まらないと、`Loading /etc/init.d/r2p2...` で毎回止まり、CDC は列挙されたまま open が返らない。
  上流の build_config が `PM_ARENA_INITIAL_SIZE=2048` で抑えている。この症状が出たら、さらに小さくする

### 板の lock

serial や USB を開く物は、板の種類ごとの lock で排他する (`tools/common/device_lock.rb`)。2 つの session が同じ板を開くと、互いの読み取りを壊し、wedge に見える。

- 場所は `~/.cache/r2p2-device-locks/<target>.lock/` (`R2P2_DEVICE_LOCK_DIR` で変えられる)。one-chip-mruby も同じ場所を使う
- **排他にする:** upload / run / reboot / flash / reset と、読むだけの `shell_ok.rb` / `boot_state.rb`。**しない:** build、host のテスト、QEMU、`ioreg`、別の種類の板
- rake は command の全体で持つ。中で呼ぶ道具も自分で取るが、持ち主の pid を環境変数で受け取って通る
- `DEVICE_LOCK_WAIT` 秒 (既定 600) 待って失敗する。持ち主が死んでいれば奪う
- 同じ製品名の板が 2 枚見えたら、選ばずに止まる (`board_port.rb`)。ESP32-S3 の板は、DualKey も CoreS3 も同じ製品名になる

## 7. ESP32 の罠

対象は M5Stack Chain DualKey (ESP32-S3、PSRAM 無し)、VM は mruby。firmware は上流の `picoruby/R2P2-ESP32` で、
版は `tools/esp32/pins.rb`。ESP-IDF は R2P2-ESP32 が決めている版 (`docker/Dockerfile`) に合わせ、違えば `rake esp32:setup` が止まる。

- **console は USB Serial/JTAG にする。** DualKey に UART0 の配線は無い。既定 (console = UART0) のままだと、出力は USB に写って正常に見えるのに、入力だけが届かない。
  上流の `sdkconfigs/usb_console` を渡し、できた `sdkconfig` に入ったことを確かめる (`tools/esp32/sdkconfig.rb`)
- **`$>` は boot log の雑音にも偶然出る。** shell の banner より後に届いた分だけを見る
- **port を開くだけでは reset されない。** RTS のパルスが要る (`tools/esp32/reset.rb`)。その後 USB CDC は 0.5〜2 秒で再列挙されるので、開き直す
- **短い間に reset を何十回も繰り返すと、無応答になることがある。** 復旧は USB の抜き差し
- **heap が小さい** (172 KB)。1.4〜2.3 KB の `.rb` を送って板の上で compile すると `NoMemoryError` で落ちた。同じ script を `.mrb` にすれば走る。`upload` / `run` が `.mrb` にして送るのはこのため (Pico 2 W も同じ)
- **gem の組み合わせで、起動直後に Core 1 が panic して boot loop になることがある。** `ws2812` (picoruby-rmt) を入れた構成で、`main_task: Returned from app_main()` の直後に毎回起きた。
  その gem を外すか `PICORB_TASK_STACK_SIZE=16384` (既定 8192) で消えたが、原因は分かっていない。焼く前に `rake esp32:build` の QEMU の起動で見つけられる
- **`rake esp32:flash` も `/home` を消すことがある。** app だけを書くのは、ほかの image と port が前回と同じ時だけ。控えは `vendor/R2P2-ESP32/build/flashed_images.json` で、無ければ storage まで全部書く
- **前の firmware の板に全部を書いて数回 reset した後、何も出さなくなったことが 1 回ある。** port は見えたまま、boot log も出ず、開き直しても同じだった。USB の抜き差しで戻り、その後の flash と reset では再現していない。原因は分かっていない
- `/home/app.mrb` が残って転送が失敗する時は [faq.md](faq.md)

## 8. Mac の container

Mac に ESP-IDF も arm-none-eabi も入れない。Apple Container の常駐コンテナ `r2p2-dev-harness` で build する。使い方は skill `r2p2-container`。

- **派生 image は作らない。** `espressif/idf` は圧縮で 4.4 GB、展開で 9 GB あり、image ごとに展開した物を持つ。base から 1 つ作り、足りない物だけ `container/provision.sh` で入れる
- **`container image pull` は使わない。** 3 GB の layer の途中で止まり、再試行は最初からになる。`rake container:image` は blob ごとに途中から取り直せる
- 空きが `CONTAINER_MIN_FREE_GB` (既定 20) 未満なら、入れる前に止まる。`container system df` の reclaimable は当てにならない (67 個消して空いたのは 1 GB)
- **mount は host と同じ絶対 path。** worktree の `.git` は元の clone を絶対 path で指すため。picoruby の tree を重ねる時は、その git dir も張る
- 重ねた tree の中では `git status` が通らない (入れ子の submodule の gitdir が相対 path)。tree 自身の path で見る
- 環境変数は許可リスト (`tools/container/run_args.rb`) の物だけが渡る。`PATH` を渡すと toolchain が壊れ、token も漏れる
- base image に `LANG` は無く、Ruby は 3.2。`LANG=C.UTF-8` を渡し、Ruby は host と同じ版を入れる

## 9. QEMU で ESP32 の Ruby を走らせる

板無しに、ESP32-S3 の PicoRuby を QEMU で動かす。`tools/esp32/qemu_vm SCRIPT [ARGS]` は `picoruby` command と同じ形で、picoruby-selfhost の `pico --vm esp32` が使う。
板の firmware と版は同じで、PSRAM と console の構成が違う。

- **約束:** `RUBYLIB` の directory と `PICO_PICOTEST` を板の同じ絶対 path に写す。`PICO_*` と `RUBY` は板の `ENV` に入る。stdout は script の出力だけ。
  終了コードは `exit` の値、例外と panic は 1、時間切れは 124 (`QEMU_VM_TIMEOUT` 秒、既定 120)。`PICO_PICORUBY_REVISION` が firmware の commit と違えば、起動せずに 1
- **build 済みの firmware を commit してある** (`tools/esp32/firmware/<入力の指紋>.tar.xz`)。cloud の setup を 5 分に収めるため。超えると、環境が保存されずに session ごとにやり直しになる
- **Mac:** x86_64 の image `r2p2-esp32-qemu` を Rosetta で動かす。入口が sh なのは、`pico` の project の中では `ruby` が PicoRuby を指すため
- `.rb` は bytecode にして、名前は `.rb` のまま置く。板の `load` と `require` は中身で見分ける。source のままだと、compiler が heap を食う
- **PSRAM 付き。** 172 KB の heap では picorake を読み込み切れない。ここで通っても、DualKey の heap に収まるとは限らない
- 同時に走らせる QEMU は、host のコア数の半分まで。1 台が 2 コアを使う
- 取る先は GitHub、PyPI、Ubuntu の apt だけ (`espressif.com` は使わない)。littlefs は `components/` に置き、registry へ取りに行かせない
- **板で動かない書き方:** `File.join`、`File.delete`、`Dir[]`、`Dir.children` が無い (`File.unlink`、`Dir.open` を使う)。`Dir.glob` は今いる directory しか見ない。`$stderr` は stdout と同じ UART に出る
- **分からない事:** BLE、Wi-Fi、USB、GPIO などの周辺、速さ、DualKey の heap
- **起動中に panic したことが 1 回ある** (flash の mount 中、ほかの build が CPU を使い切っている時)。同じ形で 84 回起動して再現せず、原因は分かっていない。やり直して隠さず、panic の全文を出す

## 10. 決めていない事

- **wedge した板の電源を、人の手なしで入れ直す手段。** USB hub の給電の制御 (`uhubctl`)、外部リレー、firmware の watchdog のどれか。
  app が固まる類は `Watchdog.enable(8000)` と `Watchdog.feed` で戻った。CDC ごと固まった板は抜き差ししか効かず、Mac の port ごとの給電の制御はできなかった
- CDC-MIDI を判定する相手役 (`rake rp2040:verify`)
