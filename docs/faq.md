# FAQ

## `/home/app.mrb` (か `app.rb`) が残っていて、転送が失敗する

起動時に `/home/app.mrb` か `/home/app.rb` が自動実行される。戻ってこない app だと shell が上がらず、次の転送が失敗する:

```
[pmput] FAILED: [picomodem] /home/app.mrb started but never returned, so main_task.rb never reaches `$shell.start` ...
```

- **Pico 2 W:** `rake rp2040:upload` / `run` が Ctrl-C で app を止めてから送るので、何もしなくてよい
- **DualKey (ESP32):** `bundle exec rake esp32:flash_storage` で storage の partition だけを書き直す。firmware は残り、`/home` の中身は消える。実機では未確認
