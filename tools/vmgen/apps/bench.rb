# いろいろな仕事で、生成した VM と公式の VM (PicoRuby の C の VM) を比べる (Ruby コード): PICORUBY=<host の picoruby> ruby tools/vmgen/apps/bench.rb [題材 ...]
# 1 歩 (STEPS の 1 回) の時間。歩数を変えた 2 回の差なので、起動と準備は入らない。5 回の一番速い値。出力が同じでなければ止まる
ENV["VMGEN_OUT"] ||= File.expand_path("../../../build/vmgen/apps", __dir__)
ENV["VMGEN_HERD"] = File.join(__dir__, "*.rb")
require_relative "../bench"
module VmGen
  STEPS_OF = { "floats" => 2000, "sheep" => 2000, "touch" => 4000, "pairs" => 200, "words" => 40_000, "tree" => 200, "few" => 400_000, "picky" => 2000, "fib" => 2000 }.freeze
  def self.apps
    puts %w[題材 群れ 1個ずつ 公式].join("\t")
    STEPS_OF.slice(*(ARGV.empty? ? STEPS_OF.keys : ARGV)).each do |name, steps|
      src = File.read(File.join(__dir__, "#{name}.rb"))
      ours, slow, theirs = [steps / 10, steps].map do |s|
        file = File.join(FileUtils.mkdir_p(D)[0], "app_#{name}_#{s}.rb")
        File.write(file, src.sub("STEPS", s.to_s))
        dir = start(File.read(file), "app_#{name}_#{s}")
        mine = ->(env) { Open3.capture3(env, "#{OUT}/vm", "#{dir}/start.hex", "#{dir}/dev.txt").then { |o, m,| [m[/insns ([\d.]+) s/, 1].to_f, o] } }
        [-> { mine.({}) }, -> { mine.({ "HERD_OFF" => "1" }) }, -> { upstream(file) }].map { |r| Array.new(5) { r.call }.min_by(&:first) }
      end.transpose
      raise "#{name}: outputs differ" unless [ours, slow, theirs].map { |r| r.map(&:last) }.uniq.size == 1
      us = [ours, slow, theirs].map { |a, b| (b[0] - a[0]) * 1e6 / (steps - steps / 10) }
      puts [name, *us.map { |x| format("%.3f", x) }].join("\t")
    end
  end
end
if $PROGRAM_NAME == __FILE__
  VmGen.build
  VmGen.apps
end
