# R2P2-dev-harness

bash0C7 が個人で PicoRuby の装置を作るための知見と rake タスクを集約する repo。実機を焼いて検証する rake タスクは `rakelib/` と `tools/pico2w/`。
PicoRuby を USB 周辺機器にするライブラリ (`gems/`) と example (`examples/`) は、その上に載せた実例のひとつ。
対象は Pico 2 W (`rake rp2040:*`、`tools/pico2w/`) と ESP32 の M5Stack Chain DualKey (`rake esp32:*`、`tools/esp32/`)。
両者が共有するコードは `tools/common/`。
FPGA (mruby ネイティブ CPU、issue #4) の HDL・テストベンチ・コーパスは `fpga/`、Ruby の道具は `tools/fpga/`、タスクは `rake fpga:*` (docs/spec.md §10)。
実機 (PERIDOT-Air) で動いたとは、焼いて LED を目視するまで書かない。
ModRetro Chromatic (Gowin GW5A-25) へ載せる作業は `rake chromatic:*` と `tools/chromatic/` (skill `r2p2-chromatic`)。上流 (GPL-3.0) は `vendor/` に取って commit しない。書くのは SRAM だけで、外部 flash と ESP32 の書き換えは人の承認を得てから一度ずつ。
電源管理・充電・メニューは当面、公式の ESP32 の firmware と BSP に任せる (誤ると電池と板を傷めるので、作る対象を rite_core に絞る)。差し替えるのは `top.v` の EMU だけ (docs/spec.md §10 の「設計の指針」)。
Mac でブラウザが要る作業 (Gowin の配布物、ライセンスの申請、上流のページ) は Claude in Chrome で Claude が進め、人はログインと送信の承認だけ (skill `r2p2-chromatic` の 5.)。

- 設計と決定事項は [docs/spec.md](docs/spec.md) が single source of truth。実機の罠は Pico 2 W が §6、ESP32 が §9 にまとめてある
- 残っている作業は GitHub issues (`gh issue list`)

## 作業の規律

- **大事なことは repo・issue・PR に残す。** 測った数字、原因、決めたこと、手順は、その場で repo の doc (`docs/spec.md`、計画 doc、乖離表) か issue・PR に書く。会話の文脈や scratchpad (揮発に近い) に頼らない
- **作業中の log と一時 file は、worktree の中の `tmp/work/` に置く。** `/tmp/` は .gitignore にあるのでバージョン管理の外。session の scratchpad や `/tmp` は使わない。残す価値のある結果は doc に写してから捨てる
- **git worktree で FPGA の rake を回す時は `ruby tools/fpga/rake_built.rb <task>`。** worktree は `vendor/` と `build/` を main checkout への symlink で共有するので、plain `rake` は共有の vendor に patch を当て、ほかの作業の build と取り合う。`build/fpga/v2accept*` などの出力も共有なので、同時に回す時は数字を自分の log から取る
- **置き換えたら古い版をソースに残さない。** 新旧を並べる、環境変数で切り替える、は作らない。戻すのは git (置き換えを1 commit にして `git revert`)
- **mruby ソースコードと Ruby コードを呼び分ける。** mruby ソースコードは mruby の文法の `.rb` (mrbc で mruby bytecode にし、PicoRuby の VM か FPGA のコアで走る。host の picoruby で走る変換器も)。
  Ruby コードは CRuby で走るもの (rake、`tools/` の道具、テスト)。文法がほぼ同じでも「Ruby で書く」とまとめて言わない
- **完了の線引きは実機。** `rake test` (ホスト) が green でも、実機で走らせるまで「動いた」と書かない
- **`vendor/picoruby` は生成物。** commit しない。変更は `firmware-patches/` (build 中だけ当てる) か build_config の overlay で行う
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
  回し方は skill `r2p2-container` (`.claude/skills/r2p2-container/SKILL.md`)、仕組みは README の「Apple Container で回す」。brew / mise / gem install をホストで提案しない
- **R2P2-ESP32 は harness 配下の `vendor/R2P2-ESP32` に置く (`rake esp32:setup`)。** 同列の相対パスは使わない。
  picoruby の tree は harness の外で用意する (clone でも worktree でも、Claude Code・cmux・`git worktree` のどれで作ってもよい)。container には `ESP32_PICORUBY=<path>` で渡す
- **ESP32 (M5Stack Chain DualKey) も `rake esp32:*` を Bash から回す。** build / flash は `vendor/R2P2-ESP32` の checkout (`R2P2_ESP32_REPO` で上書き) の rake に委ねる。
  ESP32 の罠は [docs/spec.md](docs/spec.md) §9 にあり、次の3つは特に踏みやすい:
  - **ポートを開くだけではリセットされない (reset は RTS パルス)。** ポートは `/dev/cu.usbmodem*` の glob でなく `ioreg` の製品名で選ぶ (`tools/esp32/` の各 script がそうしている)
  - **`$>` の2文字は起動時の ESP-IDF boot log に偶然出る。** プロンプト判定は banner の後に受信した bytes だけを見る
  - **短時間に reset を繰り返すと無応答になることがある。** 復旧は USB の抜き差し (物理操作なので人に頼む)
- firmware の build は数分かかる。長い処理は `nohup ... & disown` で切り離し、ログを `tmp/work/` に書く
