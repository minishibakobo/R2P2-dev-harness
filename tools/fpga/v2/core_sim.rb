# v2 のコアの回路 (rite_v2_core) を参照と命令ごとに突き合わせる。参照をプログラムの途中まで走らせ、その記憶から回路を始めて count 命令走らせ、
# 命令ごとの {pc, ci} と、終わりの記憶の全部を比べる
require "fileutils"
require "open3"
require_relative "build"
require_relative "ucode"
require_relative "../mmio"

module FpgaV2
  module CoreSim
    ROOT = File.expand_path("../../..", __dir__)
    BUILD = File.join(ROOT, "build/fpga/v2core")
    RTL = %w[rite_v2_int rite_v2_window rite_v2_fetch rite_v2_core].map { |n| "fpga/rtl/#{n}.sv" }.freeze
    TB = "fpga/tb/rite_v2_core_tb.sv"
    HEAP = 5 * 1024 * 1024 # 板の 8 MB に収まる pool
    POOL_PHYS = 3 << 20 # rite_v2_core_tb.sv の phys と同じ
    PHYS_SIZE = 8 << 20
    class Error < StandardError; end

    module_function

    def ucode = @ucode ||= Ucode.build

    # マイクロ命令の記憶の中身と package を置く (変わった時だけ)
    def write_ucode
      pkg = File.join(BUILD, "rite_v2_ucode_pkg.sv")
      hex = File.join(BUILD, "ucode.hex")
      FileUtils.mkdir_p BUILD
      File.write(hex, ucode.hex) unless File.file?(hex) && File.read(hex) == ucode.hex
      text = ucode.package(Image::PRIMS)
      File.write(pkg, text) unless File.file?(pkg) && File.read(pkg) == text
      [pkg, hex]
    end

    def sim_bin
      pkg, hex = write_ucode
      out = File.join(BUILD, "verilator/rite_v2_core_tb")
      srcs = [pkg, FpgaMmio::PKG, *RTL.map { |f| File.join(ROOT, f) }, File.join(ROOT, TB)]
      return out if File.file?(out) && srcs.all? { |s| File.mtime(s) <= File.mtime(out) }

      FileUtils.rm_rf File.dirname(out)
      o, st = Open3.capture2e("verilator", "--binary", "--timing", "-Wall", "-Wno-UNUSEDPARAM", "-Wno-UNUSEDSIGNAL", "-Wno-SYNCASYNCNET", "-j", "0", "-O3", "--x-assign", "fast", "--x-initial", "fast", "-CFLAGS", "-O2 -march=native", "-MAKEFLAGS", "OPT_FAST=-O2 OPT_SLOW=-O1",
                              "--Mdir", File.dirname(out), "--top-module", "rite_v2_core_tb", "-o", "rite_v2_core_tb",
                              "-GUCODE=\"#{hex}\"", "-GBOP_ADDR=#{Layout::IMG.fetch(:bop_redefined) * Layout::WORD}", "-GINSNS_PER_TICK=#{Board::INSNS_PER_TICK}", *srcs)
      raise Error, "verilator failed:\n#{o}" unless st.success?
      out
    end

    # 参照の記憶 → 板の 8 MB (像は 0 から、pool は 3 MB から)
    def phys_image(mem)
      low = mem.get_string(0, POOL_PHYS)
      raise Error, "the image does not fit below the pool" unless mem.get_string(POOL_PHYS, Image::POOL_BASE - POOL_PHYS).count("\0") == Image::POOL_BASE - POOL_PHYS
      low + mem.get_string(Image::POOL_BASE, PHYS_SIZE - POOL_PHYS)
    end

    # 0 でない語だけの $readmemh の file
    def memh(bytes)
      last = -2
      out = +""
      bytes.unpack("Q>*").each_with_index do |w, i|
        next if w.zero?
        out << format("@%x\n", i) unless last + 1 == i
        out << format("%016x\n", w)
        last = i
      end
      out
    end

    # 走る命令ごとに {pc, ci} を記す。時刻の割り込みが命令の手前に入れば、記すのは割り込みの罠の 1 つ目の命令
    #
    # pcs {番地 => 値}: 回路の記憶と違ってよい ci->pc の語。参照は命令ごとに書き、回路はレジスタに持って、呼ぶ時と context を離れる時だけ書く。
    # 走っているフレームの pc に印を付け、フレームを積むか context を離れたら (回路も書くので) 外す。戻ったフレームの印は残る。
    # 記憶の写し (ci の並びを伸ばす時など) は印も写す。終わりに参照の値がその時のままの所だけを比べない (使い回された所は比べる)
    module Trace
      attr_accessor :lines, :pcs

      def step
        @entering = true
        at = @f.addr + Layout::CI_PC
        ctx = @ctx
        @pcs[at] = r32(at)
        super
        over = [Layout::TASK_STOPPED, Layout::FIBER_TERMINATED].include?(r32(ctx + Layout::CTX_STATUS)) # 終わった context の最後のフレームの pc は書かない
        left = @ctx != ctx && !over && r32(ctx + Layout::CTX_CI) + Layout::CI_PC >= at # 戻ったのでなく、置いて離れた
        if left || (@ctx == ctx && @f.addr + Layout::CI_PC == at + Layout::CI_SIZE) then @pcs.delete(at)
        else @pcs[at] = r32(at)
        end
      end

      def fetch
        if @entering
          @entering = false
          at = @f.addr + Layout::CI_PC
          @lines << format("%x %x\n", r32(at), @f.addr)
        end
        super
      end

      def prim_call(k, a, n)
        super
        return unless Image::PRIMS[k] == "__fpga_copy"

        dst, src, len = (1..3).map { |i| rval(a + i) }
        @pcs.keys.each { |at| @pcs[at - src + dst] = r32(at - src + dst) if at.between?(src, src + len - 4) } if len.positive?
      end
    end

    # 参照の今の状態を、回路の始まりの状態 (記憶と装置) として dir に置く。ai を返す
    def write_state(r, dir)
      File.write(File.join(dir, "start.hex"), memh(phys_image(r.instance_variable_get(:@m))))
      dev = %i[@out @dir @pull_up @pull_down @drive @level @ticks @irq @rng].map { |v| r.board.instance_variable_get(v) }
      File.write(File.join(dir, "dev.txt"), "#{[*dev, r.instance_variable_get(:@run_insns)].join(' ')}\n")
      r.ai
    end

    # 起動の直後から、プログラム (.mrb の並び) を回路だけで終わりまで (多くて max 命令)。[出力, 終わり方 (halted、limit、error ...), 命令, cycle]
    Free = Struct.new(:console, :how, :insns, :cycles, keyword_init: true)
    def free_run(programs, dir, max:, helpers: false)
      FileUtils.mkdir_p dir
      ai = Build.with_booted(programs, max_steps: 0, heap_size: HEAP, helpers: helpers) { |r| write_state(r, dir) }
      o, = Open3.capture2e(sim_bin, "+MEM=#{dir}/start.hex", "+DEV=#{dir}/dev.txt", "+AI=#{ai}", "+FREE=#{max}")
      text, last = o.b.split("\nFREE ", 2)
      how, insns, cycles = last.to_s.split
      Free.new(console: text, how: how ? last.lines.first.chomp : "no answer: #{o[-300..] || o}", insns: insns.to_i, cycles: cycles.to_i)
    ensure
      FileUtils.rm_f File.join(dir, "start.hex")
    end

    # src を skip 命令走らせた所から count 命令。dir に始めの記憶と装置、列、終わりの記憶を置く。ai と、ci->pc を比べない番地を返す
    def record(src, dir, skip:, count:)
      Build.with_booted([Build.compile_source(src)], max_steps: 4_000_000_000, heap_size: HEAP) do |r|
        go = lambda do |n|
          r.max = r.steps + n
          r.run
        rescue Ref::Error => e
          raise unless e.message.start_with?("step limit")
        end
        go.(skip)
        mem = r.instance_variable_get(:@m)
        ai = write_state(r, dir)
        r.extend(Trace)
        r.lines = []
        r.pcs = {}
        go.(count)
        File.write(File.join(dir, "trace.txt"), r.lines.join)
        File.binwrite(File.join(dir, "end.bin"), phys_image(mem))
        [ai, r.pcs.select { |at, pc| r.r32(at) == pc }.keys]
      end
    end

    # 回路の答え (:same か、違いの説明) と、命令ごとの cycle {名前 => [数, cycle]}
    Result = Struct.new(:ok, :text, :insns, :cycles, :ops, :irqs, keyword_init: true)
    def check(src, dir, skip:, count:, stall: false)
      FileUtils.mkdir_p dir
      ai, pcs = record(src, dir, skip: skip, count: count)
      out = File.join(dir, "out.hex")
      o, = Open3.capture2e(sim_bin, "+MEM=#{dir}/start.hex", "+TRACE=#{dir}/trace.txt", "+OUT=#{out}", "+AI=#{ai}", "+DEV=#{dir}/dev.txt", *(stall ? ["+STALL=1"] : []))
      m = o.match(/^SAME (\d+) insns (\d+) cycles/)
      return Result.new(ok: false, text: o.gsub(/u (\d+)/) { "u #{$1} #{ucode.where($1.to_i)}" }.strip) unless m
      ops = o.scan(/^op (\d+) (\d+) (\d+)/).to_h { |i, n, c| [Ops::NAMES[i.to_i], [n.to_i, c.to_i]] }
      bad = memory_differences(File.binread(File.join(dir, "end.bin")), out, pcs)
      Result.new(ok: bad.empty?, text: bad.empty? ? "same" : "memory differs: #{bad.first(12).join(', ')} (#{bad.size} words)", insns: m[1].to_i, cycles: m[2].to_i, ops: ops, irqs: o[/^IRQS (\d+)/, 1].to_i)
    end

    # 記憶の違う語。pcs (ci->pc の番地) の所は、下の 32 bit を比べない
    def memory_differences(want, out, pcs)
      skip = pcs.to_h { |at| [phys(at) / 8, true] }
      a = want.unpack("Q>*")
      b = File.foreach(out).reject { |l| l.start_with?("/", "@") }.flat_map { |l| l.split.map(&:hex) }
      a.each_index.reject { |i| a[i] == b[i] || (skip.key?(i) && (a[i] ^ b[i]) >> 32 == 0) }.map { |i| format("%x: %016x want %016x", logical(i * 8), b[i], a[i]) }
    end

    def phys(a) = a >= Image::POOL_BASE ? a - Image::POOL_BASE + POOL_PHYS : a
    def logical(a) = a >= POOL_PHYS ? a - POOL_PHYS + Image::POOL_BASE : a
  end
end
