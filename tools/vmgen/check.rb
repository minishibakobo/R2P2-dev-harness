# 生成した C の VM を参照と突き合わせる (Ruby コード): ruby tools/vmgen/check.rb [<プログラム.rb>[@<飛ばす命令>[+<比べる命令>]] ...]
# 参照を途中まで走らせた記憶から始めて、命令ごとの {pc, ci} と、終わりの記憶の全部を比べる (回路の core_accept と同じ物差し)
require_relative "build"
module VmGen
  S = FpgaV2::CoreSim unless const_defined?(:S, false)
  module_function

  # 参照の側の掃除: 呼び出しから戻った時、使い終わった一時のレジスタを、枠に入った時、まだ書いていないレジスタを nil にする (vm_body.h の clean と同じ)
  module Clean
    L = FpgaV2::Layout
    def place(ctx) = [r32(ctx + L::CTX_CIBASE), r32(ctx + L::CTX_STBASE)]

    def step
      ctx = @ctx
      ci = @f.addr
      at = place(ctx)
      super
      return if @ctx != ctx || @f.addr == ci || place(ctx) != at # 引っ越した時は掃除しない

      if @f.addr < ci then at = r32(@f.addr + L::CI_SIZE + L::CI_STACK) + L::VALUE
      elsif r32(@f.addr + L::CI_PC) == r32(@f.irep + L::I_ISEQ) # 頭から入った枠: self、引数、キーワード、ブロックの後ろ
        n = r8(@f.addr + L::CI_N)
        at = @f.base + (2 + (n & 15 == 15 ? 1 : n & 15) + (n >> 4 & 1)) * L::VALUE
        # 呼んだ枠との間のすき間も (罠の窓は 1 つ空ける)
        by = @f.addr - L::CI_SIZE
        proc = r32(by + L::CI_PROC)
        # 渡された引数がレジスタの数より多いと、ENTER が並べるまでは、その上にも生きた引数がある
        k = r8(by + L::CI_N)
        given = 2 + (k & 15 == 15 ? 1 : k & 15) + (k >> 4 & 1)
        gap = proc.zero? ? @f.base : r32(by + L::CI_STACK) + [r16(r32(proc + L::P_BODY) + L::I_NREGS), given].max * L::VALUE
        @m.clear(0, gap, @f.base - gap) if gap < @f.base
      else return
      end
      to = @f.base + r16(@f.irep + L::I_NREGS) * L::VALUE
      @m.clear(0, at, to - at) if at < to
    end
  end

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
    stacks = frames.map { |f| w[f + l::CI_STACK] } << [w[ctx + l::CTX_STEND], seen[1]].max # 終わりに縮めた分も
    temps = frames.each_with_index.filter_map do |f, i|
      proc = w[f + l::CI_PROC]
      next if proc.zero?
      from = stacks[i] + mem.byteslice(w[proc + l::P_BODY] + l::I_NLOCALS, 2).unpack1("n") * l::VALUE
      from...stacks[i + 1] if from < stacks[i + 1]
    end
    # 罠の続きの語 (CI_CA から CI_CRET) は、続き (CI_CONT) がある枠だけの物。無い枠に残っているのは、前にここを使った罠の書き残しで、読まれない。
    stale = frames.filter_map { |f| (f + l::CI_CA)...(f + l::CI_CDST) if mem.getbyte(f + l::CI_CONT).zero? }
    # 終わりに並びを縮めた分も (見た時の終わりまで)
    [*gone, *temps, *stale, (ci + l::CI_SIZE)...[w[ctx + l::CTX_CIEND], seen[3]].max]
  end

  def check(src, dir, skip:, count:)
    FileUtils.mkdir_p dir
    pcs = S.record(src, dir, skip: skip, count: count, settle: true, with: Clean)
    out = File.join(dir, "vm_end.hex")
    o, = Open3.capture2e(File.join(OUT, "vm_trace"), "#{dir}/start.hex", "#{dir}/dev.txt", "#{dir}/trace.txt", out)
    # between: C で済ませたメソッドの後で列が終わった (参照もそのメソッドを終えた所で切ってある)。終わりまで走った時は、参照の列も残っていないこと
    m = o.b.match(/^(same|between|halted) \d+ (\d+) insns/n)
    return o.b.scrub[-600..] || o.b.scrub unless m && (m[1] != "halted" || File.foreach("#{dir}/trace.txt").count == m[2].to_i)

    want = File.binread(File.join(dir, "end.bin"))
    holes = o.b.scan(/^ctx (\d+) (\d+) (\d+) (\d+) (\d+)/n).flat_map { |c| dead(want, *c.map(&:to_i)) }
    # GC の arena の、今の数 (gc_arena_idx) より上。前に守っていた物の番地が残っているだけで、読む前に必ず書く
    im = ->(k) { want.byteslice(FpgaV2::Layout::IMG.fetch(k) * 4, 4).unpack1("N") }
    holes << ((im[:gc_arena] + im[:gc_arena_idx] * 4)...(im[:gc_arena] + im[:gc_arena_capa] * 4))
    # 走っている context の一番上の枠の pc は、次に呼ぶ時に書いてから使う (C で済ませた罠は書かない)。下の 32 bit だけを比べない
    ctx = want.byteslice(FpgaV2::Layout::IMG.fetch(:c) * 4, 4).unpack1("N")
    pcs += [want.byteslice(ctx + FpgaV2::Layout::CTX_CI, 4).unpack1("N") + FpgaV2::Layout::CI_PC]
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
