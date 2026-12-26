# 生成した C の VM を参照と突き合わせる (Ruby コード): ruby tools/vmgen/check.rb [<プログラム.rb>[@<飛ばす命令>[+<比べる命令>]] ...]
# 参照を途中まで走らせた記憶から始めて、命令ごとの {pc, ci} と、終わりの記憶の全部を比べる (回路の core_accept と同じ物差し)
require_relative "build"
module VmGen
  S = FpgaV2::CoreSim
  module_function

  # firmware のメソッドを C で済ませると、そこに積まれるはずだった枠の残りかすが無い。だから使い終わった所だけは比べない: 走った context の
  # それぞれの枠の一時の場所 (局所変数より上、次の枠の手前まで)、一番上の枠より上の値と枠
  # C: include/mruby.h mrb_context
  def dead(mem, ctx, *seen)
    l = FpgaV2::Layout
    w = ->(at) { mem.byteslice(at, 4).unpack1("N") }
    # もう片付けた context と、広げて引っ越した前の場所: 返した記憶の中身
    gone = []
    gone << (seen[0]...seen[1]) if w[ctx + l::CTX_CI].zero? || w[ctx + l::CTX_STBASE] != seen[0]
    gone << (seen[2]...seen[3]) if w[ctx + l::CTX_CI].zero? || w[ctx + l::CTX_CIBASE] != seen[2]
    return gone if w[ctx + l::CTX_CI].zero?
    ci = w[ctx + l::CTX_CI]
    frames = (w[ctx + l::CTX_CIBASE]..ci).step(l::CI_SIZE).to_a
    stacks = frames.map { |f| w[f + l::CI_STACK] } << w[ctx + l::CTX_STEND]
    temps = frames.each_with_index.filter_map do |f, i|
      proc = w[f + l::CI_PROC]
      next if proc.zero?
      from = stacks[i] + mem.byteslice(w[proc + l::P_BODY] + l::I_NLOCALS, 2).unpack1("n") * l::VALUE
      from...stacks[i + 1] if from < stacks[i + 1]
    end
    # 終わりに並びを縮めた分も (見た時の終わりまで)
    [*gone, *temps, (ci + l::CI_SIZE)...[w[ctx + l::CTX_CIEND], seen[3]].max]
  end

  def check(src, dir, skip:, count:, again: 12)
    FileUtils.mkdir_p dir
    pcs = S.record(src, dir, skip: skip, count: count)
    out = File.join(dir, "vm_end.hex")
    o, = Open3.capture2e(File.join(OUT, "vm_trace"), "#{dir}/start.hex", "#{dir}/dev.txt", "#{dir}/trace.txt", out)
    # 区切りが、C で済ませたメソッドの途中に当たった: 少し先で切り直す
    return check(src, dir, skip: skip, count: count + 61, again: again - 1) if again.positive? && o.b.match?(/^between /n)

    # 終わりまで走った時は、参照の列も残っていないこと
    m = o.b.match(/^(same|halted) \d+ (\d+) insns/n)
    return o.b.scrub[-600..] || o.b.scrub unless m && (m[1] == "same" || File.foreach("#{dir}/trace.txt").count == m[2].to_i)

    want = File.binread(File.join(dir, "end.bin"))
    holes = o.b.scan(/^ctx (\d+) (\d+) (\d+) (\d+) (\d+)/n).flat_map { |c| dead(want, *c.map(&:to_i)) }
    bad = S.memory_differences(want, out, pcs).reject { |d| holes.any? { |r| r.cover?(d.to_i(16)) } }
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
