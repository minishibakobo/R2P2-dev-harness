# FAQ

転送 (upload / run) のあとによく出る問題。罠ではなく、普通に起きる事象。

## 板に `/home/app.mrb` (または `app.rb`) が残っていて、転送が失敗する

起動時に `/etc/init.d/r2p2` が `$HOME/app.mrb` → `$HOME/app.rb` を自動実行する。
戻ってこない app (無限ループの bench、常駐アプリ) を置いたままだと shell が上がらず、
次の転送が次のように失敗する:

```
[pmput] FAILED: [picomodem] /home/app.mrb started but never returned, so main_task.rb never reaches `$shell.start` ...
```

- **Pico 2 W**: `rake rp2040:upload` / `run` は `$>` が返らなければ Ctrl-C で app を止めてから転送する。通常は何もしなくてよい
- **DualKey (ESP32)**: Ctrl-C で止められない段階で失敗する。storage partition だけを消す
  (firmware は残る。`/home` の中身は消える):

  ```sh
  bundle exec rake esp32:flash_storage
  ```

  消したあと `rake esp32:run` をやり直す。この task は実機で未確認
