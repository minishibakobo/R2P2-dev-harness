# R2P2-dev-harness

bash0C7 が個人で **PicoRuby の装置を作るための知見と rake タスクを集約する** repo。
中心は、実機を焼く・転送する・走らせる・再起動する rake タスク (`rake rp2040:*`、`rake esp32:*`) と、実機で踏んだ罠。
PicoRuby を USB 周辺機器にするライブラリ (`gems/`) と example (`examples/`) は、その上に載せた実例。

- 設計、決めた事、罠、実機で確かめた範囲: [docs/spec.md](docs/spec.md)
- よくある問題: [docs/faq.md](docs/faq.md)
- 課題: [docs/issues/](docs/issues/) と [GitHub issues](https://github.com/minishibakobo/R2P2-dev-harness/issues)
- FPGA の mruby マシンは [one-chip-mruby](https://github.com/minishibakobo/one-chip-mruby)

## 始める

CRuby は `.ruby-version` の版。

```sh
bundle config set --local path .bundle/gems   # worktree ごと
bundle install
rake test        # 板無しの速い検査
rake check       # merge の前に: rake test、2 つの板の firmware、ESP32 の QEMU
rake -T          # 何ができるか
```

PicoRuby や ESP-IDF は、task が決まった版を自分で取る。入力が変わらない build は省かれる。
板の serial を開く task は `bundle exec rake` で回す (`serialport` gem を使う)。

## Pico 2 W

```sh
rake rp2040:build                                      # Mac では rake "container:rake[rp2040:build]"
rake rp2040:flash                                      # 動いている板を自分で BOOTSEL へ落として焼く (picotool が要る)
rake "rp2040:run[examples/rp2040/bootsel_click.rb,60]"     # 送って走らせ、ログを取る
rake "rp2040:upload[examples/rp2040/bootsel_click.rb,/home/app.rb]"   # 起動時に自動で走らせる
rake rp2040:reboot
```

- BOOTSEL を押すのは、初めて焼く時と、載っている PicoRuby が 2026-12-24 より前の時だけ
- `.rb` は `.mrb` にして送る。`HARNESS_SEND_RB=1` でソースのまま送る
- app が走っている間、shell は黙る。`upload` / `run` / `reboot` は Ctrl-C で止めてから使う。止めた app の `teardown` は走らない

## ESP32 (M5Stack Chain DualKey)

```sh
rake "container:rake[esp32:build]"        # build し、QEMU で shell が上がることまで見る。Linux では rake esp32:build
rake esp32:flash                          # 焼く
rake "esp32:run[app.rb,20]"
rake "esp32:upload[app.rb,/home/app.rb]"
rake esp32:reboot
```

板が無い時は、ESP32-S3 の PicoRuby を QEMU で走らせる (Linux x86_64 か、Apple Container を入れた Mac):

```sh
rake esp32:qemu:setup
tools/esp32/qemu_vm app.rb                # 出力と終了コードは picoruby command と同じ形
```

## Mac の container

Mac に ESP-IDF も arm-none-eabi も入れず、Apple Container の中で build する。

```sh
container system start
rake container:image                      # 初回だけ。入れると約 14 GB
rake "container:rake[<task>]"             # harness の task を container の中で
CMD='rake test:gems:picoruby' DIR=/path/to/picoruby rake container:exec
rake container:stop                       # 使い終わったら memory を返す
```

`ESP32_PICORUBY=/path/to/picoruby` を付けると、`picoruby.lock` の代わりにその tree で ESP32 の firmware を build する。
詳しい回し方は [skill r2p2-container](.claude/skills/r2p2-container/SKILL.md)、罠は [docs/spec.md](docs/spec.md) §8。
