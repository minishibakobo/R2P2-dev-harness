# 課題: USB HID ゲームパッド

PicoRuby をゲームパッドにする。例は Pico 2 W の基板のボタン 1 つ。**v1 ではやらない。** USB descriptor を変えないと決めたため。

## 何が邪魔か

上流の `mrbgems/picoruby-r2p2/ports/rp2040/usb_descriptors.c` が、インタフェースの構成を C に書いている。

- CDC×3 と HID×3 (keyboard / mouse / consumer)。数 (`ITF_NUM_TOTAL`) は compile 時に決まる
- 3 つの HID は report ID を持たないので、ゲームパッドを相乗りさせられない
- `tusb_config.h` は `CFG_TUD_HID 3`、`CFG_TUD_VENDOR 0`

## 道

| 道 | 代償 |
|---|---|
| A. `firmware-patches/` | enum とエンドポイント番号が絡むので patch が大きく、版を上げるたびに当たり外れが出る |
| B. fork の branch を `picoruby.lock` で指す | branch の手入れが増える |
| C. 上流へ PR (report ID 付きの HID とゲームパッド) | 完了が他人の時間に依る |

本筋は C。

## Xbox 偽装は 2 通り

- **XInput (本物):** ベンダクラス。`CFG_TUD_VENDOR` と専用の VID/PID が要る
- **標準の HID ゲームパッド:** TinyUSB に `TUD_HID_REPORT_DESC_GAMEPAD` がある。macOS がそのまま認識し、ずっと易しい。USB で行くならこちらから

## BLE なら C を変えずに済むか

半分だけ。`picoruby-ble-hid` の report map は Ruby の文字列で、`_build_report_map` を override して足せる。
しかし `BLE::HID#initialize` が GATT の characteristic を keyboard / consumer / mouse の 3 つ分だけ作り、`_flush_reports` もその 3 つだけを見る。
4 本目を足すには、keyboard の枠を乗っ取るか、上流で `initialize` を分けてもらう。
