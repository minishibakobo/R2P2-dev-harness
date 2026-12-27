# 生成した C の VM と、上流の C の VM を、同じ mruby ソースコードで比べる (Ruby コード): PICORUBY=<host の picoruby> ruby tools/vmgen/bench.rb
# 粒 1 個を 1 歩進める時間。歩数を変えた 2 回の差なので、起動の分は入らない。5 回の一番速い物。ほかの物を走らせずに
require_relative "build"
require_relative "../vmbench/styles"
module VmGen
  module_function

  D = "tmp/work/vmgen/bench"
  S = FpgaV2::CoreSim unless const_defined?(:S, false)
  def start(src, name)
    dir = File.join(D, name)
    FileUtils.mkdir_p dir
    FpgaV2::Build.with_booted([FpgaV2::Build.compile_source(src)], max_steps: 0, heap_size: S::HEAP) { |r| S.write_state(r, dir) }
    dir
  end

  # [秒, 出力]
  def ours(dir, bin = File.join(OUT, "vm"))
    out, err, = Open3.capture3(bin, "#{dir}/start.hex", "#{dir}/dev.txt")
    m = err.match(/^halted \d+ \d+ insns ([\d.]+) s/) or raise err
    [m[1].to_f, out]
  end

  def upstream(file)
    t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    out, = Open3.capture2e(ENV.fetch("PICORUBY"), file)
    [Process.clock_gettime(Process::CLOCK_MONOTONIC) - t, out]
  end

  def bench(steps = [2000, 22_000])
    n = 16.0 * (steps[1] - steps[0])
    puts format("%-11s %10s %10s %7s", "", "生成 ns", "上流 ns", "比")
    STY.each_key do |k|
      files = steps.map { |s| File.join(D, "#{k}_#{s}.rb").tap { |f| FileUtils.mkdir_p D; File.write(f, prog(k, 1, s)) } }
      dirs = files.map { |f| start(File.read(f), File.basename(f, ".rb")) }
      best = ->(&run) { Array.new(5) { run.call }.min_by(&:first) }
      a = dirs.map { |d| best.call { ours(d) } }
      b = files.map { |f| best.call { upstream(f) } }
      raise "#{k}: answers differ" unless a.map(&:last) == b.map(&:last)
      x, y = [a, b].map { |(p, q)| (q[0] - p[0]) * 1e9 / n }
      puts format("%-11s %10.1f %10.1f %7.2f", k, x, y, x / y)
    end
  end
end
if $PROGRAM_NAME == __FILE__
  VmGen.build
  VmGen.bench
end
