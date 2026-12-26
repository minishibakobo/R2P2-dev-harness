#!/bin/bash
# cloud (Claude Code Web) の環境の setup script から呼ぶ。repo の親の directory で: bash R2P2-dev-harness/tools/cloud/setup.sh
#
# 全体を5分より十分短く保つ。Claude Code Web は、setup が約5分で終わった時だけ disk を保存して次の session で使い回し、
# 超えると保存せず、session ごとに初めから回す。物を足す時は、最後に出る秒数を見る。
# 1つが失敗しても session は始められるように、落とさず警告だけ出す
cd "$(dirname "$0")/../.." || exit 0
[ -f /root/.ccr/ca-bundle.crt ] && export SSL_CERT_FILE=/root/.ccr/ca-bundle.crt
export LC_ALL=C.UTF-8

bash tools/cloud/setup_yjit.sh || echo "cloud setup: YJIT Ruby failed; keeping the stock Ruby"
# PicoRuby の build は1コアしか使わないので、Spinel の build などと同時に走らせる
(bash tools/cloud/setup_picoruby.sh || echo "cloud setup: PicoRuby failed"; echo "cloud setup: PicoRuby done at ${SECONDS}s") &
rake esp32:qemu:setup || echo "cloud setup: ESP32 QEMU failed"
rake fpga:setup || echo "cloud setup: FPGA tools failed"
echo "cloud setup: the rest done at ${SECONDS}s"
wait
echo "cloud setup: ${SECONDS}s"
# 機械の遅い日もあるので、5分の手前で知らせる
[ "$SECONDS" -lt 240 ] || echo "cloud setup: WARNING: over 240s. Beyond about 5 minutes the environment is not cached and every session runs this again"
