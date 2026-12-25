# 資源の関所 (rake fpga:synth、docs/superpowers/plans/2026-09-27-fpga-v2.md)。RTL を sv2v で Verilog にし、yosys で数える。
#
# - 記憶: 割り当ての前 ($mem_v2) の大きさ・幅・読み出しポートの数・同期読みかを読み、Cyclone IV の M9K の構成から個数を出す。
#   yosys 0.33 の synth_intel の M9K の割り当ては実験的で個数が合わないので使わない。組み合わせ読みのポートを持つ記憶は M9K に
#   ならず flip-flop と mux になる (ASYNC_OK_BITS より大きければ関所で落とす)
# - 論理: synth_intel -family cycloneiv の cycloneiv_lcell_comb (LUT) と dffeas (FF)。LE はおおよそ max(LUT, FF)。
#   yosys は乗算を DSP に割り当てないので、乗算の module は blackbox にし、呼ぶ側が DSP の数を足す (MULT_DSP)
# - Gowin (ModRetro Chromatic の GW5A-25、関所の正。2026-12-17 に user が決めた): yosys の synth_gowin (0.33 は GW5A の family を
#   持たず汎用の Gowin で写す) の LUT1〜4 と ALU、FF (DFF*)、BSRAM (SP / SDP / DP / pROM の各形)、SSRAM (RAM16*)。
#   LUT1 のうち定数 (INIT 00 / 11) と素通し (INIT 10) は数えない: yosys 0.33 が幅の広い mux (MUX2_LUT5) の入力に置く残骸で、
#   rite_core では 2,313 個あった。GowinSynthesis の実合成の報告が取れたらそちらを正にする (rake chromatic:report)
# - Cyclone IV (PERIDOT-Air): R3 で凍結した板。rake fpga:rite:build (Quartus) の前だけ数える
# - 段数: 汎用の synth -lut 4 (FF は yosys の $_DFF_ で、ltp -noff が区切る) の最長の組み合わせの段数。
#   synth_intel の dffeas は ltp -noff が FF と見なさず、FF を通り抜けて数える (非同期リセットと enable 付きの FF で輪になる) ので使わない。
#   32bit の加算は 7 段 (実測)。100 MHz の目安は「32bit の加算 1 本 + LUT 6 段」(DEPTH_100MHZ)。Quartus のタイミング解析が取れたらそちらを正にする
require "json"
require "open3"
require "tmpdir"

module FpgaSynth
  ROOT = File.expand_path("../..", __dir__)
  # PERIDOT-Air (EP4CE6E22C8N)
  DEVICE = { le: 6272, m9k: 30, mult: 15 }.freeze
  # ModRetro Chromatic (GW5A-25): LUT4 23,040、FF 23,040、BSRAM 56 (18 Kbit)、DSP 28 (Gowin の GW5A の表)
  DEVICE_GW5A = { lut: 23_040, ff: 23_040, bsram: 56, dsp: 28 }.freeze
  GOWIN_BSRAM = %w[SP SPX9 SDP SDPX9 SDPB SDPX9B DP DPX9 DPB DPX9B pROM pROMX9].freeze
  GOWIN_DROP_LUT1 = %w[00 11 10].freeze # 定数と素通し
  M9K_BITS = 9216
  # M9K の構成 (深さ, 幅)。単純な2ポート (1 読み + 1 書き) のもの
  M9K_SHAPES = [[8192, 1], [4096, 2], [2048, 4], [1024, 9], [512, 18], [256, 36]].freeze
  # 組み合わせ読みでも flip-flop で構わない記憶の大きさ (bit)
  ASYNC_OK_BITS = 512
  # 32bit の加算 (yosys で 23 段) + LUT 6 段 (C8 で LUT と配線 1 段 1 ns 前後、加算は carry chain で 3 ns 前後と見た目安)
  DEPTH_100MHZ = 13
  # 32×32 の乗算 1 本が使う 18×18 の乗算器
  MULT_DSP = 4

  Memory = Struct.new(:name, :size, :width, :rd_ports, :sync_ports, :wr_ports, keyword_init: true) do
    def bits = size * width
    def async? = sync_ports < rd_ports

    # 読み出しポートごとに写しを持つ (1 つの写しは 1 読み + 1 書き) と見た M9K の数
    def m9k
      return 0 if async?
      per = M9K_SHAPES.map { |d, w| (size.to_f / d).ceil * (width.to_f / w).ceil }.min
      per * [rd_ports, 1].max
    end
  end

  Result = Struct.new(:top, :lcells, :ffs, :depth, :memories, :blackboxes, keyword_init: true) do
    def le = [lcells, ffs].max
    def m9k = memories.sum(&:m9k)
    def async_memories = memories.select { |m| m.async? && m.bits > ASYNC_OK_BITS }

    # 予算 {le:, m9k:, mult:, depth:} を超えたもの。空なら関所を通る
    def over(budget)
      out = []
      out << "LE #{le} > #{budget[:le]}" if budget[:le] && le > budget[:le]
      out << "M9K #{m9k} > #{budget[:m9k]}" if budget[:m9k] && m9k > budget[:m9k]
      out << "depth #{depth} > #{budget[:depth]}" if budget[:depth] && depth > budget[:depth]
      async_memories.each { |m| out << "memory #{m.name} (#{m.size}x#{m.width}) has a combinational read port" }
      out
    end
  end

# Gowin の数。lut は LUT1〜4 (定数と素通しの LUT1 を除く) と ALU の和
GowinResult = Struct.new(:top, :luts, :alus, :ffs, :bsram, :ssram, :depth, :blackboxes, keyword_init: true) do
  def lut = luts + alus

  def over(budget)
    out = []
    out << "LUT #{lut} > #{budget[:lut]}" if budget[:lut] && lut > budget[:lut]
    out << "FF #{ffs} > #{budget[:ff]}" if budget[:ff] && ffs > budget[:ff]
    out << "BSRAM #{bsram} > #{budget[:bsram]}" if budget[:bsram] && bsram > budget[:bsram]
    out << "SSRAM #{ssram} > #{budget[:ssram]}" if budget[:ssram] && ssram > budget[:ssram]
    out << "depth #{depth} > #{budget[:depth]}" if budget[:depth] && depth > budget[:depth]
    out
  end
end

  # rake fpga:synth で数える部品と予算。v2 の部品は段ごとにここへ足す (計画の「予算」の表)
# 予算は板ごと: gw5a (正) と cycloneiv (PERIDOT-Air、R3 で凍結)
TARGETS = {
  "counter8" => { files: %w[fpga/rtl/counter8.sv], top: "counter8",
                  budget: { gw5a: { lut: 64, ff: 16, bsram: 0, depth: DEPTH_100MHZ }, cycloneiv: { le: 64, m9k: 0, depth: DEPTH_100MHZ } } },
  # Integer の演算器。段数は 100 MHz の目安 (13) を超える (32bit の桁上げを LUT だけで数えるため)。Chromatic の pClk は 33.55 MHz
  "rite_int" => { files: %w[fpga/rtl/rite_int_pkg.sv fpga/rtl/rite_int.sv], top: "rite_int",
                  budget: { gw5a: { lut: 2400, ff: 300, bsram: 0, depth: 24 }, cycloneiv: { le: 2400, m9k: 0, depth: 24 } } },
  # 命令とデータの cache と PSRAM の口 (設計 doc 2026-12-24 の段 B)
  "rite_mem" => { files: %w[fpga/rtl/rite_mem_port.sv fpga/rtl/rite_icache.sv fpga/rtl/rite_dcache.sv fpga/rtl/rite_mem.sv], top: "rite_mem",
                  budget: { gw5a: { lut: 1300, ff: 400, bsram: 10, depth: DEPTH_100MHZ } } },
  # LUT は、rite_mem (1,300) と合わせて、装置を除いた予算 10,500 (下の rite_core と同じ) に入る所
  # v2 のコア (マイクロプログラム式、設計 doc 2026-12-24 core-microarch)。package は rake が先に作る。乗算器は DSP に入る。
  # 段数は作業のレジスタを FF と mux で作った時の数 (分散 RAM の読みより深く出る)
  "rite_v2_core" => { files: %w[build/fpga/v2core/rite_v2_ucode_pkg.sv fpga/rtl/rite_v2_int.sv fpga/rtl/rite_v2_window.sv fpga/rtl/rite_v2_fetch.sv fpga/rtl/rite_v2_core.sv], top: "rite_v2_core",
                      blackbox: %w[rite_v2_mul32], flatten: true, budget: { gw5a: { lut: 9200, ff: 1600, bsram: 22, depth: 31 } } }, # BSRAM: マイクロ命令 12、メソッドの cache と窓と primitive の表 10
  # コアと cache と PSRAM の口と時計を束ねた物。装置 (GPIO、画面、音源) は別。LUT と BSRAM は Chromatic の計画の「資源の予算」から
  "rite_v2_sys" => { files: %w[build/fpga/v2core/rite_v2_ucode_pkg.sv fpga/rtl/rite_mmio_pkg.sv fpga/rtl/rite_v2_int.sv fpga/rtl/rite_v2_window.sv fpga/rtl/rite_v2_fetch.sv fpga/rtl/rite_v2_core.sv
                               fpga/rtl/rite_icache.sv fpga/rtl/rite_dcache.sv fpga/rtl/rite_mem_port.sv fpga/rtl/rite_mem.sv fpga/rtl/rite_v2_sys.sv], top: "rite_v2_sys",
                     blackbox: %w[rite_v2_mul32], flatten: true, cut_memory: true, budget: { gw5a: { lut: 10_500, ff: 2000, bsram: 32, depth: 28 } } },
  # mruby のバイトコードを直接実行する回路 (ROM は blackbox)。段数は下の部品 (rite_int) の中を数えない。gw5a の LUT は、
  # rite_core と装置の予算 12,114 (docs/superpowers/plans/2026-12-16-chromatic-rite.md の「資源の予算」) から決めた:
  # C3b の実合成 6,823 (装置込み) に、64bit の Integer の増分 (yosys で約 3,700) を足しても予算に入る所
  # cycloneiv は PERIDOT-Air のコアの割り当て (LE 4,000、SDRAM の制御とデバイスに残り)
  "rite_core" => { files: %w[fpga/rtl/rite_image_pkg.sv fpga/rtl/rite_mmio_pkg.sv fpga/rtl/rite_int_pkg.sv fpga/rtl/rite_int.sv fpga/rtl/rite_core.sv fpga/rtl/rite_rom.sv fpga/rtl/rite_ram.sv], top: "rite_core", blackbox: %w[rite_rom],
                   budget: { gw5a: { lut: 10_500, ff: 6000, bsram: 24, depth: DEPTH_100MHZ }, cycloneiv: { le: 4000, m9k: 15, depth: DEPTH_100MHZ } } }
}.freeze
DEVICES = %i[gw5a cycloneiv].freeze

  class Error < StandardError; end

  module_function

  def sv2v
    ENV["SV2V"] || [File.join(ROOT, "build/fpga/tools/sv2v/sv2v"), "sv2v"].find { |c| c.include?("/") ? File.executable?(c) : system("which #{c} > /dev/null 2>&1") }
  end

  def yosys = ENV["YOSYS"] || "yosys"

  def available?
    !sv2v.nil? && system("which #{yosys} > /dev/null 2>&1")
  end

  # files の SystemVerilog を合成して数える。params は top の parameter、blackbox は中身を数えない module の名前。
  # cut_memory は、段数を記憶の口で区切って数える (しないと、BSRAM の中身を論理回路に展開した段まで数える。分散 RAM の読みの 1 段は入らない)。gw5a だけ
  # flatten は、段数を階層を平らにして数える (平らにしないと、下の module の入力から出力までを 1 段と見て、無い輪を数えることがある)
  def run(files:, top:, params: {}, blackbox: [], flatten: false, cut_memory: false, device: :cycloneiv, timeout: 1200)
    raise Error, "sv2v and yosys are required (rake fpga:setup)" unless available?
    Dir.mktmpdir("fpga-synth") do |dir|
      v = File.join(dir, "top.v")
      out, st = Open3.capture2e(sv2v, "-DSYNTHESIS", *files)   # 合成の道具は SYNTHESIS を定義する (rite_ram のシミュレーションだけの x を入れない)
      raise Error, "sv2v failed:\n#{out}" unless st.success?
      File.write(v, out)
      read = "read_verilog -sv #{v}; " + blackbox.map { |b| "blackbox #{b}; " }.join +
             params.map { |k, val| "chparam -set #{k} #{val} #{top}; " }.join + "hierarchy -top #{top}; "
      return run_gowin(dir, read, top, blackbox, timeout, flatten: flatten, cut_memory: cut_memory) if device == :gw5a

      mem_json = File.join(dir, "mem.json")
      yosys!(dir, "#{read}proc; flatten; opt; memory -nomap; opt; write_json #{mem_json}", timeout)
      memories = parse_memories(JSON.parse(File.read(mem_json)))
      stat = File.join(dir, "stat.txt")
      ltp = File.join(dir, "ltp.txt")
      yosys!(dir, "#{read}synth_intel -family cycloneiv -top #{top}; tee -o #{stat} stat", timeout)
      yosys!(dir, "#{read}synth -top #{top} -lut 4; tee -o #{ltp} ltp -noff", timeout)
      s = File.read(stat)
      Result.new(top: top, lcells: s[/cycloneiv_lcell_comb\s+(\d+)/, 1].to_i, ffs: s[/dffeas\s+(\d+)/, 1].to_i,
                 depth: File.read(ltp)[/length=(\d+)/, 1].to_i, memories: memories, blackboxes: blackbox)
    end
  end

def run_gowin(dir, read, top, blackbox, timeout, flatten: false, cut_memory: false)
  net = File.join(dir, "gowin.json")
  ltp = File.join(dir, "ltp.txt")
  yosys!(dir, "#{read}synth_gowin -top #{top}; write_json #{net}", timeout)
  synth = "synth #{'-flatten ' if flatten}-top #{top} -lut 4"
  # synth の fine の段から memory_map を抜いた物
  synth += " -run begin:fine; opt -fast -full; opt -undriven -fine; techmap; opt; abc -fast -lut 4; opt -fast; opt_clean; delete t:$mem_v2" if cut_memory
  yosys!(dir, "#{read}#{synth}; tee -o #{ltp} ltp -noff", timeout)
  count_gowin(JSON.parse(File.read(net)), top: top, blackbox: blackbox, depth: File.read(ltp)[/length=(\d+)/, 1].to_i)
end

# synth_gowin の netlist (write_json) を数える
def count_gowin(json, top:, blackbox: [], depth: 0)
  cells = json["modules"].fetch(top)["cells"].values
  type = ->(t) { cells.count { |c| c["type"] == t } }
  lut1 = cells.select { |c| c["type"] == "LUT1" }.reject { |c| GOWIN_DROP_LUT1.include?(c["parameters"]["INIT"].to_s) }.size
  GowinResult.new(top: top, luts: lut1 + %w[LUT2 LUT3 LUT4].sum { |t| type.(t) }, alus: type.("ALU"),
                  ffs: cells.count { |c| c["type"].start_with?("DFF") }, bsram: GOWIN_BSRAM.sum { |t| type.(t) },
                  ssram: cells.count { |c| c["type"].start_with?("RAM16") }, depth: depth, blackboxes: blackbox)
end

  def yosys!(dir, script, timeout)
    log = File.join(dir, "yosys.log")
    ok = system("timeout", timeout.to_s, yosys, "-q", "-l", log, "-p", script, out: File::NULL, err: File::NULL)
    raise Error, "yosys failed or timed out (#{timeout} s):\n#{File.exist?(log) ? File.read(log).lines.last(20).join : ''}" unless ok
  end

  def parse_memories(json)
    json["modules"].values.flat_map do |mod|
      mod["cells"].filter_map do |name, c|
        next unless c["type"] == "$mem_v2"
        pr = c["parameters"]
        rd = bin(pr["RD_PORTS"])
        Memory.new(name: pr["MEMID"].to_s.delete_prefix("\\"), size: bin(pr["SIZE"]), width: bin(pr["WIDTH"]), rd_ports: rd,
                   sync_ports: bin(pr["RD_CLK_ENABLE"]).to_s(2).count("1"), wr_ports: bin(pr["WR_PORTS"]))
      end
    end
  end

  def bin(v) = v.is_a?(Integer) ? v : v.to_i(2)

  # 人が読む形
def report(r, budget = nil)
  if r.is_a?(GowinResult)
    lines = [format("%-16s gw5a LUT %d (LUT %d + ALU %d) of %d  FF %d  BSRAM %d of %d  SSRAM %d  depth %d%s", r.top, r.lut, r.luts, r.alus,
                    DEVICE_GW5A[:lut], r.ffs, r.bsram, DEVICE_GW5A[:bsram], r.ssram, r.depth,
                    r.blackboxes.empty? ? "" : "  (blackbox: #{r.blackboxes.join(', ')})")]
    if budget
      over = r.over(budget)
      lines << (over.empty? ? "  within budget #{budget}" : "  OVER BUDGET: #{over.join('; ')}")
    end
    return lines.join("\n")
  end
    lines = [format("%-16s LE %d (LUT %d, FF %d)  M9K %d  depth %d%s", r.top, r.le, r.lcells, r.ffs, r.m9k, r.depth,
                    r.blackboxes.empty? ? "" : "  (blackbox: #{r.blackboxes.join(', ')})")]
    r.memories.each do |m|
      lines << format("  memory %-12s %6d x %-3d %7d bit  read %d (sync %d)  %s", m.name, m.size, m.width, m.bits, m.rd_ports,
                      m.sync_ports, m.async? ? "combinational read: flip-flops" : "M9K #{m.m9k}")
    end
    if budget
      over = r.over(budget)
      lines << (over.empty? ? "  within budget #{budget}" : "  OVER BUDGET: #{over.join('; ')}")
    end
    lines.join("\n")
  end
end
