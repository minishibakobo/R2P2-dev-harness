#!/bin/bash
# cloud (Claude Code Web) の container に、ZJIT 付きの Ruby を入れる。tools/cloud/setup.sh が呼ぶ。session の中で回してもよい。
# setup-ruby の action が使う build 済みの物 (github.com/ruby/ruby-builder) を取る。置き場所は build 時に決まっていて変えられない。
# 入れた後は /usr/local/bin の ruby・rake・gem などがこの Ruby を指す
set -e
VERSION=4.1.0
SHA256=bc86fcca7ed3da362021bc88fff4f0ca441f3ae62ceaad66e59d08cc3cf583ea
DIR=/opt/hostedtoolcache/Ruby/$VERSION
if [ "$VERSION" != "$(cat "$(dirname "$0")/../../.ruby-version")" ]; then
  echo ".ruby-version is not $VERSION: update VERSION and SHA256 in tools/cloud/setup_ruby.sh" >&2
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
