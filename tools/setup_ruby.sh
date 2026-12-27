#!/bin/bash
# Ubuntu 24.04 に、ZJIT 付きの Ruby (.ruby-version の版) を入れる。cloud (tools/cloud/setup.sh) と、Mac の常駐コンテナ (container/provision.sh) が使う。
# setup-ruby の action が使う build 済みの物 (github.com/ruby/ruby-builder) を取る。置き場所は build 時に決まっていて変えられない。
# 入れた後は /usr/local/bin の ruby・rake・gem などがこの Ruby を指す
set -eu
VERSION=4.1.0
case $(uname -m) in
  x86_64) ARCH=x64 SHA256=bc86fcca7ed3da362021bc88fff4f0ca441f3ae62ceaad66e59d08cc3cf583ea ;;
  aarch64) ARCH=arm64 SHA256=c02bff1c35ef8d59ea2ad88f997127258aac42812ec73048bc553fc0bc0f988e ;;
  *) echo "no prebuilt Ruby for $(uname -m)" >&2; exit 1 ;;
esac
DIR=/opt/hostedtoolcache/Ruby/$VERSION
if [ "$VERSION" != "$(cat "$(dirname "$0")/../.ruby-version")" ]; then
  echo ".ruby-version is not $VERSION: update VERSION and SHA256 in tools/setup_ruby.sh" >&2
  exit 1
fi
if [ ! -x "$DIR/$ARCH/bin/ruby" ]; then
  archive=$(mktemp)
  curl -fsSL --retry 3 -o "$archive" "https://github.com/ruby/ruby-builder/releases/download/ruby-$VERSION/ruby-$VERSION-ubuntu-24.04-$ARCH.tar.gz"
  echo "$SHA256  $archive" | sha256sum -c --quiet
  mkdir -p "$DIR"
  tar -xzf "$archive" -C "$DIR"
  rm "$archive"
fi
for command in ruby rake gem irb erb bundle bundler; do ln -sf "$DIR/$ARCH/bin/$command" "/usr/local/bin/$command"; done
