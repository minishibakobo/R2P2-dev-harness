# v2 のコア、cache、PSRAM の口、時計、装置を束ねた回路 (rite_v2_sys) で、起動の直後の像から app を走らせ、
# ピン・画面・音の行を host の PicoRuby と比べる (rake fpga:v2:sys)。
#
# 参照と host の時刻は命令の数で進むが、この回路の時刻は本当の時計 (4 ms ごとの tick) で、起動や絵の書き出しに実時間がかかる。
# 比べるのは、時刻を除いた行の並び (ボタンの行と app の行を別に) と、時刻の差が SLACK_MS に収まること。
# 遅れのせいでボタンが host と違う周回に入ると、app の行は正しくても変わる。その時は、ボタンが回路で入ったのと同じ
# app の行の間に host でも入るように stim の時刻を動かし、host を走らせ直して全部の行を比べる (Result#moved が動かした数)。
# 何も書かない周回をまたぐずれは行の間では分からないので、まだ違えば、その前のボタンを tick ずつ SLACK_MS まで動かして、
# host が同じ行を出す押し方を探す。見つからなければ違いのまま
require_relative "core_sim"
require_relative "pins"

module FpgaV2
  module SysSim
    ROOT = CoreSim::ROOT
    BUILD = CoreSim::BUILD
    RTL = %w[rite_v2_int rite_v2_window rite_v2_fetch rite_v2_core rite_icache rite_dcache rite_mem_port rite_mem rite_v2_sys rite_mmio].map { |n| "fpga/rtl/#{n}.sv" }.freeze
    TB = ["fpga/tb/psram_ctrl_model.sv", CoreSim::BOOKS_TB, "fpga/tb/rite_v2_sys_tb.sv"].freeze
    TOP = "rite_v2_sys_tb"
    SLACK_MS = 100
    LINE = /\A(?:pin|lcd|psg) (\d+) /
    Result = Struct.new(:name, :ok, :text, :ref, :lines, :insns, :cycles, :busy, :lag, :moved, keyword_init: true)

    module_function

    def sim_bin = CoreSim.build_lock { build_sim }

    def build_sim
      pkg, hex = CoreSim.write_ucode
      out = File.join(BUILD, "sys/#{TOP}")
      srcs = [pkg, FpgaMmio::PKG, *(RTL + TB).map { |f| File.join(ROOT, f) }]
      return out if File.file?(out) && srcs.all? { |s| File.mtime(s) <= File.mtime(out) }

      FileUtils.rm_rf File.dirname(out)
      o, st = Open3.capture2e("verilator", "--binary", "--timing", "-Wall", "-Wno-UNUSEDPARAM", "-Wno-UNUSEDSIGNAL", "-Wno-SYNCASYNCNET", "-j", "0", "-O3",
                              "--x-assign", "fast", "--x-initial", "fast", "-CFLAGS", "-O2 -march=native", "-MAKEFLAGS", "OPT_FAST=-O2 OPT_SLOW=-O1",
                              "--Mdir", File.dirname(out), "--top-module", TOP, "-o", TOP, "-GUCODE=\"#{hex}\"", "-GBOP_ADDR=#{Layout::IMG.fetch(:bop_redefined) * Layout::WORD}", *srcs)
      raise CoreSim::Error, "verilator failed:\n#{o}" unless st.success?
      out
    end

    # app を回路で until_ms まで。印字の全部の行
    def run(mrb, dir, stim: nil, until_ms: FpgaRite::UNTIL_MS, video: true, load: false, books: false)
      FileUtils.mkdir_p dir
      Build.with_booted([mrb], max_steps: 0, heap_size: CoreSim::HEAP) { |r| CoreSim.write_state(r, dir) }
      o, = Open3.capture2e(sim_bin, "+MEM=#{dir}/start.hex", "+UNTIL=#{until_ms}", *("+STIM=#{stim}" if stim), *("+VIDEO=1" if video), *("+LOAD=1" if load), *("+BOOKS=1" if books))
      o.lines(chomp: true)
    end

    def check(rb, dir, until_ms: FpgaRite::UNTIL_MS, **opts)
      name = File.basename(rb, ".rb")
      out = run(Build.compile([rb]), dir, stim: FpgaRite.stim_path(rb), until_ms: until_ms, **opts)
      got = out.grep(LINE)
      want = FpgaRite.host(rb, until_ms: until_ms)
      last = out.reverse.find { |l| l.start_with?("END", "ERROR") } || out.last(3).join(" / ")
      n = last.scan(/(\w+) (\d+)/).to_h { |k, v| [k, v.to_i] }
      File.write(File.join(dir, "sys.txt"), "#{out.join("\n")}\n")
      # ボタンの行は stim の時刻に出て、app の行は遅れるので、並びは別に比べる
      stim = Pins.stim(rb)
      pressed = stim.map { |_, pin, _| pin }.uniq
      button = ->(l) { l.start_with?("pin ") && pressed.include?(l.split[2].to_i) }
      bad, lag = compare(got, want, button, until_ms)
      moved = 0
      if bad && !stim.empty?
        want, moved, rows = align(rb, dir, stim, got, want, button, until_ms)
        bad, lag = compare(got, want, button, until_ms)
        want, moved = search(rb, dir, rows, moved, got, want, button, until_ms) if bad
        bad, lag = compare(got, want, button, until_ms)
      end
      File.write(File.join(dir, "host.txt"), "#{want.join("\n")}\n")
      Result.new(name: name, ok: bad.nil? && last.start_with?("END"), text: bad || last, ref: want.size, lines: got.size, insns: n["insns"], cycles: n["cycles"], busy: n["busy"], lag: lag, moved: moved)
    end

    def compare(got, want, button, until_ms)
      diffs = [got, want].map { |lines| lines.partition(&button) }.transpose.map { |a, b| difference(a, b, until_ms) }
      [diffs.filter_map(&:first).first, diffs.map(&:last).max]
    end

    # stim を前から 1 つずつ、回路で入った app の行の間へ動かして host を走らせ直す。[host の行, 動かした数]。
    # host のその 2 行が同じ ms なら間に入れられないので、動かさない (違いとして残る)
    def align(rb, dir, stim, got, want, button, until_ms)
      place = ->(lines) { lines.each_with_index.filter_map { |l, i| i if button[l] }.each_with_index.map { |i, j| i - j } }
      rows = stim.map(&:dup)
      moved = 0
      core = place[got]
      core.each_with_index do |k, j|
        break if rows[j].nil?
        next if place[want][j] == k
        before, after = [k - 1, k].map { |i| i.negative? ? 0 : want.reject(&button)[i]&.[](LINE, 1)&.to_i }
        next unless before && after && after - before > 1
        rows[j][0] = (before + after) / 2
        rows[(j + 1)..].each { |r| r[0] = [r[0], rows[j][0]].max }
        moved += 1
        path = File.join(dir, "aligned.stim")
        File.write(path, rows.map { |r| "#{r.join(' ')}\n" }.join)
        want = FpgaRite.host(rb, until_ms: until_ms, stim: path)
      end
      [want, moved, rows]
    end

    # 時刻を除いた app の行が、始めから幾つ同じか
    def same_lines(got, want, button)
      a, b = [got, want].map { |lines| lines.reject(&button).map { |l| l.sub(LINE) { |x| x.split.first } } }
      a.zip(b).index { |x, y| x != y } || a.size
    end

    # 最初に違う行の前の、一番近いボタンの変化を動かして、同じ行が伸びる時刻を探す。[host の行, 動かした数]
    def search(rb, dir, rows, moved, got, want, button, until_ms)
      path = File.join(dir, "aligned.stim")
      loop do
        n = same_lines(got, want, button)
        apps = got.reject(&button)
        break if n >= apps.size
        at = got.each_index.reject { |i| button[got[i]] }[n]
        j = got.first(at).count(&button) - 1
        break if j.negative? || rows[j].nil?
        found = (1..SLACK_MS / 4).flat_map { |k| [k * 4, -k * 4] }.find do |d|
          try = rows.map(&:dup)
          try[j][0] += d
          next if try[j][0].negative? || !try.map(&:first).each_cons(2).all? { |x, y| x <= y }
          File.write(path, try.map { |r| "#{r.join(' ')}\n" }.join)
          now = FpgaRite.host(rb, until_ms: until_ms, stim: path)
          next unless same_lines(got, now, button) > n
          rows, want = try, now
        end
        break unless found
        moved += 1
      end
      [want, moved]
    end

    # 時刻を除いた並びが同じで、時刻の差が SLACK_MS までなら [nil, 一番大きい差]。違えば説明。
    # until_ms の近くは、遅れの分だけ回路の行が足りなくてよい
    def difference(got, want, until_ms)
      lag = 0
      [got.size, want.size].max.times do |i|
        a, b = got[i], want[i]
        return ["line #{i + 1}: core #{a.inspect}, host has no more lines", lag] if b.nil?
        ms = b[LINE, 1].to_i
        return [ms >= until_ms - SLACK_MS ? nil : "line #{i + 1}: the core has no more lines, host #{b.inspect}", lag] if a.nil?
        late = a[LINE, 1].to_i - ms
        lag = [lag, late.abs].max
        same = a.sub(LINE) { |x| x.split.first } == b.sub(LINE) { |x| x.split.first }
        return ["line #{i + 1}: core #{a.inspect}, host #{b.inspect}", lag] unless same && late.abs <= SLACK_MS
      end
      [nil, lag]
    end
  end
end
