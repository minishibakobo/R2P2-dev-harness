#!/bin/bash
# cloud (Claude Code Web) の環境の setup script から呼ぶ。repo の親の directory で: bash R2P2-dev-harness/tools/cloud/setup.sh
#
# 全体を5分より十分短く保つ。Claude Code Web は、setup が約5分で終わった時だけ disk を保存して次の session で使い回し、
# 超えると保存せず、session ごとに初めから回す。だから、ここでは build せずに build 済みの物を取る (Spinel だけは約2分の build)。
# 1つが失敗しても session は始められるように、落とさず警告だけ出す
cd "$(dirname "$0")/../.." || exit 0
[ -f /root/.ccr/ca-bundle.crt ] && export SSL_CERT_FILE=/root/.ccr/ca-bundle.crt
export LC_ALL=C.UTF-8

# PicoRuby のリリース版。rbenv の版として置くので、picoruby-selfhost の pico がそのまま見つける
install_picoruby() {
  local name=picoruby-4.1.0 sha=
  local versions; versions=$(rbenv root)/versions
  [ -x "$versions/$name/bin/picoruby" ] && return
  [ -n "$sha" ] || { echo "no prebuilt $name yet"; return 1; }
  curl -fsSL --retry 3 -o /tmp/picoruby.tar.xz "https://github.com/minishibakobo/picoruby-selfhost/releases/download/$name-linux-x86_64/$name-linux-x86_64.tar.xz" && echo "$sha  /tmp/picoruby.tar.xz" | sha256sum -c --quiet || return 1
  mkdir -p "$versions" && tar -xJf /tmp/picoruby.tar.xz -C "$versions" && rm /tmp/picoruby.tar.xz
}

bash tools/cloud/setup_yjit.sh || echo "cloud setup: YJIT Ruby failed; keeping the stock Ruby"
install_picoruby || echo "cloud setup: PicoRuby failed"
rake esp32:qemu:fetch || echo "cloud setup: ESP32 QEMU failed"
rake fpga:setup || echo "cloud setup: FPGA tools failed"
echo "cloud setup: ${SECONDS}s"
