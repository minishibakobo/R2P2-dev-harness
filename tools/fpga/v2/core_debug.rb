# v2 のコアの突き合わせで食い違った所を追う道具 (使い方は skill r2p2-v2)。<load> は fpga/v2/loads の名前か .rb の path
#   ruby tools/fpga/v2/core_debug.rb run <load> [skip] [count] [stall]   突き合わせと、命令ごとの cycle
#   ruby tools/fpga/v2/core_debug.rb bisect <load> [skip] [count]        最初に食い違う命令の数を二分で探し、その状態を last/ に残す
#   ruby tools/fpga/v2/core_debug.rb trace [n]                           last/ の終わりの n 命令を、マイクロ命令ごとに出す
#   ruby tools/fpga/v2/core_debug.rb watch <番地>                        last/ の間の、その 8 バイトへの書き (窓の書き戻しも)
#   ruby tools/fpga/v2/core_debug.rb profile <load> [skip] [count]       通った手順ごとの cycle
# 参照の途中の記憶は時刻を含むので、走らせるたびに少し違う。食い違いが出た時の状態 (start.hex、trace.txt、end.bin) は消さずに使う
require_relative "core_sim"
require_relative "cost"

module FpgaV2
  module CoreDebug
    DIR = File.join(CoreSim::ROOT, "tmp/work/core")
    LAST = File.join(DIR, "last")

    module_function

    def source(name) = File.file?(name) ? File.read(name) : Cost.load_source(name, 100_000)
    def dir(name, *key) = File.join(DIR, [File.basename(name, ".rb"), *key].join("_"))
    def check(name, skip, count, stall: false) = CoreSim.check(source(name), dir(name, skip, count, stall ? 1 : 0), skip: skip, count: count, stall: stall)

    def run(name, skip = 1_500_000, count = 60_000, stall = 0)
      r = check(name, skip.to_i, count.to_i, stall: stall.to_i == 1)
      puts r.text
      return keep(dir(name, skip, count, stall)) unless r.insns
      puts format("%d insns %d cycles, %.2f cycles/insn", r.insns, r.cycles, r.cycles.fdiv(r.insns))
      puts r.ops.sort_by { |_, (_, c)| -c }.first(24).map { |k, (n, c)| format("%s %dx%.1f", k, n, c.fdiv(n)) }.join(", ")
      keep(dir(name, skip, count, stall)) unless r.ok
    end

    def keep(from)
      FileUtils.rm_rf LAST
      FileUtils.cp_r from, LAST
      puts "kept in #{LAST.delete_prefix("#{CoreSim::ROOT}/")}"
    end

    def bisect(name, skip = 1_500_000, count = 60_000)
      CoreSim.sim_bin
      Build.booted(heap_size: CoreSim::HEAP)
      lo, hi, text = 0, count.to_i, nil
      while hi - lo > 1
        points = (1..4).map { |k| lo + (hi - lo) * k / 5 }.uniq - [lo, hi]
        rs = points.map { |c| Thread.new { [c, check(name, skip.to_i, c)] } }.map(&:value)
        good = rs.select { |_, r| r.ok }.map(&:first).max
        bad = rs.reject { |_, r| r.ok }.min_by(&:first)
        lo = [lo, good || lo].max
        hi, text = bad[0], bad[1].text if bad && bad[0] > lo
        lo = [lo, hi - 1].min
        points.each { |c| FileUtils.rm_rf dir(name, skip, c, 0) }
      end
      r = check(name, skip.to_i, hi)
      puts "first bad count #{hi}: #{r.ok ? "(this run agrees: the state differs from run to run) #{text}" : r.text}"
      keep(dir(name, skip, hi, 0))
      insns(8)
    end

    # last/ の終わりの n 命令
    def insns(n)
      mem = File.binread(File.join(LAST, "end.bin"))
      File.readlines(File.join(LAST, "trace.txt")).last(n).each do |l|
        pc, ci = l.split.map(&:hex)
        at = CoreSim.phys(pc)
        puts format("%x ci %x stack %x %s %s", pc, ci, mem[CoreSim.phys(ci) + Layout::CI_STACK, 4].unpack1("N"), Ops::NAMES[mem.getbyte(at)], mem[at + 1, 5].unpack("C*").inspect)
      end
    end

    def sim(from)
      n = File.foreach(File.join(LAST, "trace.txt")).count
      args = %w[start.hex trace.txt out2.hex].map { |f| File.join(LAST, f) }
      IO.popen([CoreSim.sim_bin, "+MEM=#{args[0]}", "+TRACE=#{args[1]}", "+OUT=#{args[2]}", "+AI=#{ENV['AI'] || 0}", "+DEV=#{File.join(LAST, 'dev.txt')}", "+DEBUG=#{from.(n)}", *("+WATCH=#{ENV['WATCH']}" if ENV["WATCH"])]).each_line do |l|
        yield l
        break if l.start_with?("SAME") # 後の行は、止まるまでの間に次の命令を比べた物
      end
    end

    def trace(n = 1)
      sim(->(all) { all - n.to_i + 1 }) { |l| puts l.sub(/^U (\d+)/) { CoreSim.ucode.where($1.to_i) } if l.match?(/^U|SAME|DIFF|ERR|STUCK|Fatal/) }
    end

    def watch(at)
      ENV["WATCH"] = at
      sim(->(all) { all + 1 }) { |l| puts l.sub(/u (\d+)/) { CoreSim.ucode.where($1.to_i) } if l.start_with?("WRITE") }
    end

    def profile(name, skip = 1_500_000, count = 20_000)
      check(name, skip.to_i, count.to_i)
      keep(dir(name, skip, count, 0))
      names = CoreSim.ucode.labels.group_by { |_, v| v }.transform_values { |x| x.map(&:first).last }
      total = Hash.new { |h, k| h[k] = [0, 0] }
      insn = path = start = nil
      sim(->(_) { 0 }) do |l|
        m = l.match(/^U (\d+) cycle (\d+) insn (\d+)/) or next
        at, cycle, k = m.captures.map(&:to_i)
        if k != insn
          if insn
            total[path.join(">")][0] += 1
            total[path.join(">")][1] += cycle - start
          end
          insn, path, start = k, [], cycle
        end
        label = names[at] or next
        path << label if path.size < 2 || (path.size < 4 && (label.start_with?("__fpga") || %i[search call_full call_extend].include?(label)))
      end
      sum = total.values.sum(&:last)
      total.sort_by { |_, (_, c)| -c }.first(30).each { |k, (n, c)| puts format("%5.1f%% %6d x %6.1f %s", 100.0 * c / sum, n, c.fdiv(n), k) }
    end
  end
end

if $PROGRAM_NAME == __FILE__
  command, *args = ARGV
  abort File.readlines(__FILE__).take_while { |l| l.start_with?("#") }.join unless %w[run bisect trace watch profile].include?(command)
  FpgaV2::CoreDebug.public_send(command, *args)
end
