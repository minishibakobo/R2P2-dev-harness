# R2P2-dev-harness

bash0C7 が個人で PicoRuby の装置を作るための知見と rake タスクを集約する repo。実機を焼いて検証する rake タスクは `rakelib/` と `tools/pico2w/`。
PicoRuby を USB 周辺機器にするライブラリ (`gems/`) と example (`examples/`) は、その上に載せた実例のひとつ。
対象は Pico 2 W (`rake rp2040:*`、`tools/pico2w/`) と ESP32 の M5Stack Chain DualKey (`rake esp32:*`、`tools/esp32/`)。
両者が共有するコードは `tools/common/`。
上流の PicoRuby の版は `picoruby.lock`。上げるのは `rake picoruby:update` (vendor の refresh、検査、レポート)、読んで写しを直す手順と v2 の続きは skill `r2p2-v2`。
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
  回し方は skill `r2p2-container` (`.claude/skills/r2p2-container/SKILL.md`)、仕組みは README の「Apple Container で回す」。brew / mise / gem install をホストで提案しない。
  CRuby で使う gem (serialport ほか) は repo の Gemfile に書き、`bundle install` で worktree ごとの `.bundle/gems` に入れ、`bundle exec rake` で回す
- **R2P2-ESP32 は harness 配下の `vendor/R2P2-ESP32` に置く (`rake esp32:setup`)。** 同列の相対パスは使わない。
  picoruby の tree は harness の外で用意する (clone でも worktree でも、Claude Code・cmux・`git worktree` のどれで作ってもよい)。container には `ESP32_PICORUBY=<path>` で渡す
- **ESP32 (M5Stack Chain DualKey) も `rake esp32:*` を Bash から回す。** build / flash は `vendor/R2P2-ESP32` の checkout (`R2P2_ESP32_REPO` で上書き) の rake に委ねる。
  ESP32 の罠は [docs/spec.md](docs/spec.md) §9 にあり、次の3つは特に踏みやすい:
  - **ポートを開くだけではリセットされない (reset は RTS パルス)。** ポートは `/dev/cu.usbmodem*` の glob でなく `ioreg` の製品名で選ぶ (`tools/esp32/` の各 script がそうしている)
  - **`$>` の2文字は起動時の ESP-IDF boot log に偶然出る。** プロンプト判定は banner の後に受信した bytes だけを見る
  - **短時間に reset を繰り返すと無応答になることがある。** 復旧は USB の抜き差し (物理操作なので人に頼む)
- **1 分以上かかる build・合成・検査は、`runner` の subagent (`.claude/agents/runner.md`、Haiku) に任せる。** 決定論で、走らせる間に考える事が無いため。firmware の build も同じ。
  出力は全部 `tools/common/run_log.sh <名前> <command>` で `tmp/work/runs/` の log に残し、合否の意味と次の手は main が log を読んで決める。走っている間は、その検査が読む file を変えない。
  FPGA で何を変えたら何を回すかは skill `r2p2-run`。同じように、よく回す command と読み方の組ができたら skill にする
- **人に聞くのは、人にしか決められない事だけ。** 何を先に欲しいか、負荷と予算、何を主張するか、板で見た結果、戻せない操作の承認。
  技術の正しさは自分で確かめて言い切り、論拠と弱い所を添える (承認を求める形にすると、技術の判断まで人に預けることになる)

## 並行開発 (Claude Code Web と Mac)

- **FPGA は v2 に一本化する (user と決めた)。** `rite_core` は凍結: 機能を足さず、直すのは今の app が動かなくなる不具合だけ。v2 が板でゲームを動かしたら外す。
  次にするのは、v2 でゲーム 1 本 (`fpga/rite/rhythm.rb`) を板に載せること。速さの調整は、板の数 (Gowin) が出るまで止める。順番と始め方は[引き継ぎ](docs/superpowers/handoffs/2026-12-25-v2-first-game.md)
- **呼び名:** 話と doc では、作っている物を「ワンチップ mruby」、その CPU を「mruby コア」と呼ぶ。v2 は file と task の名前。ほかの言葉も[用語集](docs/fpga-glossary.md)に合わせ、増えたら足す
- **受け持ち:** 分け目は板が要るか。Claude Code Webはマシンを作る: v2 (参照、firmware、gemの取り込み)、回路 (v2のコアのHDL、primitiveの追加、iverilog・verilatorのテストベンチ、yosysの合成の検査)、長い検査 (`fpga:v2:accept`、`gem_accept`、`stress`、`fuzz`、`ref_test`)。Macは板の上で動かす: ゲームなど板で動かすapp (`fpga/rite/`) を作り、Gowinの合成、SRAMへの書き込み、遊んで目視で確かめるまでを回す。Macでしか再現しないもの (Macのyosysでだけ落ちる`synth_test`など) もMac。appは動かして直す繰り返しに板が要り、板はMacにしかつながらないため
- **branch:** どちらも main から切り、小さい PR で main へ戻す。Web は `claude/v2-*`、Mac は `claude/chromatic-*`。push の前に main を取り込む
- **fileの持ち主:** Webは`tools/fpga/v2/`、`fpga/firmware/`、`fpga/v2/`、`docs/fpga-v2-deviations.md`、`docs/fpga-glossary.md`、`docs/research/fpga-*`、v2の計画、`fpga/rtl/rite_*`、`fpga/tb/rite_*`、`tools/fpga/rite_*.rb`。Macは`fpga/rite/`のappの`.rb`と`.stim`、`fpga/rtl/boards/`、`fpga/boards/`、`tools/chromatic/`、Chromaticの計画。`fpga/rite/`の`.hex`と`.pins`は`rake fpga:rite:hex`の生成物で、入力 (appの`.rb`、起動の像、mrblib、hostのPicoRuby) を変えた側が同じPRで作り直す。持ち主でない側は変えない
- **約束 (両方が頼る物):** 装置の番地の表 (docs/spec.md §10「Chromatic の装置の番地」)、`firmware-patches/posix-board-*.patch`、`fpga/gems/`、`build_config/fpga-tools.rb`、`.ruby-version`、この CLAUDE.md、`fpga/rite/`のappがhostと一致すること (回路、起動の像、mrblib、hostのPicoRuby (`firmware-patches/`、`build_config/fpga-tools.rb`) を変える側は`rake fpga:rite:check`で全部のappが通るのを確かめてから入れる)。約束はそれだけを変える PR で main に入れ、もう片方は main から取り込んでから使う。code の衝突だけでなく、前提 (番地、時刻の単位、資源) の食い違いを PR の上で見えるようにするため
- **資源の予算:** GW5A-25 の BSRAM と LUT は Chromatic の計画の「資源の予算」が正で、Mac が持つ。合成して数を確かめられるのが Mac だけのため。
  コアの上限 (`tools/fpga/synth.rb` の `rite_v2_sys`、マイクロ命令 3,072 語) は、速くするために上げない。残りは絵の回路と装置の分で、変えるのは人が決める
- **Ruby:** 版は `.ruby-version`。CI の setup-ruby、cloud の `tools/cloud/setup_yjit.sh`、Mac の rbenv が読む。参照 v2 は CRuby で走り、YJIT の有無で長い検査の時間が大きく変わるので、cloud と Mac は YJIT 付きで build する
- **引き継ぎ:** 片方の session が止まる間は、もう片方が `docs/superpowers/handoffs/` の引き継ぎの doc を読み、持ち主の file も引き継いでよい。持ち主を分けるのは同時に触る衝突を避けるためで、片方が止まっていれば衝突は起きないため。板の作業 (Gowin の合成、SRAM への書き込み、目視) は Mac にしかできないので残す
- **連絡:** cloud の session から Mac の session へは、user が許した session からだけ送れる (許可は session ごと。許されていない session は送れないので、Mac が cloud の session を読みに行く)。Mac から cloud へは送れる。相談はどちらからも直接送り合い、user を中継に挟まない (二者で決められる事で user の判断を待たない、user の指示)
