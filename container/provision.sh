#!/usr/bin/env bash
# 常駐コンテナに一度だけ入れる追加パッケージ (root で走る。rakelib/container.rake の container:up)。
# base は espressif/idf (Ubuntu 24.04、QEMU 同梱。版は tools/esp32/pins.rb)。
#   libssl-dev ............ picoruby の host build
#   procps ................ boot check の pkill
#   libyaml-0-2 libgmp10 .. build 済みの Ruby
#   gcc-arm-none-eabi 一式  Pico 2 W 向け r2p2 build (pico-sdk が picotool を build する libusb は base にある)
# Ruby は base の 3.2 でなく、host と同じ版を使う
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends \
  libssl-dev procps pkg-config libyaml-0-2 libgmp10 \
  gcc-arm-none-eabi libnewlib-arm-none-eabi libstdc++-arm-none-eabi-newlib
rm -rf /var/lib/apt/lists/*
bash "$(dirname "$0")/../tools/setup_ruby.sh"
