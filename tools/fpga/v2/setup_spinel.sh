#!/bin/bash
# 参照 v2 (tools/fpga/v2/ref.rb) を native にする Spinel (matz の AOT compiler) を vendor/spinel に用意する。版は REV。
# 無くても参照は CRuby で走る (遅いが結果は同じ、ref_native.rb)。build に要るのは C compiler と make と curl、
# 取りに行く先は github.com (Spinel) と rubygems.org (Spinel が使う prism と rbs の C のソース)。
# compiler と、1 thread の runtime だけを build する (Spinel の make の既定は、使わない variant も全部作る)。もう出来ていれば何もしない
set -e
REV=885c891d40373275c05649f315417d343730f69d
D=$(cd "$(dirname "$0")/../../.." && pwd)/vendor/spinel
if [ "$(git -C "$D" rev-parse HEAD 2>/dev/null)" = "$REV" ] && [ -x "$D/bin/spinel" ] && [ -f "$D/lib/libspinel_rt.a" ]; then
  echo "$D is ready ($REV)"
  exit 0
fi
if [ ! -d "$D/.git" ]; then
  mkdir -p "$D"
  git -C "$D" init -q
  git -C "$D" remote add origin https://github.com/matz/spinel
fi
git -C "$D" fetch -q --depth 1 origin "$REV"
git -C "$D" checkout -q --detach "$REV"
make -C "$D" deps
J=$(getconf _NPROCESSORS_ONLN)
make -C "$D" -j"$J" lib/spinel_rt_responds_generated.h lib/libspinel_rt.a
make -C "$D" -j"$J" OPT=-O0 bin/spinel # compiler 自身は速くなくてよい (ref.rb の解析は 1 秒ほど)。build の時間を縮める
echo "$D is ready ($REV)"
