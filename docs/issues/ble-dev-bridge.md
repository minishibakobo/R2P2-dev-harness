# 課題: BLE で app を差し替え、REPL を使う

iPhone / iPad だけで Pico 2 W の app を書き換えて試せるようにする。**firmware 側の部品は揃い、実機では未確認。**

## 前提

- iOS は USB CDC のシリアルを app に開かせない (MFi の認証が要る)。動いている R2P2 と話す経路は BLE になる
- 上流の `picoruby-ble-uart` (Nordic UART Service) と `picoruby-dfu` は、Pico 2 W の firmware に入っている。C の追加は要らない
- `DFU::Updater#receive(io)` は、`#read` を持つ物なら何でも受ける。`path: "/home/app.rb"` を渡すと、A/B スロットを使わずに直に書く
- `picoruby-dfu` が替えるのは Ruby の app だけ。firmware (`.uf2`) は、BOOTSEL にして USB から書く

## ある物

| | 状態 |
|---|---|
| `gems/picoruby-ble-dev-bridge` | 1 本の接続に届くバイト列を、REPL の 1 行と DFU の payload に切り分ける。host で test 済み |
| `examples/rp2040/ble_dev_bridge.rb` | それを `BLE::UART`、`Sandbox`、`DFU::Updater` につなぐ。compile だけ確認 |

## 残り

1. Pico 2 W に `ble_dev_bridge.rb` を `/home/app.rb` として置き、もう 1 台の Pico か Mac から `1 + 1` を送って `=> 2` が返るのを見る
2. DFU の header (19 byte: magic `DFU\0`、version、type、size、crc32、署名の長さ) を付けた `.rb` を送り、再起動の後に新しい app が動くのを見る
3. 転送の速さを測る (1 回の通知は既定で 20 byte)
4. iOS の app は別の repo にする。作るかは人が決める。1 と 2 が通ってから始める (firmware 側の罠を先に出すため)
