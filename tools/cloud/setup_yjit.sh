#!/bin/bash
# cloud (Claude Code on the web) の container で、参照 v2 (CRuby) を速くする YJIT 付きの Ruby を入れる。版は repo の .ruby-version、ruby-build の定義は tools/cloud/ruby-build/<版>。
# 環境の setup script からこの file を repo の path で呼ぶか、session の中で一度回す。source は cache.ruby-lang.org から落とす (環境の許可 host に要る)。
# 入れた後は /usr/local/bin の ruby・rake・gem などがこの Ruby を指す。確かめは `rake fpga:doctor` の yjit の行
set -e
D=$(cd "$(dirname "$0")" && pwd)
V=$(cat "$D/../../.ruby-version")
R=/opt/rubies/$V-yjit
if [ -x /opt/rbenv/plugins/ruby-build/bin/ruby-build ] && [ ! -x "$R/bin/ruby" ]; then
  PATH=/root/.cargo/bin:$PATH RUBY_CONFIGURE_OPTS="--enable-yjit --disable-install-doc" MAKE_OPTS=-j4 \
    /opt/rbenv/plugins/ruby-build/bin/ruby-build "$D/ruby-build/$V" "$R"
fi
if [ -x "$R/bin/ruby" ]; then
  for b in ruby rake gem irb erb bundle bundler; do ln -sf "$R/bin/$b" /usr/local/bin/$b; done
fi
