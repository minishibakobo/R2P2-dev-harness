#!/bin/bash
# cloud (Claude Code on the web) の container で、参照 v2 (CRuby) を速くする YJIT 付きの Ruby 3.3.6 を入れる。
# 環境の setup script に貼るか、session の中で一度回す。source は cache.ruby-lang.org から落とす (環境の許可 host に要る)。
# 入れた後は /usr/local/bin の ruby・rake・gem などがこの Ruby を指す。確かめは `rake fpga:doctor` の yjit の行
set -e
if [ -x /opt/rbenv/plugins/ruby-build/bin/ruby-build ] && [ ! -x /opt/rubies/3.3.6-yjit/bin/ruby ]; then
  PATH=/root/.cargo/bin:$PATH RUBY_CONFIGURE_OPTS="--enable-yjit --disable-install-doc" MAKE_OPTS=-j4 \
    /opt/rbenv/plugins/ruby-build/bin/ruby-build 3.3.6 /opt/rubies/3.3.6-yjit
fi
if [ -x /opt/rubies/3.3.6-yjit/bin/ruby ]; then
  for b in ruby rake gem irb erb bundle bundler; do ln -sf /opt/rubies/3.3.6-yjit/bin/$b /usr/local/bin/$b; done
fi
