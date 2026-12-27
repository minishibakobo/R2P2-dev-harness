#!/bin/bash
# cloud (Claude Code Web) の環境の setup script から呼ぶ。repo の親の directory で: bash R2P2-dev-harness/tools/cloud/setup.sh
#
# 全体を5分より十分短く保つ。Claude Code Web は、setup が約5分で終わった時だけ disk を保存して次の session で使い回し、
# 超えると保存せず、session ごとに初めから回す。物を足す時は、最後に出る秒数を見る。
# 1つが失敗しても session は始められるように、落とさず警告だけ出す
cd "$(dirname "$0")/../.." || exit 0
[ -f /root/.ccr/ca-bundle.crt ] && export SSL_CERT_FILE=/root/.ccr/ca-bundle.crt
export LC_ALL=C.UTF-8

step() { # step <名前> <command...>
  "${@:2}" || echo "cloud setup: $1 failed"
  echo "cloud setup: $1 done at ${SECONDS}s"
}
packages() {
  apt-get update -qq
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends ccache cmake \
    gcc-arm-none-eabi libnewlib-arm-none-eabi libstdc++-arm-none-eabi-newlib libusb-1.0-0-dev pkg-config > /dev/null
}
# session の最初の rake test と rake check が、続きから始められるようにする
harness() {
  bundle config set --local path .bundle/gems
  bundle install --quiet
  rake esp32:qemu:setup host_tools > /dev/null
}

step Ruby bash tools/setup_ruby.sh
step packages packages
# PicoRuby の build はどちらも1コアしか使わないので、同時に走らせる
step PicoRuby bash tools/cloud/setup_picoruby.sh &
step harness harness
wait
echo "cloud setup: ${SECONDS}s"
# 機械の遅い日もあるので、5分の手前で知らせる
[ "$SECONDS" -lt 240 ] || echo "cloud setup: WARNING: over 240s. Beyond about 5 minutes the environment is not cached and every session runs this again"
