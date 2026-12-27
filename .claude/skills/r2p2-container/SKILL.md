---
name: r2p2-container
description: >-
  Mac で、ESP-IDF と arm-none-eabi を入れずに、Apple Container の中で firmware の build、QEMU での起動、上流の picoruby のテストを回す手順。
  Mac で Pico 2 W か ESP32 の firmware を build する時、picoruby の PR や branch を ESP32 で試す時、上流の rake test:gems や steep を回す時、
  「container で」「Mac を汚さずに」「QEMU で確かめて」と言われた時に使う。
---

# Mac の container で build する

常駐コンテナ `r2p2-dev-harness` (base は `espressif/idf`) の中で回す。作るのも、足りない物を入れるのも、`container:*` の task が自分でする。
Linux (Claude Code Web) では要らない。同じ task がそのまま動く。

## 始める前

```sh
container system status        # 止まっていれば container system start
rake container:image           # 初回だけ。約 14 GB
```

`container:image` が空きの不足で止まったら、何を消すかは人が決める。

## 回す

| やりたい事 | command |
|---|---|
| Pico 2 W の firmware | `rake "container:rake[rp2040:build]"` |
| DualKey の firmware (QEMU の起動の判定まで) | `rake "container:rake[esp32:build]"` |
| 上流のテスト | `CMD='rake test:gems:picoruby' DIR=<tree> rake container:exec` |
| 上流の steep | `CMD='BUNDLE_FROZEN=true bundle install && rake test:gems:steep' DIR=<tree> rake container:exec` |
| 何でも | `CMD='...' DIR=<path> rake container:exec`、対話は `rake container:shell` |

- 数分かかる。`runner` に渡すか background で回し、log は `tmp/work/` に残す
- `esp32:build` の合否は、log の終わりの `[esp32:build] PASS` / `FAIL`
- flash、upload、run、reboot は host で回す。container から serial は見えない

## 別の picoruby を試す

`ESP32_PICORUBY=<tree の絶対 path>` を付けると、`picoruby.lock` の代わりにその tree を ESP32 の firmware に入れる。
tree は clone でも worktree でもよく、最上位を指し、submodule は init 済みにしておく。

- mount は作る時に決まるので、`ESP32_PICORUBY`、`R2P2_ESP32_REPO`、`CONTAINER_CPUS`、`CONTAINER_MEMORY` を今と違う値にすると作り直しになる (数分)
- 付けずに呼ぶと、前に重ねた tree のままになる。`picoruby tree on the slot: ...` と出るので、版を確かめる時は見る。lock の版に戻すのは `rake container:down`
- `git status` は、重ねた先でなく tree 自身の path で見る

## 罠

- container から見えるのは、harness、`vendor/R2P2-ESP32`、重ねた tree だけ。script は harness の `tmp/` に置く
- host の環境変数は、`tools/container/run_args.rb` の許可リストの物だけが渡る。足す時は `run_args_test.rb` も直す
- パッケージを足す時は `container/provision.sh` に書く。次の `container:*` がかけ直す

使い終わったら `rake container:stop` で memory を返す。
