# v1 設計仕様

R2P2-dev-harness が v1 で作るものの仕様。決定済みの事項だけを書く。
未決のものは末尾の「未決」に集める。

## 1. 何を作るのか

bash0C7 が個人で **PicoRuby の装置を作るための知見と rake タスクを集約する** repo。
中心は実機を焼いて検証する rake タスクと、実機で踏んだ罠 (§4, §6)。
その上に載せる装置の実例のひとつが、**PicoRuby を USB 周辺機器にするライブラリ** (`gems/`) と example (`examples/`)。

USB 周辺機器のライブラリの第1積荷は USB CDC-MIDI。これは「MIDI がやりたい」からではなく、
**descriptor の C 変更を伴わない USB 経路**だから選んでいる
(根拠は [research/picoruby-usb-survey.md](research/picoruby-usb-survey.md))。
R2P2 の descriptor に元から居る HID の keyboard / mouse / consumer も、そのままなら C に触らずに使える。
USB 機器としての実機の動作実績は、そのうち mouse (`gems/picoruby-usb-peripheral-hid-mouse`) で先に作った。
先に器 — ライブラリの形、rake の共通インタフェース、無人検証の経路 — を
C に触らずに固め、中身は後から差し替える。

やりたかった USB HID ゲームコントローラーは v1 では作らない。
課題は [issues/gamepad.md](issues/gamepad.md) にまとめてある。

## 2. ライブラリの形

初期化・メインループ・片付けにそれぞれメソッドがあり、具体の処理はブロックで渡す。
USB 制御としての共通的なことはライブラリ内にカプセル化する。

```ruby
require "usb/peripheral/cdc_midi"

USB::Peripheral::CDCMIDI.new(idle_ms: 0).run do |dev|
  note = 60

  dev.setup do
    puts "USB MIDI connected"
  end

  dev.tick do |d|
    d.note_on(0, note, 100)
    d.idle(180)
    d.note_off(0, note)
    note = 72 <= note ? 60 : note + 1
  end

  dev.teardown do
    # 既定の後始末 (下記) のあとに呼ばれる
  end
end
```

ブロックは device を引数に受け取り、状態は呼び出し側の local 変数に置く。
`instance_eval` はしない — device の ivar とアプリの状態が同じ名前空間に同居すると、
ライブラリが ivar を1つ足しただけでアプリが壊れる。

### ライブラリがカプセル化するもの

アプリ側に書かせないもの。ここが「つど作らなくてよい」の実体になる。

| 項目 | 中身 | 実体 |
|---|---|---|
| 接続待ち | `connected?` が真になるまで待つ。刻みは `connect_poll_ms` | `#wait_for_connection` |
| USB task の駆動 | `Machine.tud_task` を回す責任をループが持つ | `#pump` |
| 切断の検出 | ループ中に `connected?` が偽になったら tick を止め、再接続を待つ | `#session` |
| 例外の扱い | tick が raise しても後始末と teardown を必ず通してから投げ直す | `#session` の `ensure` |
| 後始末 | 下記 | `#restore_host_state` |
| 待つ | USB task を回しながら待つ。アプリが待つときはこれ | `#wait` |

subclass が実装するのは `#connected?` と `#restore_host_state` の2つだけ。
`#pump` と `#idle` は下回りで、テストではここを差し替える。

**アプリが待つときは `#idle` ではなく `#wait` を使う。** `#wait` は 1ms 刻みで
`#pump` を挟みながら待つ。

ただし **rp2040/R2P2 ではこれは keep-alive ではない**。`tud_task()` は
`usb_pump_worker()` が単独で所有し、1ms の alarm handler が毎回 pend し直すので、
アプリが素で眠っていても TinyUSB は服務される。`#pump` で稼げるのは最大 1 tick ぶんの
遅延だけ。`#wait` と `#pump` を置く理由は、長い待ちの入口を1つに決めることと、
tud_task の所有者が違う port へ移すときにそこだけを直せばよくすること。

### 片付け (teardown) は要る

USB デバイスとしての物理的な終了処理は不要 — USB は host 主導で、
デバイス側から detach する手続きは無い。**それでも teardown は要る。**
理由は USB ではなくアプリの状態にある:

- MIDI: 鳴らしっぱなしの note が host 側に残る。All Notes Off が要る
- HID: 押しっぱなしのキー / ボタンが host 側に残る。全解放が要る

つまり teardown の役目は「USB を畳む」ことではなく
**「host に残した状態を戻す」こと**。ライブラリが役ごとの既定の後始末を持ち、
ブロックはその後に走る追加分として扱う。ユーザーが何も書かなくても
stuck note / stuck key は起きない、が既定の挙動。

**ただし R2P2 の Ctrl-C はこの ensure を通さない (issue #14)。**
`#session` の `ensure` が保証するのは tick 内で Ruby の例外が raise された
場合だけ。R2P2 shell の Ctrl-C は `picoruby-sandbox` の `Sandbox#loop` が
`Machine.poll_signal` で拾い、`Sandbox#stop` (mrubyc の `mrbc_terminate_task`)
でアプリの task をスケジューラ層から直接止める — Ruby の
raise/rescue/ensure の unwind を経由しない強制終了である
(`vendor/picoruby/mrbgems/picoruby-sandbox/mrblib/sandbox.rb`,
`src/mrubyc/sandbox.c`)。つまり `rake rp2040:upload` / `run` / `flash` /
`reboot` が `tools/pico2w/interrupt.rb` で送る Ctrl-C を含め、Ctrl-C で
アプリを止めると `restore_host_state` / `teardown` ブロックは走らず、
押しっぱなしのボタンや鳴りっぱなしの note が host に残り得る。
これは既知の制約であり、直すなら vendor/picoruby の task 強制終了の
仕組み自体 (全アプリの Ctrl-C 挙動に影響する) に手を入れる必要があるため、
本 harness の対象外としている。

## 3. 置き場所と取り込ませ方

```
gems/picoruby-usb-peripheral/            器。pure Ruby、依存なし
gems/picoruby-usb-peripheral-cdc-midi/   CDC-MIDI の結線。器 + usb-cdc-midi に依存
gems/picoruby-usb-peripheral-hid-mouse/   HID mouse の結線。器に依存 (usb-hid は firmware 側が持つ)
  mrbgem.rake
  mrblib/
  test/                                  picotest
  sig/
build_config/                            gemdir: で gems/ を指す build_config
rakelib/                                 rake タスク
examples/rp2040/                         example アプリ (.rb)
vendor/picoruby/                         rake が取得する。commit しない
```

**器と結線は別の gem に分ける。** `picoruby-usb-peripheral` は USB の具体を何も知らず、
依存も持たない。MIDI の結線が要る build にだけ
`picoruby-usb-peripheral-cdc-midi` が入る。器の側に MIDI 依存を持たせると、
HID しか使わない build にまで MIDI が付いてくる。

build_config から `conf.gem gemdir: "#{HARNESS_ROOT}/gems/<name>"` で指す。
mruby の build system は `gemdir:` を受け付ける (upstream の `build_config/picoruby-wasm.rb` に前例)。

**build_config は upstream のものを複製しない。** ハーネスの build_config は
upstream の build_config を `load` して、そこへ `conf.gem gemdir:` を足すだけにする。
複製すると upstream の変更に追従できず、静かに古くなる。

**代償が2つある。**

1. upstream の `rake test:gems:picoruby` は `MRUBY_ROOT/mrbgems/picoruby-*` しか
   glob しない (`tasks/picoruby/test.rake` の `collect_gems`)。`gemdir:` で外から差した
   gem は build には乗るが**テストには拾われない**。ホストテストの runner は本 repo が
   自前で持つ (§5)
2. upstream の r2p2 firmware task は build_config の path を
   `build_config/r2p2-<vm>-<board>.rb` と決め打つので、ハーネスの build_config を渡す口が無い。
   `rake rp2040:build` は `--rakelibdir build_config/r2p2_rakelib` を渡し、path を決める method
   (`r2p2_mruby_config`) を差し替える。vendor の file は書き換えない

**`vendor/` は、決めた commit に `firmware-patches/` を当てた形で置く** (`tools/common/pinned_checkout.rb`)。
どの build も同じ木から作り、同じ版なら触らない。手の変更があれば、上書きせずに止まる。

## 4. rake の共通インタフェース

ターゲットが増えても同じ名前で同じことが起きる、を満たす最小集合。

| タスク | 意味 | 状態 |
|---|---|---|
| `rake setup` | `vendor/picoruby` を `picoruby.lock` の版にする。build の task も最初に回す | 実装済み |
| `rake host_tools` | 板無しで使う PicoRuby (picotest の VM と、板へ送る `.mrb` を作る mrbc) を build する | 実装済み |
| `rake test:host` | ホストで picotest を回す。実機不要 | 実装済み |
| `rake test:mruby` | example と板に置く script を picoruby の compiler に通す。実機不要 | 実装済み |
| `rake test:lint` | CRuby で走る code を RuboCop の Lint の規則だけで見る | 実装済み |
| `rake test:tools` | `tools/` の Ruby のテスト。実機不要 | 実装済み |
| `rake test` | 上の4つ | 実装済み |
| `rake check` | `rake test` と、Pico 2 W と ESP32 の firmware、ESP32 の QEMU を並べて回す。**board 無しで確かめられるのはここまで** | 実装済み |
| `rake clean` | build 生成物を捨てる (vendor は残す) | 実装済み |
| `rake <target>:setup` | そのターゲットにだけ要る重い submodule を取る | rp2040 実装済み |
| `rake <target>:build` | firmware / 実行ファイルを作る | rp2040 実装済み。ビルドは通る。compiler の heap 消費は §6 |
| `rake <target>:flash` | 実機へ焼く (§6) | rp2040 実装済み。**Pico 2 W 実機で BOOTSEL 押下なしに通した**。BOOTSEL は patch 無し firmware の時だけ人間 |
| `rake <target>:upload[src,dst]` | `.rb` を mrbc で `.mrb` にして board へ転送する (`HARNESS_SEND_RB=1` でソースのまま。§9) | rp2040 実装済み。Pico 2 W 実機で `.rb` → `.mrb` → 実行まで通した。esp32 も実装済み |
| `rake <target>:run[app,secs]` | 実機でアプリを走らせ、ログを取る | rp2040 実装済み。Pico 2 W 実機で通した |
| `rake <target>:reboot` | board をリブートし、shell が戻るまで待つ | rp2040 実装済み。Pico 2 W 実機で通した |
| `rake <target>:verify` | build → flash → run → **判定**。これが green で完了 | 未実装。判定が無い |

`<target>` は v1 では `rp2040` だけ。**darwin 版の USB 機器は対象外**にした。
Mac は USB 機器になる側ではなく、**相手役と開発機**として使う。

版は `picoruby.lock` (上げ方は CLAUDE.md)。host の build は `build/host/<platform>/` に置く。`vendor/picoruby/build/` は
upstream 自身のテストや Mac の container が使うので、同じ場所に置くと別物の VM に差し替わる。

**未実装のタスクは、黙って通ったふりをせずに落とす。** 何が無くて、代わりに
今は何をするのかを message に書く。実機まで通って初めて完了 (§5) という線引きは、
「実機の task が無い」を「実機は要らない」に読み替えられた瞬間に消える。

`verify` だけが最後まで残っているのは、**判定する相手役がまだ無い**から。
焼いて走らせるところまでは道具が揃っても、Mac 側で「送った event を受け取れたか」を
見る口が無ければ、verify は「落ちなかった」以上の
ことを言えない。それは完了の線引きとしては使えない。

### 再 build は、入力の中身が変わった時だけ

mruby の compile rule は mtime しか見ないので、取り直した tree の方が既存 `.o` より古いと何も再 compile されず、
成功したと言いながら前の archive を使う。上流の build には、compiler が変わっても作り直さない所や、`libmruby.a` が変わっても
link し直さない所 (Pico 2 W の CMake) もある。そこで build の前に入力の中身の指紋を取る (`tools/common/build_inputs.rb`):
木の commit と手の変更、patch、build_config、ハーネスの gem、compiler の版と header、結果を変える環境変数、できた物の digest。

- 前と同じなら build を省く
- 同じ顔ぶれの file の中身だけが違えば、続きから build する。一から作った物と byte 単位で同じになることを Pico 2 W の firmware で確かめてある
- ほかの違いなら、前の出力を捨てて作り直す。compile は ccache が引き受ける (Mac の host には無いので使わない)

取った commit と archive は `~/.cache/r2p2-dev-harness/` に残し、worktree の間で使い回す。消してもよい。

## 5. テストの範囲

**2層。実機まで通って初めて完了。**

### ホスト層 (`rake test:host`, CI に載る)

picotest で回す。対象は C に依存しない部分:

- report map / descriptor の組み立て結果がバイト列として正しいか
- payload の組み立て (MIDI event のエンコード、HID report の bit 詰め)
- setup → tick → teardown の呼ばれ方、切断時の遷移、例外時に teardown が通ること

C の向こう側 (`USB::CDC._midi_write` など) は picotest の stub / mock で差し替える。
upstream の `picoruby-usb-cdc-midi/test/midi_output_test.rb` が
`write_bytes` を subclass で差し替える形を取っているので、これに倣う。

runner は本 repo が持つ (§3 の代償)。といっても upstream の `Picotest::Runner` を
そのまま require して使えるので、持つのは「`build_config/host-test.rb` で host VM を
建てて、gem ごとに Runner を回す」処理だけ。`collect_gems` の代わりは要らない。

**`gems/*/mrbgem.rake` は ASCII だけにする。** `rakelib/test.rake` の
`require_name_of` が `File.read(rake_file)` で読むが、明示 encoding が無いと
Ruby は locale (`LANG`/`LC_ALL`) 依存の default external encoding で読む。
CI やこの harness のような locale が空の環境では US-ASCII になり、**どれか1つの
gem の `mrbgem.rake` に日本語コメントが混ざっているだけで `rake test:host` 全体が
`ArgumentError: invalid byte sequence in US-ASCII` で落ちる** — 落ちた gem 自身の
テストではなく、HARNESS_GEMS 内で先に処理された無関係な gem の出力の後に出るので
原因がわかりにくい。`require_name_of` 側は `encoding: "UTF-8"` を明示して直したが、
`mrbgem.rake` は既存の慣習通り英語のみに保つ (`mrblib/` 側の日本語コメントは対象外)。

### 何を、どの層で守るか

1 つの振る舞いは、それを見られる一番安い層で 1 回だけ守る。足す時はこの表で空きを探し、重ねない。

| 振る舞い | 層 |
|---|---|
| Ruby の書き間違い (未使用、重複、届かない code) | `test:lint` (RuboCop の Lint だけ) |
| 入力が変われば作り直し、同じなら省く。続きから build した時の印 | `tools/common/build_inputs_test.rb` |
| `vendor/` が決めた commit と patch になる。人の checkout と手の変更は壊さない | `tools/common/pinned_checkout_test.rb` |
| 板の lock (待ち、再入、持ち主の死、例外) | `tools/common/device_lock_test.rb` |
| 時間切れで process group ごと止める。signal で死んだ command を成功にしない | `tools/pico2w/tmo_test.rb` |
| shell の生死を prompt で決める。端末の問い合わせに答える | `tools/pico2w/shell_ok_test.rb` (pty)、`tools/common/term_test.rb` |
| 起動の状態の判定 | `tools/pico2w/boot_state_test.rb` |
| PicoModem の frame と、file が欠けずに届くこと | `tools/common/picomodem_test.rb` |
| 板へ送る物の選び方 (`.rb` → `.mrb`) | `tools/common/mrbc_test.rb` |
| container の mount、環境変数、作り直しの条件 | `tools/container/*_test.rb` |
| UART から script の出力だけを取り出す。panic、版の食い違い | `tools/esp32/qemu_board_test.rb` |
| QEMU の起動の合否 | `tools/esp32/qemu_verdict_test.rb` |
| 器の順番 (setup / tick / teardown)、切断、例外でも片付ける | `gems/picoruby-usb-peripheral/test` |
| host に残した note とボタンを戻す | 結線の gem の `restore_host_state` の test (呼ばれることは器の test が守る) |
| REPL の行と DFU の切り分け | `gems/picoruby-ble-dev-bridge/test` |
| mruby のソースコードが compile できる | `test:mruby` (example と板に置く script)。gem は host の build |
| firmware が build でき、ESP32 が shell まで起動する | `rake check` |
| 板での `exit`、例外、`require`、引数 | `esp32:qemu:check` |

- どの検査も、数えた物が 0 件なら落とす。picotest も minitest も、1 件も走らなければ成功で終わるため
- **守れていない所:** `rake rp2040:flash` / `reboot` の手順、ESP32 の `shell_ok.rb` と reset (RTS は pty で再現できない)、`qemu_vm` の Mac の container の中、`gems/*/sig/`。最初の 2 つは実機でだけ確かめられる

### 実機層 (`rake <target>:verify`)

Pico 2 W に焼き、Mac を相手役にして、両側のログで判定する。
**実機の挙動は実機で実証するまで「動いた」と書かない。**
実機が使えない環境 (CI、web session) では、その旨を1行報告して完了宣言を保留する。

CDC-MIDI の判定材料: 送った event が受信できること、teardown 後に stuck note が残らないこと。
CDC-MIDI は 3本目の CDC (シリアル) に MIDI のバイト列を流すので、Mac からは MIDI 機器ではなく
シリアルポートとして見える (R2P2 は `CFG_TUD_MIDI 0`)。受信はそのポートを読む。

HID mouse の判定は、BOOTSEL ボタンを人が押して、board のログに press / release が対で出ることと、
Mac でクリックが効くことの目視。mouse インタフェースは app に関わらず常に列挙されているので、
列挙は判定に使えない。`examples/rp2040/bootsel_click.rb` を `rake rp2040:run` で 60 秒回し、
19 回の押下すべてで press / release が対で出てクリックが効いた。
押し続けた間は board 側で最長5秒ボタンが押されたままだったが、Mac はそれを長押しとして扱わなかった (原因は追っていない)。

## 6. 無人の焼き込みと検証 (目玉)

既存の資産は private repo `bash0C7/picoruby-ble-verify` の `pico2w/` にある
(picomodem / pmput / rsh / runapp / stages)。**これを本 repo に取り込む。**
そのうえで、いま人間に頼っている操作を減らす。

取り込み済みのもの: `tools/pico2w/` の device helper と board 上に置く script。
BLE 検証に依る `stages/` は持ってきていない (あちらの repo のもの)。
`rake rp2040:upload` / `run` / `reboot` / `flash` がこれらを呼ぶ。macOS の `ioreg` と `serialport` gem (Gemfile、`bundle exec rake` で回す) が要る。
本 repo から Pico 2 W 実機で `rp2040:build` / `flash` / `upload` / `run` / `reboot` を通した。

### いま人間にしか頼めない3つ

1. **bootloader へ落ちる口の無い firmware が載った board の BOOTSEL 書き込み** — USB を抜き、BOOTSEL を押したまま挿し、離す。
   初回と、2026-12-24 より前の PicoRuby が載っている時だけ
2. **ハング復旧の USB 抜き差し**
3. **Mac の Bluetooth 許可ダイアログ** (BLE を使う検証のときだけ)

### 無人化の段取り

| 段階 | 内容 | 人間の関与 |
|---|---|---|
| G0 | `picotool load -x` で焼くだけ | 毎回 BOOTSEL |
| G1 | shell から `Machine.reboot(bootloader: true)` で BOOTSEL へ落とす | **初回だけ** BOOTSEL |
| G2 | ハング時の電源サイクル | 未決 (機材依存) |

### G1: `Machine.reboot(bootloader: true)` で BOOTSEL へ落とす

R2P2 firmware は VID 0x16c0 で `CFG_TUD_VENDOR 0`、つまり reset interface を持たない。
picotool は Raspberry Pi の VID で絞るので、動作中の R2P2 を列挙すらせず、
`picotool reboot -f -u` は効かない。1200-baud touch も効かない。
BOOTSEL 中は ROM の bootloader なので picotool から普通に見える。
そこで、firmware が持つ `Machine.reboot(bootloader: true)` (ROM の USB bootloader へ落ちる) を board 上の script から呼ぶ。

**ホスト側** — `rake rp2040:flash` の手順:

1. `picotool info` が通れば既に BOOTSEL なので 2 を飛ばす (中断した run は board を BOOTSEL に置き去りにする)
2. R2P2 の port が居れば `tools/pico2w/usbboot_app.rb` を `/home/usbboot.rb` へ PicoModem で置き、shell で実行する。
   port が落ちるのは正常。`picotool info` を最大 30 秒 poll する
3. BOOTSEL に来なければ原因で分ける。timeout だけでは区別できない
   - shell が答える → firmware に口が無い。人手の BOOTSEL を頼んで待つ
   - shell が答えない → wedge。USB 抜き差しを促して落ちる
   - R2P2 が USB に居ない → 人手の BOOTSEL を頼んで待つ
4. `picotool load -x <uf2>`
5. `tools/pico2w/shell_ok.rb` で `$>` プロンプトが返るまで最大 90 秒待つ。起動バナーだけでは応答と見なさない

serial を開く helper は `tools/pico2w/tmo.rb` で壁時計の上限を掛けて回す。

**実証** — `rake rp2040:flash` は、同じ ROM の口を harness の patch (`Machine.usb_boot`) で足した firmware で、Pico 2 W 実機に
BOOTSEL 押下なし・約40秒で通した。上流の `Machine.reboot(bootloader: true)` に替えてからは実機で未確認。
Claude Code の Bash tool から、sandbox を外さずに picotool と serial に触れた。

### compiler の heap 消費

起動時の compiler context は VM の全期間生きる。heap 396KB の Pico 2 W では、compiler の確保が大きいと
`Loading /etc/init.d/r2p2...` で毎 boot 止まり、CDC は列挙されたまま open が返らなくなる。

compiler (`mrbgems/mruby-compiler`) の submodule は upstream picoruby の pin をそのまま使う。
その Prism は arena の block を `PM_ARENA_INITIAL_SIZE` から始め、8 block ごとに倍にする (`lib/prism/src/arena.c`)。
upstream の `build_config/r2p2-picoruby-pico2_w.rb` が `PM_ARENA_INITIAL_SIZE=2048` を define し、harness はそれを load する。
起動時に上の症状が出たら、`build_config/rp2040-pico2_w.rb` で upstream の define を置き換えて小さくする。

### 取り込むときに落とさない知見

`picoruby-ble-verify` の SKILL.md が持っている、踏まないと分からない類のもの:

- **`/Volumes/RP2350` への `cp` は使わない。** マウント完了前に走ると
  `Device not configured` で失敗し、しかもボリュームは見えている。`picotool` は待つ
- **ポートを `/dev/cu.usbmodem*` の glob で選ばない。** USB を抜き差しするとノード名が変わり、
  ESP32 を同時に挿しているとそちらが先に並ぶ。しかも ESP32 はポートを開くとリセットされる。
  必ず USB の製品名から引く (`ioreg -w 0 -r -n "R2P2" -l | grep IOCalloutDevice`)
- **R2P2 shell は入力を Ruby として評価しない。** `Machine.reboot` と打っても何も起きない。
  スクリプトを `/home/` に置いて実行する
- **R2P2 の行エディタは接続のたびに `\e[6n` と `\e[5n` を送り、応答まで打鍵を捨てる。**
  答えないとコマンド行が黙って消え、プロンプトだけが返る。
  shell に打つ helper は `tools/pico2w/term.rb` で `\e[1;1R` と `\e[0n` を返す
- **wedge した board への blocking な serial open は macOS で返らず、SIGTERM も効かない。**
  `tmo.rb` で process group ごと SIGKILL する。生存確認は `shell_ok.rb` が fork した子で O_NONBLOCK で開く。
  `rake rp2040:upload` / `run` / `reboot` はいずれも `pmput.rb` / `runapp.rb` の呼び出しを
  `tmo.rb` 越しに束縛しており (issue #17)、wedge した board でも壁時計で失敗して返る
  (`upload` は60秒、`run` はアプリの実行秒数+30秒)。ログはその場で流れる (Open3 で溜め込まない)
- **板の serial / USB を開くものは board 単位の lock で排他する (`tools/common/device_lock.rb`)。**
  2つの session が同じ板を同時に開き、Ctrl-B の ACK が取れず出力が欠け、`shell_ok.rb` が wedge でもないのに
  DEAD を返した実例がある。lock は board の種類ごと (`rp2040` / `esp32`) に
  `~/.cache/r2p2-device-locks/<target>.lock/` を mkdir で作る (macOS に flock が無い。`owner` に `pid コマンド`)。
  - **排他にする**: 同じ board への upload / run / reboot / flash / reset / interrupt / rsh / `shell_ok.rb` /
    `boot_state.rb`。読むだけでも serial を開くなら排他 (2つの opener は互いの read を壊し、wedge に見える)
  - **同時でよい**: build、host テスト、QEMU、`ioreg` での列挙 (serial を開かない)、別の board 同士 (DualKey と Pico 2 W)
  - **粒度**: rake の `upload` / `run` / `reboot` / `flash` はコマンド単位で持つ (`run` の upload と runapp の間に
    割り込ませない)。serial を開く最下層の tool も自分で取るので、`tools/*.rb` を直接呼ぶ利用者にも効く
  - **再入**: 持ち主は自分の pid を環境変数 `R2P2_DEVICE_LOCK_HOLDER_<TARGET>` に出し、子
    (rake → `tmo.rb` → `pmput.rb`) はそれで通る。自分の親を待つデッドロックは起きない
  - **待ち・失敗**: `DEVICE_LOCK_WAIT` 秒 (既定600) 待ち、30秒ごとに持ち主の pid を表示する。超えたら持ち主を
    名指して失敗。持ち主の pid が死んでいれば奪う (`tmo.rb` が SIGKILL した場合など)。
    持ち主が生きたまま消えない時だけ `rm -r ~/.cache/r2p2-device-locks/<target>.lock`
  - **識別**: board の種類単位。同じ種類を2枚挿す運用は想定しない (要るなら port / USB serial 単位に細分する)
  - `R2P2_DEVICE_LOCK_DIR` で lock の置き場を変えられる。他の repo の script が同じ板を触るなら同じ場所を使うこと
- **shell の生存を「何か bytes が返った」で判定しない。** 起動時に固まる board も起動バナーは出す。
  `$>` プロンプトが返ったかで見る
- **R2P2 は起動時に app を自動実行する。** `/etc/init.d/r2p2` が `$HOME/app.mrb` → `$HOME/app.rb` →
  `DFU::BootManager.resolve` の順に探して load し、wifi 設定があれば `/bin/wifi_connect` も走らせる。
  FS 領域は `picotool load` を跨いで残るので、固まる app を置くと焼き直しても毎 boot 固まる。
  app が動いている間 shell は黙っていて、Ctrl-C で app が止まり `$>` が出る
  (ただし teardown は走らない — 上記「片付け (teardown) は要る」の Ctrl-C の注記参照)。
  `rake rp2040:upload` / `run` / `reboot` は prompt が返らなければ `tools/pico2w/interrupt.rb` で Ctrl-C を送る。
  `flash` / `reboot` の直後は、`tools/pico2w/boot_state.rb` が再列挙直後の CDC0 出力を読んで
  shell / app / hung を数秒で判定する (issue #16)。app が起動していると判定できた場合は
  Ctrl-C せずそのまま動かし続ける — 20 秒の盲目待ちも自動 Ctrl-C も過去の挙動。
  判定できなかった (unknown) 場合だけ、以前どおり最大20秒待ってから Ctrl-C で確かめる。
  止めた app は USB の挿し直しか reboot でまた起動する
- **firmware の CMake は `build/r2p2-picoruby-pico2_w/bin/mrbc` で mrblib を compile する。** upstream の r2p2 build が
  `build/mrbc/` の mrbc を建て、そこへ symlink を張る
- **マスストレージはマウントされない。** ファイル転送は PicoModem のみ
- `stackchan-picoruby` の `Deploy::Picomodem.upload` をそのまま呼んではいけない。
  RP2350 は DTR/RTS でリセットされないので起動バナー待ちでタイムアウトする

## 7. 積荷の順序

1. **器を立てる** — `gems/picoruby-usb-peripheral` の setup/tick/teardown、`rake setup` / `test` /
   `rp2040:*`、CDC-MIDI と HID mouse の結線と example が1本ずつ。
   ホストのテストと example の compile が green。HID mouse の example は Pico 2 W 実機で USB マウスとして動いた (§5)。
   **残っているのは CDC-MIDI の実機での判定。** `rp2040:verify` が無いので、まだ done ではない
2. **無人化 G1** — `rp2040:flash` から BOOTSEL の人手を外し、本 repo から Pico 2 W 実機で通した (§6)
3. **ESP32 の rake タスク** — `rake esp32:build` / `flash` / `upload` / `run` / `reboot` を M5Stack Chain DualKey 実機で通した (§9)
4. (v1 外) ESP32 向けの USB 周辺機器 gem、USB HID ゲームパッド、darwin 版の USB 機器

## 8. 未決

`rake test:host` の runner の実装量は未決ではない。upstream の
`Picotest::Runner` をそのまま require して使えるので、ハーネスが持つのは
「temp ではない build_config で host VM を建てて、gem ごとに Runner を回す」
30 行ほど。`collect_gems` の代わりは要らなかった。

- **ハング復旧 (G2) の機材。** USB hub の電源制御 (`uhubctl`) が Mac 側で効く hub があるか、
  外部リレーを足すか、firmware の watchdog で代替するか。
  `picoruby-ble-verify` での実績: app が固まる類は app 冒頭の `Watchdog.enable(8000)` と定期的な
  `Watchdog.feed` で自動復帰した。CDC ごと固まった board は USB 抜き差ししか効かず、
  Mac からは port ごとの給電制御ができなかった

## 9. ESP32 の罠

対象: M5Stack Chain DualKey（ESP32-S3、PSRAM無し）、VM は `mruby`。firmware は上流の `picoruby/R2P2-ESP32` で作る。
版は `tools/esp32/pins.rb` と `picoruby.lock` にあり、`rake esp32:setup` が `vendor/R2P2-ESP32` に置く
（手を入れた checkout を使う時は ENV `R2P2_ESP32_REPO`）。
この節の「実機で確認した」は、`bash0C7/R2P2-ESP32` の firmware での結果。上流の firmware は、QEMU で shell の prompt まで
起動することだけを確かめてあり、実機では未確認。

- **shellのCtrl-B/コマンド入力が一切届かなかった根本原因は、ESP-IDFのconsole
  routing設定だった。** Chain DualKeyにはUART0の物理配線が無く、唯一の露出
  インターフェースはESP32-S3内蔵USB Serial/JTAGペリフェリだが、`idf.py`の
  console設定はデフォルトで primary console = UART0（未接続）、USB
  Serial/JTAG = secondary（起動logの出力ミラー専用、STDIN読み取り対象外）に
  なる。この状態だと boot log や `puts` の出力は全てUSB経由で正常に見えるため
  「動いているように見えて実は入力だけが届かない」という非常に紛らわしい壊れ方
  をする。判別法: reset後、host側が端末query（`\e[6n`等）に一切応答しなくても
  `"$> "`プロンプトの描画タイミングが応答した場合と寸分違わない（実測: 常に
  reset後約22秒）→ deviceがhostからの返信を読んでいない証拠。恒久対応として
  `sdkconfigs/usb_console`（`CONFIG_ESP_CONSOLE_USB_SERIAL_JTAG=y`）を`SDKCONFIG_DEFAULTS`で渡し、できた`sdkconfig`に
  その行が無ければ作り直す（`tools/esp32/sdkconfig.rb`）。
  この修正だけでCtrl-B ACK・PicoModemアップロード・`rsh.rb`での任意コマンド
  実行すべてが実機で確認できた
- **`"$>"`という2文字は起動時のESP-IDF boot logノイズの中に偶然出現しうる。**
  `shell_ok.rb`が過去に返していた`OK`は、この偶然一致を本物のプロンプトと
  誤認した false positive だった（resetから1秒未満、bannerより何秒も前に
  `"$>"`が出現した実例あり）。プロンプト検出は「banner文字列を見た後に
  受信したバイトの中だけ」を対象にする（`shell_ok.rb`の`post`変数）。同種の
  誤検出を避けるため、`Deploy::Picomodem`はそもそも`"$>"`文字列を探さず、
  banner後に静穏（quiet）を待ってから直接Ctrl-Bを送る設計にしてある
  （下記参照）
- **Ctrl-Bの前に`"\r\n"`で"nudge"する必要は無い。** shellの編集ループは
  Ctrl-B（0x02）を生の制御バイトとしてそのまま処理するので、`"$>"`が実際に
  出ているかを確認する必要が無い。`Deploy::Picomodem`は banner を見たら
  `QUIET_SECONDS`（0.4秒）静穏を待って直接Ctrl-Bを送るだけでよい
  （`tools/common/picomodem.rb`の`settle`）。「静穏を待たず即座に送ると
  早すぎる」という以前の記録は誤りで、真因は上記のconsole routing問題だった
- **シリアルポートを開くだけではリセットされない。** resetにはRTSパルスの
  明示的な送信が要る（`Reset.pulse`：`dtr=0` → `rts=1` → 150ms → `rts=0`）。
  「開くだけでリセットされる」という以前の記録は誤り
- **resetは`close→再open`でよい。** `Deploy::Picomodem.reset_and_reopen`は
  pulse用に一度開いて閉じ、USB CDCの再列挙（0.5〜2秒）を`REENUMERATE_TIMEOUT`
  （15秒）でpoll してから新しい接続を開く。「単一の接続を開いたままpulseする
  方が確実」という以前の記録は、false positive調査中の誤診断に基づく誤り
  だった。stackchan-picoruby（`bash0C7/stackchan-picoruby`、同じESP32-S3
  native USB Serial/JTAG系統のCoreS3向け）の`lib/deploy/picomodem.rb`が
  この形で実績があり、参照実装として復元した
- **`io.wait_readable` + `read_nonblock`は問題ない。** 「writeした後は信頼
  できない」という以前の記録は誤りで、真因は上記のconsole routing問題
  だった。`reset_and_reopen`/`read_available`/`read_exact`/`drain`は
  `wait_readable`+`read_nonblock`ベースの実装に戻してある
- **未知のshellコマンドを実行するとスタックオーバーフローで再起動することが
  ある。** `picoruby-shell`の`Shell#builtin?`が`self.respond_to?(name)`
  （private methodを含めない）で判定しているため、`_pwd`等の全builtinが
  「見つからない」と判定され外部コマンド実行パスに落ちる。そちらの
  未検出コマンド処理で深い再帰かスタック消費が起き、
  `A stack overflow in task picoruby_task`でreboot する（例:
  `rsh.rb "pwd"` → `pwd: command not found` → overflow → 自動reboot）。
  ボード自体はwatchdog的に綺麗に再起動して復帰するため実害は限定的だが、
  `rsh.rb`等でshellに任意文字列を打たせる時は要注意。firmware
  （`picoruby-shell`）側のバグでありこのharnessでは直さない
- **長時間・高頻度のresetを繰り返すとボードが無応答になることがあった。**
  この session内でTask 8の検証中に数十回resetを繰り返した後、`shell_ok.rb`
  を含む全てのアクセスが`silent`（0バイト）になり、3分待っても復帰しな
  かった。USBの物理的な抜き差しで復帰した（`ioreg`の`sessionID`変化で確認）。
  以後、console routing修正後の同日の検証では再現していない。連続テストの
  間隔を空けるか、長時間検証の前に一度リフレッシュ（抜き差し）を挟むのが安全
- **ポートを`/dev/cu.usbmodem*`のglobで選ばない。** ESP32が先に並ぶ。`tools/esp32/`
  各scriptは`ioreg -n`で製品名を見て選ぶ。Chain DualKeyの実機で確認した製品名は
  `"USB JTAG/serial debug unit"`（`"USB Product Name"`プロパティは`"USB JTAG_serial
  debug unit"`とスラッシュがアンダースコアに化けているが、`ioreg -n`が実際にマッチ
  するのはノード名側＝スラッシュ表記）。これはESP32-S3内蔵USB Serial/JTAG
  ペリフェリの既定ディスクリプタ名で、ボード固有ではなくESP32-S3であれば共通の
  はず。「R2P2」という文字列はfirmwareが自称するものではなく、この道具の名前が
  誤って製品名だと思い込んでいた設計ミス（Task 8で修正済み、`tools/esp32/*.rb`
  全ファイルと`reset.rb`）
- **heapが小さい。** PSRAM無しの約180KBで、`MRC_PRISM_ARENA_BLOCK`のデフォルト
  64KB/compiler contextのままだと起動時boot・sandbox(load時)の2つのcompiler
  contextで枯渇し`NoMemoryError` → abort → reboot loop。`R2P2-ESP32`側は
  `MRC_PRISM_ARENA_BLOCK=2048`を`components/picoruby-esp32/build_config/xtensa-esp-picoruby.rb`
  に追加済み（local commit `e5f5c090`、issue #1・#12参照）
- **ESP-IDFはMacに入れない。build と QEMU は harness が持つ Apple Container の中で回す。
  焼くときだけホストから焼く。**（2026-10-17 に書き換え）
  以前の文言は「ESP-IDFのフルインストールはこのrepoの責務にしない。`idf.py`は
  `R2P2-ESP32`側の環境の話」だった（issue #12、2026-09-15）。issue の問いは「ESP-IDF を
  Mac に入れるか、esptool で焼くだけにするか」で、動機は Mac に入れないことだったが、
  `esp32:build` / `qemu_check` / `evq_*` はホストの`idf.py`を前提にしており、実際には
  Mac に IDF v5.4.2 が入っていた（下の QEMU の項）。責務の名目を`R2P2-ESP32`へ移した
  だけで、動機は満たしていなかった。今は `espressif/idf:v5.5.4` から作る常駐コンテナ
  （`rake container:up`、追加パッケージは`container/provision.sh`）が IDF を持ち、
  `rake "container:rake[esp32:build]"`のように container の中で回す。焼き込みは`R2P2-ESP32`の`rake flash`が esptool を
  PATH に見つけなければ espflash を repo 内`.tools/`に落として使うので、ホスト全体は
  汚れない。container からは serial が見えないので、実機を触るタスクはホストのまま
- **派生 image は作らず、base image から常駐コンテナを 1 つ作って provision する。**
  Apple Container は image を圧縮 blob と展開済み snapshot の両方で持つ。`espressif/idf:v5.5.4`
  の arm64 は blob 4.4 GB、snapshot 9 GB（実測）。派生 image を build すると snapshot が
  もう 1 つ増え、builder（buildkit）の中にも同じだけ展開されるので、空き 29 GB の Mac には
  入らなかった。常駐コンテナ`r2p2-dev-harness`の書き込みは base の snapshot からの差分で済み、
  足りないパッケージは`container/provision.sh`で一度だけ入れる。中身は全部 mount 側にあるので、
  作り直しで失うのは provision だけ
- **`container image pull`は使わない。** この Mac では`container build`の base 解決も
  `container image pull`も、3 GB の layer の途中で速度 0 のまま 10 分以上止まり、再試行は
  最初からやり直しだった（2 回）。`rake container:image`は blob ごとに curl で途中から再開
  できる取得（`tools/container/fetch_oci.sh`）をして digest を確かめ、OCI の tar にまとめて load する
- **disk の空きは入れる前に見る。** image は入れると約 14 GB、load の間は OCI の tar がさらに
  4.4 GB 要る。`container:image`は空きが`CONTAINER_MIN_FREE_GB`（既定 20）未満なら止まる。
  `container system df`の reclaimable は当てにならない。停止済みのコンテナ 67 個を消しても
  空いたのは約 1 GB だった（APFS の clone でブロックを共有しているため）
- **picoruby の tree は harness の外で用意し、`ESP32_PICORUBY`で渡す。**（2026-10-18）worktree の
  作成・最新化・削除は Claude Code や cmux、`git worktree`で足りるので harness は持たない
  （一度`picoruby:worktree`を足したが外した）。harness が tree について知ることは 3 つだけ。
  R2P2-ESP32 の submodule の位置（`components/picoruby-esp32/picoruby`）に重ねること
  （R2P2-ESP32 の submodule は init しない）、worktree なら git の共通 dir（元の clone の`.git`）も
  要ること、submodule が init 済みでないと build が分かりにくく落ちること。`container:up`は
  `ESP32_PICORUBY`が picoruby の checkout の最上位で、submodule が init 済み（`--recursive`で見る。
  Pico 2 W 向けの pico-sdk 配下も含むので、新しい worktree では init にネットワークと時間がかかる）で
  あることを確かめてから作る。パスは git の返す最上位（realpath、実際の大文字小文字）にそろえる。
  symlink の名前のまま張ると、付け替えても argv が変わらず古い tree を使い回すため。tree は消える
  ものなので、使い回すコンテナは mount 元が host に残っているかを毎回見て、消えていれば止まる。
  空の`ESP32_PICORUBY`は付けていないのと同じに扱う（harness root を tree と取り違えないため）
- **mount はホストと同じ絶対パスに張る。** worktree の`.git`は元の clone の
  `.git/worktrees/<name>`を絶対パスで指すので、`git rev-parse --git-common-dir`が返す dir を
  同じパスで張る。tree は slot に重ねるほか、`DIR=<tree>`で upstream のテストを回せるよう自身の
  パスにも張る。slot に重ねた tree の中の submodule は gitdir が相対パスなので、container の中の
  その位置からは git で見えない（`git status`が`not a git repository`で落ちる）。build は git を
  見ないので通る。tree の状態は tree 自身のパスかホストで見る
- **container から見えるのは mount したものだけ。** harness root、R2P2-ESP32、picoruby の tree と
  その git dir。scratchpad など他の場所に置いた script は見えないので、harness の`tmp/`
  に置く。ホストの環境変数は`tools/container/run_args.rb`の許可リスト（`QEMU_*`など）
  に載ったものだけが渡る
- **base image には`LANG`が無い。** Ruby が QEMU の log（化けた byte を含む）を US-ASCII で
  読み、`invalid byte sequence in US-ASCII`で落ちた。container には
  `LANG=C.UTF-8`を渡す
- **base image の Ruby は 3.2。** `container/provision.sh`が host と同じ版（`.ruby-version`）を入れて、そちらを使う
- **R2P2-ESP32 の新しい clone は target が決まっていない。** R2P2-ESP32 は`rake setup_esp32s3`
  （`idf.py set-target esp32s3`）を済ませた checkout を前提にしている。`esp32:setup`の clone の
  まま build すると idf.py は無印 ESP32 で build し、DualKey 既定の構成で
  `region 'dram0_0_seg' overflowed by 73736 bytes`のリンクエラーになる（2026-10-18、container の
  中で）。console の overlay も、無印 ESP32 には USB Serial/JTAG が無いので黙って UART に戻る。
  `esp32:build`は`sdkconfig`が esp32s3 を向いているかを見て、向いていなければ`idf.py set-target esp32s3`してから build する
- **gem構成によっては起動直後にCore 1のpanicでboot loopすることがある。原因は未特定
  （stack不足とは確認できていない）。** sendairk03のDualKey検証（upstream
  `picoruby/R2P2-ESP32` master + IDF v5.4.2 + `sdkconfigs/usb_console`）で、
  `ws2812`（依存で`picoruby-rmt`を引く）を含む構成にすると、
  `main_task: Returned from app_main()`の直後に`Core 1 panic'ed (StoreProhibited)`
  （PCは`vPortYieldFromInt`、core1で実行中のtaskのTCBが壊れている）がbootのたびに
  同一レジスタ値で繰り返された。`ws2812`を外すか、envで
  `PICORB_TASK_STACK_SIZE=16384`（既定8192）を渡すと消えた（QEMUと実機の両方で
  1変数ずつ確認）が、これは緩和策として効いた事実に過ぎない。同じstack 8192のまま
  panicしない最終構成もあり（`rake esp32:build`でPASS）、panicはgem構成と
  メモリ配置に依存して出たり出なかったりする。btstack branchのgem構成で同じことが
  起きるかは未確認
- **QEMU確認はboot loopの検出器として使える。** `rake esp32:build`は、同じ source を console だけ UART に替えて QEMU で起動し、`Guru Meditation`/`Rebooting...` が
  あればFAIL、shell の banner の後に`$> `が出ればPASS、出なければどこまで進んだかを添えてFAILにする。
  `PICORB_TASK_STACK_SIZE=1024`にするとCore 1が`LoadProhibited`でpanicしてFAILになる
- **`upload` / `run` は既定で mrbc により `.mrb` にコンパイルして送る。** 実機に `.rb` を
  送って shell から走らせると、板上で prism がコンパイルするため heap を食い、DualKey
  （ESP32-S3、mruby VM）で1.4〜2.3KBの小さなscriptでも`NoMemoryError`で落ちた
  （1行のscriptは通り、閾値はgemの量とheap設定で動く）。同じscriptをhostのmrbcで`.mrb`
  （1003バイト）にして送ると完走し、結果も一致した。`.rb`を渡すと`build/mrb/<name>.mrb`を作り、
  送り先も`.mrb`にする（`/home/app.rb`を指定しても`/home/app.mrb`。`/etc/init.d/r2p2`は
  `app.mrb`を先に見る）。`.mrb`を渡せばそのまま送る。`HARNESS_SEND_RB=1`で`.rb`を
  ソースのまま送る。mrbcが無い/compileが失敗した時は`.rb`に戻さず、理由を出して落ちる。
  使うmrbcは`rake host_tools`が作る（firmware と同じ commit で、整数の幅も板と同じ）。DualKeyでの実測はconcurrency-r1-ff
  session（`.mrb`を直接送る別scriptでの実測）。Pico 2 Wは`rake rp2040:run`で`.rb`→`.mrb`→実行まで実機で通した。
  `rake esp32:run`もDualKey実機で`.rb`→`.mrb`→転送→実行まで通した（出力`hello from mrb 3`）。
  板に戻らない`/home/app.mrb`が残っている場合の復旧は[faq.md](faq.md)

### QEMU で Ruby を走らせる (`tools/esp32/qemu_vm`、2026-12-25)

Linux x86_64 (Claude Code Web) とMacで、板無しにESP32-S3のPicoRubyを動かす。
`rake esp32:qemu:setup` が、実行に要る物 (82 MB) を `~/.cache/r2p2-esp32-qemu/<firmware の名前>/` に用意し、`tools/esp32/qemu_vm SCRIPT [ARGS]` が
`picoruby` command と同じ形で script を1つ走らせる。板の firmware (`esp32:build`) とは、版は同じで、PSRAM と console の構成が違う。

- **Mac:** `esp32:qemu:setup`が`tools/esp32/container/Dockerfile`からx86_64のimage `r2p2-esp32-qemu`を作り、その中でLinuxと同じsetupを走らせる。
  `tools/esp32/qemu_vm`はscriptごとに`container run --rosetta`で`qemu_vm.rb`を起動する。mountするのはharness、`~/.cache/r2p2-esp32-qemu`、scriptのdirectory、
  `RUBYLIB`、`PICO_PICOTEST`だけで、どれもhostと同じ絶対path。入口がshなのは、`pico`のprojectの中では`ruby`がPicoRubyを指すため
- **版:** 板の firmware と同じ (`picoruby.lock` と `tools/esp32/pins.rb`)。どれかを変えると別の firmware になる。
  `pico --vm esp32` は、selfhost の `pico.lock` の commit がこれと同じ時だけ動く
- **build 済みの firmware:** `tools/esp32/firmware/<firmware の名前>.tar.xz` (1.8 MB) を commit してあり、`esp32:qemu:setup` は
  それを使う (3 秒)。版、`firmware-patches/`、`qemu_build.rb` のどれかを変えると名前が合わなくなり、`vendor/esp32-qemu/` で build する。
  変えた時は `rake esp32:qemu:setup esp32:qemu:check esp32:qemu:pack` を回し、できた file を同じ PR に入れる
- **cloud の setup (`tools/cloud/setup.sh`):** Claude Code Web は、環境の setup script が約5分で終わった時だけ disk を保存して使い回す
  (約2日。超えると session ごとに初めから回す)。2026-12-25 までの setup は Ruby と Spinel の build で6分7秒かかり、超えていた。
  今は Ruby を build 済みの物に替えて収めている。物を足す時は、script が最後に出す秒数を見る
- **取る先:** GitHub、PyPI、Ubuntu の apt だけ。`espressif.com` は要らない。registry の component は `littlefs` だけなので、
  GitHub の source を `components/littlefs` に置く。pip の constraints が無いと esptool 5 系が入り、`efuse-burn` が落ちるので版を固定する
- **IDF の submodule:** 使う物だけを取り、`IDF_SKIP_CHECK_SUBMODULES=1` で IDF 自身の取得を止める。止めないと、
  使わない bt と openthread を履歴ごと取りに行く
- **約束:** `RUBYLIB` の directory と `PICO_PICOTEST` を板の同じ絶対 path に写す。`PICO_*` と `RUBY` は板の `ENV` に入る。
  stdout は script の出力だけ (boot log は出さない)。終了コードは `exit` の値、例外は1 (内容は stderr)、panic は1、
  時間切れは124 (`QEMU_VM_TIMEOUT` 秒、既定120)。`PICO_PICORUBY_REVISION` が firmware の commit と違えば、起動せずに1
- **`.rb` は bytecode にして `.rb` の名前のまま置く。** 板の `load` と `require` は中身の先頭で見分ける。起動用の `app.rb` を
  source のまま置くと、板の compiler が heap を食い、次の file を開く所で `No more memory available` になった
- **firmware は PSRAM 付き** (`sdkconfigs/spiram`)。既定の heap (172 KB) では picorake を読み込み切れない。DualKey は PSRAM 無しなので、
  ここで通っても DualKey の heap に収まるとは限らない
- **QEMU の stdin は開けたままにする。** `/dev/null` を渡すと EOF で chardev が閉じ、UART の出力も出ない
- **同時に走らせる QEMU は host のコア数の半分まで** (`qemu_vm` が順番を待つ)。1台が2コアを使い、4コアで4台を重ねると
  1本 11 秒が 75 秒になった。`-accel tcg,thread=single` はもっと遅い
- **板で動かない書き方:** `File.join`、`File.delete`、`Dir[]` が無い。`Dir.glob` は今いる directory しか見ない。
  `Kernel#exit` は何もしないので、`qemu_vm` が例外に置き換える。`$stderr` は `$stdout` と同じ UART に出る
- **QEMU で分からないこと:** BLE、Wi-Fi、USB、GPIO などの周辺、実機の速さ、DualKey の heap。「実機で動いた」とは書かない
- **所要 (4コア、2026-12-25):** build する時は何も無い所から 4 分、disk 約 3.2 GB。build 済みなら 3 秒、82 MB。1 script は約 11 秒、`rake esp32:qemu:check` (4本) は 22 秒。
  picotest (picoruby-picotest-parallel) は host の PicoRuby が束ね、class ごとに `RUBY=tools/esp32/qemu_vm` で起こす形で合否が出る。
  picorake の `test/core` は 145 件成功、例外4件 (後片付けの `File.delete`)、44 秒
