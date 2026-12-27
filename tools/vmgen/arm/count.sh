#!/bin/sh
# arm64 (Apple 向けの設定の clang) で、粒 1 個を 1 歩進めるのに走る機械語の数。時間と違って、ほかの物が走っていても揺れない
# sh tools/vmgen/arm/count.sh [-DVM_GOTO]。先に ruby tools/vmgen/build.rb。要る物: clang、aarch64-linux-gnu の libc と ld、qemu-aarch64
set -e
OUT=${VMGEN_OUT:-build/vmgen}; D=tmp/work/vmgen/arm; mkdir -p $D
[ -f $D/map_new_120/start.bin ] || ruby -e '
require "./tools/vmgen/bench"; include VmGen
STY.each_key { |k| [20, 120].each { |n| d = VmGen.start(prog(k, 1, n), "../arm/#{k}_#{n}")
  m = "\0".b * (8 << 20); at = 0
  File.foreach("#{d}/start.hex") { |l| l[0] == "@" ? at = l[1..].hex : (m[at * 8, 8] = [l.hex].pack("Q>"); at += 1) }
  File.binwrite("#{d}/start.bin", m) } }'
clang --target=aarch64-linux-gnu -mcpu=apple-m1 -std=gnu11 -w -O2 -fno-strict-aliasing -fwrapv -DMEM_BYTES -Itools/vmgen $1 -static -fuse-ld=/usr/bin/aarch64-linux-gnu-ld -o $OUT/armn $OUT/vm_gen.c tools/vmgen/arm/main.c
q() { qemu-aarch64 -one-insn-per-tb -d exec,nochain $OUT/armn $D/$1/start.bin $D/$1/dev.txt 2>&1 >/dev/null | grep -ac ^Trace; }
for k in while_if branchless each_obj method map_new; do (a=$(q ${k}_20); b=$(q ${k}_120); echo "$k $(((b - a) / 1600))") & done | sort
