#!/bin/bash
# cloud (Claude Code Web) の container に、参照 v2 (CRuby) を速くする YJIT 付きの Ruby を入れる。tools/cloud/setup.sh が呼ぶ。session の中で回してもよい。
# setup-ruby の action が使う build 済みの物 (github.com/ruby/ruby-builder) を取る。置き場所は build 時に決まっていて変えられない。
# 入れた後は /usr/local/bin の ruby・rake・gem などがこの Ruby を指す。確かめは `rake fpga:doctor` の yjit の行
set -e
VERSION=4.0.10
SHA256=1b8d7923945f7e2229e3e71af7be1a48a5e497d120e367f4e5ee15f80389b595
DIR=/opt/hostedtoolcache/Ruby/$VERSION
if [ "$VERSION" != "$(cat "$(dirname "$0")/../../.ruby-version")" ]; then
  echo ".ruby-version is not $VERSION: update VERSION and SHA256 in tools/cloud/setup_yjit.sh" >&2
  exit 1
fi
if [ ! -x "$DIR/x64/bin/ruby" ]; then
  curl -fsSL --retry 3 -o /tmp/ruby.tar.gz "https://github.com/ruby/ruby-builder/releases/download/ruby-$VERSION/ruby-$VERSION-ubuntu-24.04-x64.tar.gz"
  echo "$SHA256  /tmp/ruby.tar.gz" | sha256sum -c --quiet
  mkdir -p "$DIR"
  tar -xzf /tmp/ruby.tar.gz -C "$DIR"
  rm /tmp/ruby.tar.gz
fi
for command in ruby rake gem irb erb bundle bundler; do ln -sf "$DIR/x64/bin/$command" "/usr/local/bin/$command"; done
