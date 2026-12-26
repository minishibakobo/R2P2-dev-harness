#!/bin/bash
# cloud (Claude Code Web) の container に、PicoRuby のリリース版を build して rbenv の版として置く。tools/cloud/setup.sh が呼ぶ。
# picoruby-selfhost の pico がこれを見つける。やることは rbenv install picoruby-<版> と同じで、picoirb が使う gem だけを
# 先にまとめて取る (1つずつ gem fetch すると、それだけで数分かかる)。checksum は PicoRuby の build が確かめる。
# build は直列。rake -m は、mrbc の option を全体で使い回していて、生成物が壊れうる
set -e
VERSION=4.1.0
SHA256=ba327b8f4a54925ba564c61fbbef7a0544ff308ea2a6de1ce4de31095fdb69da
PREFIX=$(rbenv root)/versions/picoruby-$VERSION
[ -x "$PREFIX/bin/picoruby" ] && exit
export LC_ALL=C.UTF-8
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
curl -fsSL --retry 3 -o "$work/src.tar.gz" "https://github.com/picoruby/picoruby/releases/download/$VERSION/picoruby-$VERSION.tar.gz"
echo "$SHA256  $work/src.tar.gz" | sha256sum -c --quiet
tar -xzf "$work/src.tar.gz" -C "$work"
cd "$work/picoruby-$VERSION"
gems=build/host/lib/picoruby/gems/cache
mkdir -p "$gems"
sed -n 's/^  \([a-z_-]*\) (\([0-9.]*\)) sha256=.*/\1-\2.gem/p' mrbgems/picoruby-bin-picoirb/Gemfile.lock |
  xargs -P 8 -I{} curl -fsSL --retry 3 -o "$gems/{}" "https://rubygems.org/gems/{}"
if ! MRUBY_CONFIG=default rake > "$work/log" 2>&1; then tail -30 "$work/log"; exit 1; fi
ln -s picoruby build/host/bin/ruby
ln -s picoirb build/host/bin/irb
mkdir -p "$PREFIX"
# 途中で切れた物を完成品と見間違えないよう、bin は最後に置く
cp -R build/host/lib include "$PREFIX/"
cp -R build/host/bin "$PREFIX/"
