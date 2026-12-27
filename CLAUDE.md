# R2P2-dev-harness

bash0C7 が個人で PicoRuby の装置を作るための知見と rake タスクを集約する repo。実機を焼いて検証する rake タスクは `rakelib/` と `tools/pico2w/`。
PicoRuby を USB 周辺機器にするライブラリ (`gems/`) と example (`examples/`) は、その上に載せた実例のひとつ。
対象は Pico 2 W (`rake rp2040:*`、`tools/pico2w/`) と ESP32 の M5Stack Chain DualKey (`rake esp32:*`、`tools/esp32/`)。
両者が共有するコードは `tools/common/`。
PicoRuby の版は `picoruby.lock` の 1 つだけで、板の firmware、ESP32 の QEMU、host のテストの全部が同じ commit から作られる。ESP32 の残りの版 (R2P2-ESP32、ESP-IDF、littlefs、QEMU) は `tools/esp32/pins.rb`。
どちらかを上げたら、`rake test`、`rake rp2040:build`、`rake esp32:qemu:setup esp32:qemu:check esp32:qemu:pack` を通し、できた `tools/esp32/firmware/` の file も同じ PR に入れる。
FPGA の mruby マシン、Chromatic、生成した VM は minishibakobo/one-chip-mruby にある。

- 設計と決定事項は [docs/spec.md](docs/spec.md) が single source of truth。実機の罠は Pico 2 W が §6、ESP32 が §9 にまとめてある
- 残っている作業は GitHub issues (`gh issue list`)

## 作業の規律

- **大事なことは repo・issue・PR に残す。** 測った数字、原因、決めたこと、手順は、その場で repo の doc (`docs/spec.md`、計画 doc、乖離表) か issue・PR に書く。会話の文脈や scratchpad (揮発に近い) に頼らない
- **作業中の log と一時 file は、worktree の中の `tmp/work/` に置く。** `/tmp/` は .gitignore にあるのでバージョン管理の外。session の scratchpad や `/tmp` は使わない。残す価値のある結果は doc に写してから捨てる
- **置き換えたら古い版をソースに残さない。** 新旧を並べる、環境変数で切り替える、は作らない。戻すのは git (置き換えを1 commit にして `git revert`)
- **mruby ソースコードと Ruby コードを呼び分ける。** mruby ソースコードは mruby の文法の `.rb` (mrbc で mruby bytecode にし、PicoRuby の VM で走る)。
  Ruby コードは CRuby で走るもの (rake、`tools/` の道具、テスト)。文法がほぼ同じでも「Ruby で書く」とまとめて言わない
- **完了の線引きは実機。** `rake test` (ホスト) が green でも、実機で走らせるまで「動いた」と書かない
- **`vendor/picoruby` は生成物。** commit しない。変更は `firmware-patches/` (`rake setup` が当てる) か `build_config/` で行う
- **Pico 2 W は Claude が触る。** `rake rp2040:build` / `flash` / `upload` / `run` / `reboot` は Bash から直接回せる
  (sandbox を外さずに USB へ届く)。人に頼むのは物理操作 (初回の BOOTSEL、wedge 時の USB 抜き差し、ボタン押下) と
  画面の目視だけ
- **`upload` / `run` は `.rb` を mrbc で `.mrb` にして送る (既定)。** 板上で prism が `.rb` を compile すると heap を食い `NoMemoryError` で落ちる (DualKey で実測、docs/spec.md §9)。`.rb` のまま送るのは `HARNESS_SEND_RB=1`
- **板の serial / USB を開くものは board 単位の lock (`tools/common/device_lock.rb`) で排他される。** 別 session が同じ板を使っていると待つ。読むだけの `shell_ok.rb` も対象。build / host テスト / QEMU / `ioreg` は対象外。詳細は [docs/spec.md](docs/spec.md) §6
- **serial を開くものは `tools/pico2w/tmo.rb` で時間を区切る。** wedge した board への open は macOS で返らない
- **board には `/home/app.rb` が置いてあり、起動時に自動実行されることがある。** その間 shell は黙る。
  `upload` / `run` / `reboot` は `$>` が返らなければ Ctrl-C で止めてから shell を使う。
  `flash` / `reboot` の直後は `tools/pico2w/boot_state.rb` が起動状態 (shell / app / hung) を判定し、app が上がっていれば止めない。
  Ctrl-C で止めた app の `teardown` は走らないので、押しっぱなしのボタンや鳴りっぱなしの note が host に残り得る
- **shell の生存は `tools/pico2w/shell_ok.rb` (ESP32 は `tools/esp32/shell_ok.rb`) で見る。** `$>` プロンプトが返るかで判定し、bytes が返っただけでは生きていない
- **Mac はクリーンに保つ。ESP-IDF・arm-none-eabi・gem をホストに入れない。** build / QEMU / upstream のテストは Apple Container の中で回す (`rake "container:rake[<task>]"`、`CMD=... rake container:exec`)。
  回し方は skill `r2p2-container` (`.claude/skills/r2p2-container/SKILL.md`)、仕組みは README の「Apple Container で回す」。brew / mise / gem install をホストで提案しない。
  CRuby で使う gem (serialport ほか) は repo の Gemfile に書き、`bundle install` で worktree ごとの `.bundle/gems` に入れ、`bundle exec rake` で回す
- **ESP32 の firmware の木は `vendor/R2P2-ESP32` (`rake esp32:setup`)。** `picoruby.lock` の PicoRuby も中に置く。ほかの picoruby の tree を試す時は `ESP32_PICORUBY=<path>` で重ねる
- **ESP32 (M5Stack Chain DualKey) も `rake esp32:*` を Bash から回す。** firmware は `vendor/R2P2-ESP32` の rake で作って焼く (手を入れた checkout を使う時は `R2P2_ESP32_REPO`)。
  ESP32 の罠は [docs/spec.md](docs/spec.md) §9 にあり、次の3つは特に踏みやすい:
  - **ポートを開くだけではリセットされない (reset は RTS パルス)。** ポートは `/dev/cu.usbmodem*` の glob でなく `ioreg` の製品名で選ぶ (`tools/esp32/` の各 script がそうしている)
  - **`$>` の2文字は起動時の ESP-IDF boot log に偶然出る。** プロンプト判定は banner の後に受信した bytes だけを見る
  - **短時間に reset を繰り返すと無応答になることがある。** 復旧は USB の抜き差し (物理操作なので人に頼む)
- **1 分以上かかる build・合成・検査は、`runner` の subagent (`.claude/agents/runner.md`、Haiku) に任せる。** 決定論で、走らせる間に考える事が無いため。firmware の build も同じ。
  出力は全部 `tools/common/run_log.sh <名前> <command>` で `tmp/work/runs/` の log に残し、合否の意味と次の手は main が log を読んで決める。走っている間は、その検査が読む file を変えない。
- **人に聞くのは、人にしか決められない事だけ。** 何を先に欲しいか、負荷と予算、何を主張するか、板で見た結果、戻せない操作の承認。
  技術の正しさは自分で確かめて言い切り、論拠と弱い所を添える (承認を求める形にすると、技術の判断まで人に預けることになる)
- **Ruby:** 版は `.ruby-version`。CI の setup-ruby、cloud の `tools/cloud/setup_ruby.sh`、Mac の rbenv が読む
