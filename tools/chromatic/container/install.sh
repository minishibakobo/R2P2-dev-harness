#!/bin/sh
# Gowin EDA の Linux 版の配布物 (Gowin_V1.9.12.03_linux.tar.gz など) を volume gowin (/opt/gowin) に展開する。
# 引数は配布物を置いた dir (Gowin の配布はログインが要るので、人が落として置く。例 build/gowin-installer)。
#   tools/chromatic/container/install.sh build/gowin-installer
# 先に image を作る: rake chromatic:image
set -e
inst=$(cd "${1:?installer dir}" && pwd)
tgz=$(cd "$inst" && ls Gowin_V*_linux*.tar.gz | sort | tail -1)
here=$(cd "$(dirname "$0")" && pwd)
exec ruby "$here/../container_run_cli.rb" --install "$inst" "$tgz"
