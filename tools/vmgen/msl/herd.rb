# 群れの実験の一式を作る (Ruby コード): ruby tools/vmgen/msl/herd.rb [<出力の directory>]
# 粒の step (cases/particle.rb) を、欄の列 (x の列と v の列) の全部に。同じ本体から CPU の C と Metal の kernel を出す。列をたどる外枠だけは手で書いた物
# Mac では、出た directory で run.sh。Linux では CPU の側の答えを CRuby と突き合わせる所まで
require "fileutils"
require_relative "rb2msl"
HERE = __dir__
OUT = ARGV[0] || File.expand_path("../../../build/vmgen/herd", HERE)
FileUtils.mkdir_p OUT
r = Rb2Msl.convert(File.read("#{HERE}/cases/particle.rb"))

File.write("#{OUT}/herd.metal", r[:msl] + <<~M)

  // 群れの全部に、steps 歩。欄の列は CPU と同じ記憶
  kernel void herd_step(device long *xs [[buffer(0)]], device long *vs [[buffer(1)]], device uchar *trap [[buffer(2)]],
                        constant uint &steps [[buffer(3)]], uint i [[thread_position_in_grid]])
  {
    i64 x = xs[i], v = vs[i], bad = 0L;
    for (uint s = 0u; s < steps; s++) {
      struct R2 nv = next_v(x, v), nx = next_x(x, v);
      bad |= nv.trap | nx.trap;
      x = nx.v; v = nv.v;
    }
    xs[i] = x; vs[i] = v; trap[i] = (uchar)bad;
  }
M
File.write("#{OUT}/herd_core.h", r[:core])
File.write("#{OUT}/herd_cpu.c", <<~C)
  #include "herd_core.h"
  // 列を手で回す CPU の形 (横に並べるのはコンパイラに任せる)。1 歩ずつ全員を進める
  void herd_cpu(long long *xs, long long *vs, unsigned char *trap, unsigned from, unsigned to, unsigned steps) {
    for (unsigned s = 0; s < steps; s++)
      for (unsigned i = from; i < to; i++) {
        struct R2 nv = next_v(xs[i], vs[i]), nx = next_x(xs[i], vs[i]);
        trap[i] |= (unsigned char)(nv.trap | nx.trap);
        xs[i] = nx.v; vs[i] = nv.v;
      }
  }
C
FileUtils.cp "#{HERE}/herd.swift", OUT
File.write("#{OUT}/run.sh", <<~S)
  #!/bin/sh
  # Mac で: 何個から GPU が勝つか。1 行目から表が出る
  set -e
  cd "$(dirname "$0")"
  clang -O3 -mcpu=native -c herd_cpu.c -o herd_cpu.o
  echo 'void herd_cpu(long long *xs, long long *vs, unsigned char *trap, unsigned from, unsigned to, unsigned steps);' > herd.h
  swiftc -O -import-objc-header herd.h herd.swift herd_cpu.o -o herd
  ./herd herd.metal
S
File.chmod(0o755, "#{OUT}/run.sh")

# CPU の側を CRuby と突き合わせる
load "#{HERE}/cases/particle.rb"
n, steps = 1000, 200
rng = Random.new(1)
xs, vs = Array.new(n) { rng.rand(0..1023) }, Array.new(n) { rng.rand(-63..64) }
File.write("#{OUT}/test.c", <<~C)
  #include <stdio.h>
  void herd_cpu(long long *, long long *, unsigned char *, unsigned, unsigned, unsigned);
  static long long x[] = {#{xs.join(',')}}, v[] = {#{vs.join(',')}}; static unsigned char t[#{n}];
  int main(void) { herd_cpu(x, v, t, 0, #{n}, #{steps}); for (int i = 0; i < #{n}; i++) printf("%lld %lld %d\\n", x[i], v[i], t[i]); }
C
system("cc -O3 -w -o #{OUT}/test #{OUT}/test.c #{OUT}/herd_cpu.c") || abort("cc failed")
want = xs.zip(vs).map { |x, v| steps.times { x, v = Particle.next_x(x, v), Particle.next_v(x, v) }; "#{x} #{v} 0" }
abort "the CPU form differs from CRuby" unless `#{OUT}/test`.lines(chomp: true) == want
puts "#{OUT}: the CPU form matches CRuby (#{n} x #{steps} steps)"
