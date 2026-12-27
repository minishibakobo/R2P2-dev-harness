# Pico 2 W を触る道具

ふだんは `rake rp2040:flash` / `upload` / `run` / `reboot` が使う。serial を開く物は `serialport` gem が要り (`bundle exec`)、
板の lock を取り、wedge した板で固まらないよう `tmo.rb` 越しに回す。理由と罠は [docs/spec.md](../../docs/spec.md) §6。

| file | 何をするか |
|---|---|
| `pmput.rb` | file を板へ送る |
| `rsh.rb` | shell に command を 1 行打ち、N 秒読む |
| `runapp.rb` | 板の script を走らせ、N 秒読んでから Ctrl-C で止める |
| `interrupt.rb` | Ctrl-C を送り、走っている app を止める |
| `shell_ok.rb` | shell が `$>` を返すかを、固まらずに確かめる (`OK` / `DEAD`) |
| `boot_state.rb` | 起動の出力から `shell` / `app` / `hung` / `unknown` を答える |
| `tmo.rb` | command に壁時計の上限を掛け、process group ごと止める |
| `reboot_app.rb`、`usbboot_app.rb` | 板に置いて走らせる。再起動する、BOOTSEL へ落ちる |
