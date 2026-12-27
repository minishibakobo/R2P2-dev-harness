#!/bin/bash
# cloud (Claude Code Web) の container に、picoruby.lock の PicoRuby の host 版を build して rbenv の版として置く。tools/cloud/setup.sh が呼ぶ。
# picoruby-selfhost の pico が、これを rbenv の picoruby-<版> として見つける。picoirb が使う gem だけを
# 先にまとめて取る (1つずつ gem fetch すると、それだけで数分かかる)。checksum は PicoRuby の build が確かめる。
# build は直列。rake -m は、mrbc の option を全体で使い回していて、生成物が壊れうる
set -e
export LC_ALL=C.UTF-8
harness=$(cd "$(dirname "$0")/../.." && pwd)
sha=$(ruby -r "$harness/tools/common/picoruby_lock" -e 'puts PicorubyLock::SHA')
versions=$(rbenv root)/versions
built=$versions/.picoruby-built-from
[ "$(cat "$built" 2>/dev/null)" != "$sha" ] || exit 0
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# 上流の版として使うので、firmware-patches/ は当てない
ruby -r "$harness/tools/common/picoruby_lock" -e 'PinnedCheckout.ensure!(url: PicorubyLock::URL, sha: PicorubyLock::SHA, dir: ARGV[0], submodules: PicorubyLock::SUBMODULES)' "$work/src"
cd "$work/src"
version=$(sed -n 's/^#define PICORUBY_VERSION "\(.*\)"/\1/p' include/version.h)
prefix=$versions/picoruby-$version
gems=build/host/lib/picoruby/gems/cache
mkdir -p "$gems"
sed -n 's/^  \([a-z_-]*\) (\([0-9.]*\)) sha256=.*/\1-\2.gem/p' mrbgems/picoruby-bin-picoirb/Gemfile.lock |
  xargs -P 8 -I{} curl -fsSL --retry 3 -o "$gems/{}" "https://rubygems.org/gems/{}"
if ! MRUBY_CONFIG=default rake > "$work/log" 2>&1; then tail -30 "$work/log"; exit 1; fi
ln -s picoruby build/host/bin/ruby
ln -s picoirb build/host/bin/irb
rm -rf "$prefix"
mkdir -p "$prefix"
cp -R build/host/lib build/host/bin include "$prefix/"
echo "$sha" > "$built"
