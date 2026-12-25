# 同じ mruby ソースコードを、束ねた v2 の回路 (Verilator、記憶の待ち込み) と、riscv64 の C の PicoRuby (qemu で命令を数える) で走らせ、
# 1 回分の cycle を比べる。どちらも、回数の違う 2 回の差なので、起動の分は入らない。
#   tools/fpga/v2/riscv/setup.sh; bundle exec ruby tools/fpga/v2/riscv/compare.rb [名前+名前]
# CPU の cycle は model: 命令 1、load +0.5、飛び +2、掛け算 +3、割り算 +32、cache の外れは v2 で測った数 (命令 23、データ 20)。
# 「外れ無し」は、相手の cache が無限に大きい時の数 (相手に一番有利な見方)
require_relative "../sys_sim"

module FpgaV2
  module Riscv
    WORK = File.join(CoreSim::ROOT, "tmp/work/rv")
    AWFY = File.join(WORK, "are-we-fast-yet/benchmarks/Ruby")
    OPS = { "empty" => "", "call" => "o.c", "const" => "o.k", "new" => "P.new", "fmul" => "1.5*2.5", "each" => "ar.each{|q|}", "to_s" => "i.to_s" }.freeze
    SETUP = "class P\n def initialize; @v=1; end\n def c; 5; end\n def k; Object; end\nend\no=P.new\nar=[1,2,3]\n"

    module_function

    # require_relative を開いて 1 枚に。PicoRuby に Benchmark があるので名前を変える
    def awfy(name, seen = {})
      return "" if seen[name]
      seen[name] = true
      File.readlines(File.join(AWFY, "#{name}.rb")).map { |l| l =~ /^\s*require_relative '(.+)'/ ? awfy($1, seen) : l }.join.gsub(/\bBenchmark\b/, "AwfyBenchmark") + "\n"
    end

    # 名前 => [[回数, ソース], ...]
    def loads
      games = %w[game_each game_while].to_h { |l| [l, [2, 12].map { |n| [n, Cost.load_source(l, n)] }] }
      bench = %w[Towers List Bounce Permute Queens Sieve].to_h { |c| [c.downcase, [1, 2].map { |n| [n, "#{awfy(c.downcase)}x = #{c}.new\n#{n}.times { x.verify_result(x.benchmark) }\n"] }] }
      ops = OPS.to_h { |k, op| ["op-#{k}", [500, 2500].map { |n| [n, "#{SETUP}i = 0\nwhile i < #{n}\n#{op}\ni += 1\nend\n"] }] }
      games.merge(bench, ops)
    end

    def fields(line) = line.scan(/(\w+) (\d+)/).to_h { |k, v| [k, v.to_i] }

    def cpu(file, kind)
      out = "#{file}.#{kind}.cnt"
      o, st = Open3.capture2e("#{WORK}/qsrc/qemu-8.2.2/b/qemu-riscv64", "-plugin", "#{WORK}/cnt.so", "-d", "plugin", "-D", out, "#{WORK}/build/rv-#{kind}/bin/picoruby", file)
      raise "#{file}: #{o.lines.last(3).join}" unless st.success? && !o.include?("Error)")
      fields(File.read(out)[/CNT.*/])
    end

    def v2(file)
      out = SysSim.run(Build.compile([file]), "#{file}.d", until_ms: 100_000)
      FileUtils.rm_rf "#{file}.d"
      fields(out.reverse.find { |l| l.start_with?("END halted") } || raise("#{file}: #{out.last(3).join(' / ')}"))
    end

    def cycles(d, waits: true)
      d["insn"] + d["load"] * 0.5 + d["jump"] * 2 + d["mul"] * 3 + d["div"] * 32 + (waits ? d["imiss"] * 23 + d["dmiss"] * 20 : 0)
    end

    def per_run(runs) = runs.then { |(a, x), (b, y)| y.to_h { |k, v| [k, (v - x[k].to_i).fdiv(b - a)] } }

    def compare(name, runs)
      dir = File.join(WORK, "compare")
      FileUtils.mkdir_p dir
      files = runs.map { |n, src| [n, File.join(dir, "#{name}_#{n}.rb").tap { |f| File.write(f, src) }] }
      a, same, fast = [method(:v2), ->(f) { cpu(f, "same") }, ->(f) { cpu(f, "fast") }].map { |m| per_run(files.map { |n, f| [n, m.(f)] }) }
      best = [same, fast].min_by { |d| cycles(d) }
      format("%-11s %12.0f %12.0f %12.0f   %6.2f %6.2f", name, a["busy"], cycles(best), cycles(best, waits: false), cycles(best) / a["busy"], cycles(best, waits: false) / a["busy"])
    end
  end
end

if $PROGRAM_NAME == __FILE__
  require_relative "../cost"
  require_relative "../../parallel"
  names = ARGV[0].to_s.split("+")
  loads = FpgaV2::Riscv.loads.select { |k, _| names.empty? || names.include?(k) }
  FpgaV2::SysSim.sim_bin
  FpgaV2::Build.booted(heap_size: FpgaV2::CoreSim::HEAP)
  puts format("%-11s %12s %12s %12s   %s", "load", "v2", "riscv", "外れ無し", "riscv / v2 (1 より大きければ v2 が速い)、外れ無しで")
  puts(FpgaParallel.map(loads.to_a, timing: "v2riscv") { |k, runs| FpgaV2::Riscv.compare(k, runs) })
end
