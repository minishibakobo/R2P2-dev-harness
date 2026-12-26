# 噴水の粒 1 個・1 コマに走る機械語の数を、関数ごとに (Ruby コード、valgrind)。時間と違って、ほかの物が走っていても揺れない
# 先に bench.rb を 1 度回しておく: PICORUBY=<host の picoruby> ruby tools/vmgen/web/profile.rb
require_relative "bench"
module WebDemo
  N = 1000
  FRAMES = [2, 22].freeze # 差を取るので、起動と粒を作る分は入らない
  module_function

  def counted(name, k, *cmd)
    file = "#{OUT}/cg_#{name}_#{k}"
    system({ "PICORUBY_HEAP_SIZE" => "61440" }, "valgrind", "--tool=callgrind", "--callgrind-out-file=#{file}", *cmd, out: File::NULL, err: File::NULL) || raise("#{name} failed")
    `callgrind_annotate --threshold=100 #{file}`.b.scan(/^\s*([\d,]+) \([ \d.]+%\)\s+(?:.*?:)?(\S+)(?: \[.*)?$/n).each_with_object(Hash.new(0)) { |(n, fn), h| h[fn] += n.delete(",").to_i }
  end

  def profile
    jobs = %w[herd slow while].to_h { |m| [m, ->(k) { ["#{OUT}/native", m, N.to_s, k.to_s, OUT] }] }
    { "official_each" => "dots.rb", "official_while" => "dots_while.rb" }.each do |m, f|
      FRAMES.each { |k| File.write("#{OUT}/#{m}_#{k}.rb", finite(f, N, k)) }
      jobs[m] = ->(k) { [ENV.fetch("PICORUBY"), "#{OUT}/#{m}_#{k}.rb"] }
    end
    jobs.map { |m, cmd| [m, FRAMES.map { |k| Thread.new { counted(m, k, *cmd.(k)) } }] }.each do |m, ts|
      a, b = ts.map(&:value)
      per = b.to_h { |fn, n| [fn, (n - a[fn]).fdiv(N * (FRAMES[1] - FRAMES[0]))] }
      puts "#{m}\t#{per.values.sum.round}"
      per.sort_by { |_, v| -v }.each { |fn, v| puts "\t#{fn}\t#{v.round(1)}" if v >= 1 }
    end
  end
end
WebDemo.profile if $PROGRAM_NAME == __FILE__
