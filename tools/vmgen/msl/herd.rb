# 群れの実験の一式を作る (Ruby コード): ruby tools/vmgen/msl/herd.rb [<出力の directory>]
# 普通の mruby ソースコード (tools/vmbench/styles.rb の each_obj: クラスと each) を、書き換えずに flock.rb で CPU の C と Metal にする。
# Mac では、出た directory で run.sh
require "fileutils"
require_relative "flock"
require_relative "../../vmbench/styles"
HERE = __dir__
OUT = ARGV[0] || File.expand_path("../../../build/vmgen/herd", HERE)
FileUtils.mkdir_p OUT
source = prog("each_obj", 1, 10)
made = Flock.compile(source, "P")
abort "the experiment expects the columns x and v" unless made.fields == %i[x v] && made.written == %i[x v] && made.outer.empty?
File.write("#{OUT}/particle.rb", source)
File.write("#{OUT}/herd.metal", made.msl)
File.write("#{OUT}/herd_cpu.c", made.c)
File.write("#{OUT}/herd.h", "void each_P_run(const long *x, const long *v, long *new_x, long *new_v, unsigned char *trap, const long *outer, unsigned from, unsigned to);\n")
FileUtils.cp "#{HERE}/herd.swift", OUT
File.write("#{OUT}/run.sh", <<~S)
  #!/bin/sh
  # Mac で: 何個から、どの置き場が勝つか
  set -e
  cd "$(dirname "$0")"
  clang -O3 -mcpu=native -w -c herd_cpu.c -o herd_cpu.o
  swiftc -O -import-objc-header herd.h herd.swift herd_cpu.o -o herd
  ./herd herd.metal
S
File.chmod(0o755, "#{OUT}/run.sh")
puts OUT
