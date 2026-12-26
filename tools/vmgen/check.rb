# 生成した C の VM を参照と突き合わせる (Ruby コード): ruby tools/vmgen/check.rb [<プログラム.rb>[@<飛ばす命令>[+<比べる命令>]] ...]
# 参照を途中まで走らせた記憶から始めて、命令ごとの {pc, ci} と、終わりの記憶の全部を比べる (回路の core_accept と同じ物差し)
require_relative "build"
module VmGen
  S = FpgaV2::CoreSim
  module_function

  def check(src, dir, skip:, count:)
    FileUtils.mkdir_p dir
    pcs = S.record(src, dir, skip: skip, count: count)
    out = File.join(dir, "vm_end.hex")
    o, = Open3.capture2e(File.join(OUT, "vm_trace"), "#{dir}/start.hex", "#{dir}/dev.txt", "#{dir}/trace.txt", out)
    # 終わりまで走った時は、参照の列も残っていないこと
    m = o.b.match(/^(same|halted) \d+ (\d+) insns/n)
    return o.b.scrub[-600..] || o.b.scrub unless m && (m[1] == "same" || File.foreach("#{dir}/trace.txt").count == m[2].to_i)

    bad = S.memory_differences(File.binread(File.join(dir, "end.bin")), out, pcs)
    bad.empty? ? "same #{m[2]} insns#{" to the end" if m[1] == "halted"}" : "memory differs: #{bad.first(8).join(', ')} (#{bad.size} words)"
  ensure
    (ENV["KEEP"] ? [] : %w[start.hex end.bin vm_end.hex]).each { |n| FileUtils.rm_f File.join(dir, n) }
  end
end
if $PROGRAM_NAME == __FILE__
  VmGen.build
  $stdout.sync = true
  # 引数は <プログラム.rb>[@<飛ばす命令>[+<比べる命令>]] の並び。無ければ programs の全部
  jobs = (ARGV.empty? ? Dir[File.join(VmGen::S::ROOT, "fpga/v2/programs/*.rb")] : ARGV).each_with_index.map do |a, i|
    file, at = a.split("@")
    skip, count = at.to_s.split("+").map(&:to_i)
    [File.read(file), File.basename(file, ".rb"), "tmp/work/vmgen/check_#{i}", skip || 0, count || 3_000_000]
  end
  # 4 つの process に配る (参照が 1 つで 1 core を使う)
  pids = Array.new(4) { |k| jobs.each_slice(4).filter_map { |s| s[k] } }.reject(&:empty?).map do |mine|
    fork do
      bad = mine.count do |src, name, dir, skip, count|
        said = VmGen.check(src, dir, skip: skip, count: count)
        puts "#{name}: #{said}"
        !said.start_with?("same")
      end
      exit!(bad.zero?)
    end
  end
  exit(pids.map { |pid| Process.wait(pid); $?.success? }.all?)
end
