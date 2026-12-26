# 個数を増やすと、書き方の順位が入れ替わるか (Ruby コード): PICORUBY=<host の picoruby> ruby tools/vmgen/herd_bench.rb
# 同じ粒の計算を、物と each、配列を手で回す while で。粒 1 個を 1 歩進める ns (歩数を変えた 2 回の差、3 回の一番速い物)。記憶が 8 MB なので、個数は 8,192 まで
require_relative "bench"
module VmGen
  module_function

  # 動かした後に、毎コマする事 (描く代わり)。[物の側, 配列の側]
  READS = {
    "動かすだけ" => ["", ""],
    "毎コマ 1 個を読む" => ["t = (t + ps[3].x) & 65535\n", "t = (t + px[3]) & 65535\n"],
    "毎コマ全部を読む" => ["ps.each { |p| t = (t * 31 + p.x) & 65535 }\n", "i = 0\n  while i < 16\n    t = (t * 31 + px[i]) & 65535\n    i += 1\n  end\n"]
  }.freeze

  def frame(style, steps, n, read)
    prog(style, 1, steps).sub("s = 0\n", "t = 0\ns = 0\n").sub("  s += 1\nend\n") { "  #{read}#{$&}" }.gsub("i < 16", "i < #{n}")
  end

  def herd_bench(sizes = [16, 64, 256, 1024, 4096, 8192], reads = ["", ""])
    puts format("%6s | %-28s | %-28s", "個数", "生成した VM: each method while", "上流の VM: each method while")
    sizes.each do |n|
      steps = [400_000 / n + 1, 3_200_000 / n + 1]
      cells = %w[each_obj method while_if].map do |k|
        files = steps.map { |s| File.join(D, "n_#{k}_#{n}_#{s}.rb").tap { |f| FileUtils.mkdir_p D; File.write(f, frame(k, s, n, reads[k == "while_if" ? 1 : 0])) } }
        a = files.map { |f| d = start(File.read(f), File.basename(f, ".rb")); Array.new(3) { ours(d) }.min_by(&:first) }
        b = files.map { |f| Array.new(2) { upstream(f) }.min_by(&:first) }
        raise "#{k} #{n}: answers differ" unless a.map(&:last) == b.map(&:last)
        [a, b].map { |p, q| (q[0] - p[0]) * 1e9 / n / (steps[1] - steps[0]) }
      end
      puts format("%6d | %8.1f %8.1f %8.1f   | %8.1f %8.1f %8.1f", n, *cells.map(&:first), *cells.map(&:last))
    end
  end
end
if $PROGRAM_NAME == __FILE__
  VmGen.build
  VmGen::READS.each { |name, reads| puts name; VmGen.herd_bench(name == "動かすだけ" ? [16, 64, 256, 1024, 4096, 8192] : [16, 256, 4096], reads) }
end
