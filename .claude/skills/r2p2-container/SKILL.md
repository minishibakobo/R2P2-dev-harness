---
name: r2p2-container
description: >-
  R2P2-dev-harness で、ESP-IDF・arm-none-eabi・gem を Mac に入れずに Apple Container の中で
  build・QEMU・upstream picoruby のテストを回す手順。picoruby の PR や branch を ESP32 の QEMU
  (esp32:build、qemu_check) で試すとき、R2P2-ESP32 の firmware を build するとき、Pico 2 W の .uf2 を
  作るとき、upstream の rake test:gems:* や steep を回すとき、「container で」「Mac を汚さずに」
  「QEMU で確かめて」と言われたときに使う。
---

# r2p2-container: Mac を汚さずに build と QEMU を回す

ESP-IDF も arm-none-eabi も gem も Mac に入れない。build・QEMU・upstream のテストは、harness が持つ
常駐コンテナ `r2p2-dev-harness` (base image `espressif/idf`、版は `tools/esp32/pins.rb`) の中で回す。
仕組みと理由は README の「Apple Container で回す」と docs/spec.md §9。ここは回し方だけ。

- ホストで `brew` / `mise` / `gem install` を提案しない。足りないパッケージは `container/provision.sh` に足す (次の `container:*` がかけ直す)
- 実機を触るタスク (`esp32:flash` / `upload` / `run` / `reboot`、`rp2040:*`) はホストのまま。container から serial は見えない
- コマンドは harness root で打つ

## 1. 状態を見る (毎回最初に)

```sh
container system status                              # 止まっていれば container system start
container image list | grep espressif/idf            # 無ければ rake container:image (初回だけ。入れると約 14 GB)
```

`rake container:image` は disk の空きが 20 GB (`CONTAINER_MIN_FREE_GB`) 未満なら止まる。
何を消して空けるかは人が決める。`container system df` の reclaimable は当てにならない (§9)。

## 2. PR の picoruby を試す

picoruby の tree (clone でも worktree でも) は harness の外にあるものを使う。作る・最新にする (`git pull`)・消すのは
その tree の側の仕事で、harness の task は無い。submodule は init 済みであること (`container:up` が確かめて止まる)。

```sh
export ESP32_PICORUBY=<picoruby の tree の絶対パス>
rake "container:rake[esp32:build]" > tmp/work/esp32-build.log 2>&1
```

- 数分かかる。Bash の background で回す。log の redirect はホスト側なので harness の `tmp/work/` に書く (CLAUDE.md)
- 判定は log 末尾の `[esp32:qemu_check] PASS: ...` / `FAIL: ...`。`ESP32_PICORUBY` を付けなければ `picoruby.lock` の版で build する

| やりたいこと | コマンド |
|---|---|
| upstream のテスト | `CMD='rake test:gems:picoruby' DIR=$ESP32_PICORUBY rake container:exec` (`test:gems:femtoruby` も) |
| steep | `CMD='BUNDLE_FROZEN=true bundle install && rake test:gems:steep' DIR=$ESP32_PICORUBY rake container:exec` |
| Pico 2 W の .uf2 | `CMD='rake r2p2:picoruby:pico2_w:prod' DIR=$ESP32_PICORUBY rake container:exec` |
| DualKey の firmware | `rake "container:rake[esp32:build]"` (QEMU の起動の判定まで) |
| 任意のコマンド | `CMD='...' DIR=<harness 相対か絶対> rake container:exec`、対話は `rake container:shell` |

## 3. 罠

- **`ESP32_PICORUBY` / `R2P2_ESP32_REPO` / `CONTAINER_CPUS` / `CONTAINER_MEMORY` を今と違う値で明示すると、コンテナを作り直す** (provision に数分)。
  付けずに呼べば今のコンテナをそのまま使い、slot に重ねた tree を `[container] picoruby tree on the slot: ...` と表示する。
  別の tree に替えるときだけ付け替える。重ねていた tree を消すと次の `container:*` が止まるので、付け直すか `rake container:down`
- **container から見えるのは harness root、R2P2-ESP32、picoruby の tree とその git dir だけ。** scratchpad の script は見えない。harness の `tmp/` に置く
- **ホストの環境変数は許可リストだけが渡る** (`tools/container/run_args.rb` の `PASS_ENV_NAMES` / `PASS_ENV_PREFIXES`)。
  新しい変数を渡すなら、そこと `run_args_test.rb` に足す
- **重ねた tree の中で `git status` しない。** 入れ子の submodule の gitdir が相対パスなので、container の中のその位置からは
  `not a git repository` になる。tree の状態は tree 自身のパス (`DIR=$ESP32_PICORUBY`) かホストで見る

## 4. 片付けと報告

```sh
rake container:stop                                  # 使い終わったら memory を返す。次の container:* が起こす
rake container:down                                  # コンテナごと消す (image と tmp/container は残る)
```

報告の前に、ホストで picoruby の tree と `vendor/R2P2-ESP32` が clean に戻っていることを `git status` で見る。
QEMU が green でも実機の完了ではない (CLAUDE.md の「完了の線引きは実機」)。QEMU で何を確かめたかを書く。
