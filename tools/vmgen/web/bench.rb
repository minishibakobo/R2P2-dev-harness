# 噴水の 1 コマを、生成した VM と公式の VM (PicoRuby の C の VM) で比べる (Ruby コード): PICORUBY=<host の picoruby> ruby tools/vmgen/web/bench.rb
# 出すのは 1 コマのミリ秒 (粒を作る分は入らない。3 回の一番速い値)。終わりの画面が全部同じでなければ止まる
require_relative "demo"
module WebDemo
  module_function

  def native
    (each, dev), (loop_,) = %w[dots.rb dots_while.rb].map { |f| start(f) }
    both = each.select { |k, v| loop_[k] == v }
    { base: both, each: each.reject { |k, v| both[k] == v }, while: loop_.reject { |k, v| both[k] == v } }.each { |n, w| File.binwrite("#{OUT}/#{n}.bin", Zlib.gunzip(Base64.decode64(pack(w)))) }
    File.write("#{OUT}/dev.txt", dev.join(" "))
    VmGen.put("#{OUT}/vm_gen.c", VmGen::C.new(VmGen.profile(S.ucode), herd: VmGen::FlockVm.new(VmGen.herd_sources)).source)
    layout
    system(ENV.fetch("CC", "cc"), "-O2", "-g", "-w", "-fno-strict-aliasing", "-fwrapv", "-ffp-contract=off", "-DVM_SLICE", "-DMEM_BYTES", "-I#{__dir__}/..", "-I#{OUT}", "-o", "#{OUT}/native", "#{OUT}/vm_gen.c", "#{__dir__}/web.c", "#{__dir__}/native.c") || raise("cc failed")
  end

  def ours(mode, n, frames) = Array.new(3) { `#{OUT}/native #{mode} #{n} #{frames} #{OUT}`.split.then { |t, s| [t.to_f, s.to_i] } }.min

  # 公式の VM: 同じソースの終わりだけを変える (コマの数で止め、画面をまぜた数を出す)
  def finite(file, n, frames)
    src = File.read(File.join(__dir__, file)).sub("12345678", n.to_s).sub("while true\n", "frame = 0\nwhile frame < #{frames}\n").sub("  LCD.put(0, 0, 1)\n", "  LCD.put(0, 0, 1)\n  frame += 1\n")
    "class LCD\n  def self.put(x, y, c)\n  end\nend\n#{src}t = 0\nscreen.each { |c| t = (t * 31 + c) & 65535 }\nputs t\n"
  end

  def official(file, n, frames)
    a, b = [1, frames].map do |k|
      File.write(path = "#{OUT}/official.rb", finite(file, n, k))
      Array.new(3) do
        t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        out = IO.popen({ "PICORUBY_HEAP_SIZE" => "61440" }, [ENV.fetch("PICORUBY"), path], err: %i[child out], &:read)
        [Process.clock_gettime(Process::CLOCK_MONOTONIC) - t, Integer(out)]
      end.min
    end
    [(b[0] - a[0]) * 1e3 / (frames - 1), b[1]]
  end

  def bench
    native
    puts %w[粒 群れ 1個ずつ while 公式each 公式while].join("\t")
    { 100 => 2000, 1000 => 400, 5000 => 80, 20_000 => 24, 50_000 => 12 }.each do |n, frames|
      r = %w[herd slow while].map { |m| ours(m, n, frames) } + %w[dots.rb dots_while.rb].map { |f| official(f, n, frames) }
      raise "#{n}: the screens differ #{r}" unless r.map(&:last).uniq.size == 1
      puts [n, *r.map { |t, _| format("%.4f", t) }].join("\t")
    end
  end
end
WebDemo.bench if $PROGRAM_NAME == __FILE__
