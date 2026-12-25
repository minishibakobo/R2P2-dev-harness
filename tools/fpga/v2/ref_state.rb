# 参照 v2 の状態の受け渡し (Ruby コード、CRuby と Spinel の両方で走る)。ref_native.rb が、CRuby の Ref の状態を native の process に渡し、
# 走り終えた状態を受け取るのに使う。dir の中の file: mem (記憶)、console (出力)、state (1 行に 1 つ「名前 数...」)。
# 名前の cache (@sym_ids、@fpga_syms) と命令の cache (@dcache) は記憶から作り直せるので渡さない
module FpgaV2
  class Board
    def dump_state(out)
      out << "board #{@until_ms.nil? ? -1 : @until_ms} #{@out} #{@dir} #{@pull_up} #{@pull_down} #{@ticks} #{@irq} #{@rng} #{@drive} #{@level} #{@stim_next}"
      @stim.each { |e| out << "stim #{e[0]} #{e[1]} #{e[2]}" }
      @log.each { |e| out << "log #{e[0]} #{e[1]} #{e[2]} #{e[3]} #{e[4]}" }
      nil
    end

    def load_state(v)
      @until_ms = v[0].to_i.negative? ? nil : v[0].to_i
      @out = v[1].to_i
      @dir = v[2].to_i
      @pull_up = v[3].to_i
      @pull_down = v[4].to_i
      @ticks = v[5].to_i
      @irq = v[6].to_i
      @rng = v[7].to_i
      @drive = v[8].to_i
      @level = v[9].to_i
      @stim_next = v[10].to_i
      @stim.clear
      @log.clear
      nil
    end

    def load_stim(v)
      @stim << [v[0].to_i, v[1].to_i, v[2].to_i]
      nil
    end

    def load_log(v)
      @log << [v[0].to_i, v[1].to_i, v[2].to_i, v[3].to_i, v[4].to_i]
      nil
    end
  end

  class Ref
    def dump_state(dir)
      File.binwrite(File.join(dir, "mem"), @m.get_string)
      File.binwrite(File.join(dir, "console"), @console)
      out = []
      f = @f
      out << "regs #{@max} #{@steps} #{@ctx} #{@stbase} #{@stend} #{@ciend} #{f.nil? ? 0 : f.addr} #{@ai} #{@pc_next} #{@run_insns} #{@jumped ? 1 : 0}"
      out << "count #{@n_insn} #{@n_prim} #{@n_call} #{@n_hit} #{@n_trap} #{@arena_max}"
      out << "op_trap #{@n_op_trap.join(' ')}"
      @stats.each { |k, n| out << "stat_#{k} #{n}" }
      @cache.each { |k, v| out << "cache #{k} #{v}" }
      dump_check(out)
      board.dump_state(out)
      File.write(File.join(dir, "state"), out.join("\n") + "\n")
      nil
    end

    def load_state(dir)
      @m.set_string(File.binread(File.join(dir, "mem")))
      @console = File.binread(File.join(dir, "console")).b
      @stats.clear
      @cache.clear
      File.read(File.join(dir, "state")).each_line do |line|
        w = line.split(" ")
        load_line(w[0].to_s, w.drop(1).map(&:to_i))
      end
      nil
    end

    def load_line(name, v)
      case name
      when "regs"
        @max = v[0].to_i
        @steps = v[1].to_i
        @ctx = v[2].to_i
        @stbase = v[3].to_i
        @stend = v[4].to_i
        @ciend = v[5].to_i
        @f = v[6].to_i.zero? ? nil : Ci.new(self, v[6].to_i)
        @ai = v[7].to_i
        @pc_next = v[8].to_i
        @run_insns = v[9].to_i
        @jumped = v[10] == 1
      when "count"
        @n_insn = v[0].to_i
        @n_prim = v[1].to_i
        @n_call = v[2].to_i
        @n_hit = v[3].to_i
        @n_trap = v[4].to_i
        @arena_max = v[5].to_i
      when "op_trap" then v.each_with_index { |n, k| @n_op_trap[k] = n }
      when "cache" then @cache[v[0].to_i] = v[1].to_i
      when "board" then board.load_state(v)
      when "stim" then board.load_stim(v)
      when "log" then board.load_log(v)
      else
        if name.start_with?("stat_") then @stats[name.delete_prefix("stat_").to_sym] = v[0].to_i
        else load_check(name, v)
        end
      end
      nil
    end

    # GC の検査の状態 (gc_check.rb)。検査の無い参照は持たない
    def dump_check(_out) = nil
    def load_check(name, _v) = raise(Error, "unknown state #{name}")
  end
end
