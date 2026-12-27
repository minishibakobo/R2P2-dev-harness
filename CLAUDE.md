# R2P2-dev-harness

PicoRuby の装置を作るための知見と rake タスクの repo。対象は Pico 2 W (`rake rp2040:*`) と、ESP32 の M5Stack Chain DualKey (`rake esp32:*`)。

- 設計、決めた事、実機の罠は [docs/spec.md](docs/spec.md) が single source of truth。板に触る前に §6 (Pico 2 W) か §7 (ESP32) を読む
- 残っている作業は GitHub issues と `docs/issues/`

## 検査

- 変更の後は `rake test`、merge の前は `rake check`。doc だけの変更では回さない (何も確かめないため)
- **完了の線引きは実機。** host と QEMU で通っても「動いた」と書かず、何で確かめたかを書く
- 1 分以上かかる command は `runner` の subagent に渡し、main は `tmp/work/runs/` の log を読んで判断する。長い log で main の文脈を埋めないため
- CI は手で回す時だけ動く (Actions の時間の節約)。増やす変更は人に聞く

## 版

PicoRuby の版は `picoruby.lock` の 1 つで、板、QEMU、host のテストが同じ commit から作られる。ESP32 の残りは `tools/esp32/pins.rb`。
PicoRuby は最新の release に合わせ、未 release の master には合わせない。picoruby-selfhost が release の配布物 (tarball と npm の wasm) を使うため。
上げる時は picoruby-selfhost の `pico.lock` と同じ commit にする。`pico --vm esp32` は、commit が同じ時だけ動く。
上げたら `rake esp32:qemu:setup esp32:qemu:pack` で QEMU の firmware を作り直し、`rake check` を通して、`tools/esp32/firmware/` の file も同じ PR に入れる。
ESP-IDF は R2P2-ESP32 が決めている版に合わせる。

## 板を触る

- 板の build、flash、upload、run、reboot は Claude が Bash から回す。人に頼むのは、BOOTSEL、USB の抜き差し、ボタン、画面の目視
- 板の serial や USB を開く物は、板ごとの lock を取る (`tools/common/device_lock.rb`)。待たされたら別の session が使っているので、lock を消さずに待つ
- serial を開く道具は `tools/pico2w/tmo.rb` 越しに回す。固まった板への open は macOS で返らないため
- Ctrl-C で止めた app は `teardown` が走らず、押したままのボタンや鳴ったままの note が host に残ることがある
- ESP32 の reset は間を空ける。短い間に何十回も繰り返すと無応答になり、人の抜き差しが要る
- `esp32:flash_storage` は板の `/home` を消す。`esp32:flash` も、初回や port が変わった時は消す (spec §7)。回す前に人に確かめる

## code

- `gems/`、`examples/`、`tools/pico2w/*_app.rb` は mruby のソースコード (PicoRuby の VM で走る)、ほかの `.rb` は CRuby の code。話と doc でも呼び分ける。文法は似ていても、使える method が違うため
- Rakefile は picorake (PicoRuby で動く rake) でも動かす。`sh` には shell の文字列でなく引数を渡し、gem を使う処理は `bundle exec` の子に出す
- `vendor/` は生成物。変更は `firmware-patches/` か `build_config/` に書く
- `gems/*/mrbgem.rake` は ASCII で書く。locale の無い環境で上流の build が読めなくなるため
- 置き換えた古い版は残さない。環境変数での切り替えも作らず、戻す時は `git revert` を使う
- Mac の host に ESP-IDF、arm-none-eabi、gem を入れない。build は container (skill `r2p2-container`)、CRuby の gem は Gemfile

## 残す

- 測った数字、原因、決めた事は、その場で `docs/spec.md` か PR に書く。会話の文脈は次の session に残らない
- 作業中の log と一時 file は `tmp/work/` に置く (.gitignore にある)
- 人に聞くのは、欲しい物の順番、予算、板で見た結果、戻せない操作の承認。技術の正しさは自分で確かめ、論拠と弱い所を添えて言い切る
