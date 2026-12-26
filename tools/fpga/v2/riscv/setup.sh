#!/bin/sh
# 比べる相手 (riscv64 の PicoRuby) と、命令を数える qemu を tmp/work/rv に作る。cloud の container 用 (apt を使う)。約 10 分
# 配布の qemu-user は plugin を外してあるので、source から作る。PicoRuby の build は -Os を強いるので、写しの中で -O3 に変える (相手を不利にしない)
set -eu
root=$(cd "$(dirname "$0")/../../../.." && pwd); w=$root/tmp/work/rv; here=$root/tools/fpga/v2/riscv
mkdir -p "$w/qsrc"; cd "$w"
apt-get install -y -qq gcc-riscv64-linux-gnu ninja-build pkg-config libglib2.0-dev python3-venv dpkg-dev >/dev/null
if [ ! -x qsrc/qemu-8.2.2/b/qemu-riscv64 ]; then
  sed 's/^Types: deb$/Types: deb-src/' /etc/apt/sources.list.d/ubuntu.sources > /etc/apt/sources.list.d/src.sources
  apt-get update -qq; (cd qsrc && apt-get source -qq --download-only qemu); rm -f /etc/apt/sources.list.d/src.sources
  (cd qsrc && tar xf qemu_8.2.2*.orig.tar.xz && cd qemu-8.2.2 && sed -i "s/^\( *\)subdir('pc-bios')/\1# &/" meson.build && mkdir -p b && cd b &&
    ../configure --target-list=riscv64-linux-user --enable-plugins --enable-download --disable-docs --disable-werror --disable-tools --without-default-features --enable-tcg --disable-install-blobs && ninja qemu-riscv64)
fi
gcc -O2 -shared -fPIC -fvisibility=hidden -o cnt.so "$here/count.c"
if [ ! -x build/rv-fast/bin/picoruby ]; then
  [ -d picoruby ] || cp -a "$(readlink -f "$root/vendor/picoruby")" picoruby
  sed -i 's/cc.flags << "-Os"/cc.flags << "-O3"/' picoruby/lib/picoruby/build.rb
  (cd picoruby && MRUBY_CONFIG="$here/build_config.rb" MRUBY_BUILD_DIR="$w/build" rake all -j4)
fi
[ -d "$w/are-we-fast-yet" ] || GIT_LFS_SKIP_SMUDGE=1 git clone -q --depth 1 https://github.com/smarr/are-we-fast-yet "$w/are-we-fast-yet"
