# 試作の検査 (Ruby コード): 関数を Metal の言語の文字列に変え、(1) 本体を C99 として、(2) 文字列の全部を C++17 として (当て物つき) コンパイルし、
# kernel を並び (lane) の数だけ呼んで、CRuby で同じ関数を走らせた答えと突き合わせる。
# 約束: trap = 0 の並びは答えが CRuby と同じ。trap = 1 の並びは CPU がやり直す (ここでは「CRuby が 64 bit を出たか例外」の時に立つかも見る)
require "fileutils"
require_relative "rb2msl"
HERE = __dir__
OUT = File.expand_path("../../../tmp/work/vmgen/msl", HERE) # 生成物
FileUtils.mkdir_p OUT

def sh(cmd) = system(cmd) || abort("failed: #{cmd}")

def build(file)
  base = File.basename(file, ".rb")
  r = Rb2Msl.convert(File.read(file))
  File.write("#{OUT}/#{base}.metal", r[:msl])
  File.write("#{OUT}/#{base}_core.h", r[:core])
  r[:funcs].each do |f|
    n = f.params.size
    main = <<~C
      #include <stdio.h>
      #include <stdlib.h>
      int main(int argc, char **argv) {
        long k = 0, cap = 1 << 16; long *in = (long *)malloc(cap * #{n} * 8);
        if (sizeof(long) != 8) return 2;
        while (scanf(#{(['"%ld"'] * n).join(' " " ')}, #{(0...n).map { |i| "&in[k * #{n} + #{i}]" }.join(', ')}) == #{n}) {
          if (++k == cap) { cap *= 2; in = (long *)realloc(in, cap * #{n} * 8); }
        }
        long reps = argc > 1 ? atol(argv[1]) : 1;
        RUN
        return 0;
      }
    C
    # (1) C99: 本体だけ。CPU の native と同じ物
    File.write("#{OUT}/#{base}_#{f.name}_c.c", "#include \"#{base}_core.h\"\n" + main.sub("RUN", <<~C))
      for (long rep = 0; rep < reps; rep++)
        for (long t = 0; t < k; t++) {
          struct R2 r = #{f.name}(#{(0...n).map { |i| "in[t * #{n} + #{i}]" }.join(', ')});
          if (rep == reps - 1) printf("%ld %ld\\n", r.v, r.trap);
        }
    C
    sh "cc -x c -std=c99 -O2 -Wall -Wextra -Werror -Wno-unused-function -fsanitize=undefined -fno-sanitize-recover=undefined -I#{OUT} -o #{OUT}/#{base}_#{f.name}_c #{OUT}/#{base}_#{f.name}_c.c"
    # (2) C++17: Metal に渡す文字列をそのまま include し、kernel を tid ごとに呼ぶ
    File.write("#{OUT}/#{base}_#{f.name}_msl.cc", "#include \"#{base}.metal\"\n" + main.sub("RUN", <<~C))
      long *out = (long *)malloc(k * 8 + 8); uchar *trap = (uchar *)malloc(k + 1);
      for (long rep = 0; rep < reps; rep++)
        for (uint tid = 0; tid < (uint)k; tid++) #{f.name}_kernel(in, out, trap, tid);
      for (long t = 0; t < k; t++) printf("%ld %d\\n", out[t], trap[t]);
    C
    # clang (Metal のコンパイラーの元) は文法だけ。この機械の clang に ubsan が無いので、走らせるのは g++
    sh "clang++ -x c++ -std=c++17 -fsyntax-only -Wall -Werror -Wno-unknown-attributes -Wno-unused-function -I#{HERE}/shim -I#{OUT} #{OUT}/#{base}_#{f.name}_msl.cc"
    sh "g++ -x c++ -std=c++17 -O2 -Wall -Werror -Wno-attributes -Wno-unused-function -fsanitize=undefined -fno-sanitize-recover=undefined -I#{HERE}/shim -I#{OUT} -o #{OUT}/#{base}_#{f.name}_msl #{OUT}/#{base}_#{f.name}_msl.cc"
  end
  r
end

# CRuby の答え: [値, 64 bit の中で例外なしか]
def oracle(mod, name, args)
  return [nil, false] if name == :edge && args[1].abs > 4096 # CRuby は巨大な幅のシフトで落ちるので、聞かない (GPU は trap のはず)
  v = mod.public_send(name, *args)
  [v, v.between?(Rb2Msl::MIN, Rb2Msl::MAX)]
rescue ZeroDivisionError, RangeError, NoMemoryError
  [nil, false]
end

def run_case(file, mod, name, lanes)
  base = File.basename(file, ".rb")
  input = lanes.map { |a| a.join(" ") }.join("\n") + "\n"
  File.write("#{OUT}/#{base}_#{name}.in", input)
  outs = %w[c msl].map { |k| `#{OUT}/#{base}_#{name}_#{k} < #{OUT}/#{base}_#{name}.in`.lines.map { |l| l.split.map(&:to_i) } }
  abort "#{name}: C and C++ (MSL text) disagree" unless outs[0] == outs[1] && outs[0].size == lanes.size
  same = traps = wrong = missed = 0
  lanes.each_with_index do |a, i|
    want, in64 = oracle(mod, name, a)
    v, trap = outs[0][i]
    if trap == 1 then traps += 1
    elsif v == want then same += 1
    else
      wrong += 1
      warn "  WRONG #{name}(#{a.join(', ')}): got #{v}, CRuby #{want.inspect}" if wrong <= 3
    end
    missed += 1 if !in64 && trap == 0 # 最後の答えが 64 bit を出たのに trap が無い
  end
  puts "#{name}: lanes #{lanes.size}, same #{same}, trap #{traps}, WRONG #{wrong}, missed-final-overflow #{missed}"
  wrong.zero? && missed.zero?
end

if $PROGRAM_NAME == __FILE__
  rng = Random.new(20261226)
  ok = true
  r = build("#{HERE}/cases/bench_tick.rb")
  r[:funcs].each { |f| puts Rb2Msl.report(f) }
  load "#{HERE}/cases/bench_tick.rb"
  lanes = [[12345, 0], [12345, 1], [12345, 1000], [0, 100_000], [-1, 777], [2**62, 50]] + Array.new(2000) { [rng.rand(-2**40..2**40), rng.rand(0..3000)] }
  ok &= run_case("bench_tick.rb", BenchTick, :tick, lanes)

  r = build("#{HERE}/cases/mix.rb")
  r[:funcs].each { |f| puts Rb2Msl.report(f) }
  load "#{HERE}/cases/mix.rb"
  small = -> { [rng.rand(-10**6..10**6), rng.rand(-300..300), rng.rand(0..40)] }
  big = -> { [rng.rand(-2**63..2**63 - 1), rng.rand(-2**63..2**63 - 1), rng.rand(0..40)] }
  ok &= run_case("mix.rb", Mix, :mix, Array.new(3000) { small.call } + Array.new(3000) { big.call } + [[-(2**63), -1, 5], [-(2**63), 0, 31], [2**63 - 1, 2**63 - 1, 31]])
  ok &= run_case("mix.rb", Mix, :lcg, Array.new(500) { [rng.rand(-5..5), rng.rand(0..3)] } + Array.new(500) { [rng.rand(-2**63..2**63 - 1), rng.rand(0..10)] })
  edges = [-(2**63), -(2**63) + 1, -65, -64, -63, -2, -1, 0, 1, 2, 62, 63, 64, 65, 2**62, 2**63 - 1]
  ok &= run_case("mix.rb", Mix, :edge, edges.product(edges) + Array.new(2000) { [rng.rand(-2**63..2**63 - 1), rng.rand(-70..70)] })
  r = build("#{HERE}/cases/particle.rb")
  r[:funcs].each { |f| puts Rb2Msl.report(f) }
  load "#{HERE}/cases/particle.rb"
  lanes = Array.new(4000) { [rng.rand(0..1023), rng.rand(-63..64)] } + [[2**63 - 1, 1], [0, -(2**63)]]
  %i[next_v next_x].each { |f| ok &= run_case("particle.rb", Particle, f, lanes) }
  puts ok ? "ALL OK" : "FAILED"
  exit(ok ? 0 : 1)
end
