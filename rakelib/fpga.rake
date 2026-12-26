# FPGA (mruby ネイティブ CPU、issue #4) の HDL シミュレーション。
#
# fpga/rtl/**/*.sv が回路、fpga/tb/<name>_tb.sv がテストベンチ (top module 名 = file 名)。
# テストベンチは自己チェック型: 合格なら "PASS <tb名>" を出して $finish、
# 食い違えば $fatal で落とす。合否は exit status と PASS 行の両方で見る
# (PASS を出す前に $finish した tb を合格にしないため)。
#
# 合否の主は Verilator (--binary、2値)。Icarus (4値) はリセット漏れの X を見るために回す。
# vendor/picoruby は要らないので、`rake setup` 無しで回る。詳細は docs/spec.md §10。

FPGA_DIR       = File.join(HARNESS_ROOT, "fpga")
FPGA_RTL_DIR   = File.join(FPGA_DIR, "rtl")
FPGA_TB_DIR    = File.join(FPGA_DIR, "tb")
FPGA_BUILD_DIR = File.join(BUILD_DIR, "fpga")

# Apple Silicon の brew は /opt/homebrew に入り、c++ の既定の探索先に無い。
# verilator の --trace-fst は lz4.h を要るので、そこを見せる
if Dir.exist?("/opt/homebrew/include")
  ENV["CPATH"] ||= "/opt/homebrew/include"
  ENV["LIBRARY_PATH"] ||= "/opt/homebrew/lib"
end

# 必須は verilator と iverilog/vvp。surfer は波形を見る時だけ要る。yosys と sv2v は資源の関所 (rake fpga:synth) だけで要る
# (sv2v は apt に無いので、Linux では fpga:setup が GitHub の release を build/fpga/tools/sv2v に置く)。
FPGA_TOOLS = {
  "verilator" => { required: true,  brew: "verilator",      apt: "verilator" },
  "iverilog"  => { required: true,  brew: "icarus-verilog", apt: "iverilog" },
  "vvp"       => { required: true,  brew: "icarus-verilog", apt: "iverilog" },
  "surfer"    => { required: false, brew: "surfer",         apt: nil,     why: "waveform viewer" },
  "yosys"     => { required: false, brew: "yosys",          apt: "yosys", why: "resource gate, rake fpga:synth" },
  "sv2v"      => { required: false, brew: "sv2v",           apt: nil,     why: "resource gate, rake fpga:synth" }
}.freeze

def fpga_os
  case RbConfig::CONFIG["host_os"]
  when /darwin/ then :mac
  when /linux/  then :linux
  else :other
  end
end

def fpga_tool?(name)
  return !FpgaSynth.sv2v.nil? if name == "sv2v" # build/fpga/tools/sv2v も見る
  ENV["PATH"].to_s.split(File::PATH_SEPARATOR).any? do |dir|
    path = File.join(dir, name)
    File.file?(path) && File.executable?(path)
  end
end

def fpga_missing_tools(required_only: true)
  FPGA_TOOLS.reject { |name, t| (required_only && !t[:required]) || fpga_tool?(name) }.keys
end

# 足りない道具を入れるコマンド。apt は root でなければ sudo を付ける。
def fpga_install_command(tools)
  case fpga_os
  when :mac
    pkgs = tools.map { |n| FPGA_TOOLS[n][:brew] }.compact.uniq
    pkgs.empty? ? nil : "brew install #{pkgs.join(' ')}"
  when :linux
    pkgs = tools.map { |n| FPGA_TOOLS[n][:apt] }.compact.uniq
    return nil if pkgs.empty?
    sudo = Process.uid.zero? ? "" : "sudo "
    "#{sudo}apt-get install -y #{pkgs.join(' ')}"
  end
end

# Linux の surfer は apt に無い。
FPGA_SURFER_LINUX_HINT = "surfer is not in apt. Get the Linux binary from " \
                         "https://gitlab.com/surfer-project/surfer/-/releases " \
                         "or `cargo install --git https://gitlab.com/surfer-project/surfer surfer`".freeze

# sv2v の Linux の release (zachjs/sv2v) を build/fpga/tools/sv2v に置く
FPGA_SV2V_URL = "https://github.com/zachjs/sv2v/releases/download/v0.0.13/sv2v-Linux.zip".freeze

def fpga_install_sv2v
  dir = File.join(FPGA_BUILD_DIR, "tools")
  FileUtils.mkdir_p dir
  zip = File.join(dir, "sv2v.zip")
  sh "curl", "-fsSL", "-o", zip, FPGA_SV2V_URL
  sh "unzip", "-o", "-q", zip, "-d", dir
  FileUtils.rm_rf File.join(dir, "sv2v")
  FileUtils.mv File.join(dir, "sv2v-Linux"), File.join(dir, "sv2v")
end

def require_fpga_tools!
  missing = fpga_missing_tools
  return if missing.empty?
  hint = fpga_install_command(missing)
  raise "FPGA simulators not found: #{missing.join(', ')}. " +
        (hint ? "Run `rake fpga:setup` (= `#{hint}`)." : "Install Verilator and Icarus Verilog by hand.")
end

def fpga_rtl_sources
  # package は使う側より先にコンパイルに渡す
  Dir[File.join(FPGA_RTL_DIR, "**", "*.sv")].sort_by { |p| [p.end_with?("_pkg.sv") ? 0 : 1, p] }
end

def fpga_testbenches
  Dir[File.join(FPGA_TB_DIR, "*_tb.sv")].sort.map { |p| File.basename(p, ".sv") }
end

def fpga_testbench_path(tb)
  tb = tb.to_s.sub(/\.sv\z/, "")
  path = File.join(FPGA_TB_DIR, "#{tb}.sv")
  unless File.file?(path)
    raise "no testbench #{tb.inspect} in fpga/tb/. Known: #{fpga_testbenches.join(', ')}"
  end
  [tb, path]
end

# 走らせて、exit status と PASS 行の両方で判定する。出力はそのまま流す。
def fpga_run_and_judge(tb, sim, cmd)
  out = +""
  IO.popen(cmd, err: [:child, :out]) do |io|
    io.each_line do |line|
      print line
      out << line
    end
  end
  status = $?
  passed = status.success? && out.lines.any? { |l| l.strip == "PASS #{tb}" }
  unless passed
    # Verilator の $fatal は abort() なので exit code ではなく signal で返る
    why = if status.success? then "no \"PASS #{tb}\" line"
          elsif status.exitstatus then "exit #{status.exitstatus}"
          else "signal #{status.termsig}"
          end
    raise "FAIL #{tb} (#{sim}): #{why}"
  end
  puts "ok #{tb} (#{sim})"
end

# コンパイラの出力 (make の行、Icarus の "sorry" 等) は log に落とし、失敗した時だけ見せる。
def fpga_quiet_sh(log, *cmd)
  ok = system(*cmd, out: log, err: [:child, :out])
  raise "#{cmd.first} failed (log: #{log.sub("#{HARNESS_ROOT}/", "")}):\n#{File.read(log)}" unless ok
end

# Verilator --binary。C++ を書かずに SV だけのテストベンチを実行ファイルにする。
# -Wall の warning は error 扱い (Verilator の既定)。波形は FST。
def fpga_sim_verilator(tb)
  tb, path = fpga_testbench_path(tb)
  mdir = File.join(FPGA_BUILD_DIR, "verilator", tb)
  FileUtils.rm_rf mdir
  FileUtils.mkdir_p mdir
  fpga_quiet_sh(File.join(mdir, "build.log"),
                "verilator", "--binary", "--timing", "--assert", "-Wall", "--trace-fst",
                "-j", "0", "--Mdir", mdir, "--top-module", tb, "-o", tb,
                *fpga_rtl_sources, path)
  dump = File.join(FPGA_BUILD_DIR, "#{tb}.fst")
  fpga_run_and_judge(tb, "verilator", [File.join(mdir, tb), "+dump=#{dump}"])
  puts "waveform: #{dump.sub("#{HARNESS_ROOT}/", '')}"
end

# Icarus Verilog。4値なので、リセットされていない register が X のまま見える。
def fpga_sim_icarus(tb)
  tb, path = fpga_testbench_path(tb)
  dir = File.join(FPGA_BUILD_DIR, "icarus")
  FileUtils.mkdir_p dir
  vvp = File.join(dir, "#{tb}.vvp")
  fpga_quiet_sh(File.join(dir, "#{tb}.build.log"), "iverilog", "-g2012", "-Wall", "-o", vvp, "-s", tb, *fpga_rtl_sources, path)
  dump = File.join(FPGA_BUILD_DIR, "#{tb}.icarus.fst")
  fpga_run_and_judge(tb, "icarus", ["vvp", "-n", vvp, "-fst", "+dump=#{dump}"])
  puts "waveform: #{dump.sub("#{HARNESS_ROOT}/", '')}"
end

namespace :fpga do
  desc "Check that the FPGA simulators (Verilator, Icarus Verilog) and Surfer are installed"
  task :doctor do
    FPGA_TOOLS.each do |name, t|
      state = fpga_tool?(name) ? "ok" : (t[:required] ? "MISSING" : "missing (optional, #{t[:why]})")
      puts format("%-10s %s", name, state)
    end
    puts `verilator --version`.strip if fpga_tool?("verilator")
    puts `iverilog -V 2>&1`.lines.first.to_s.strip if fpga_tool?("iverilog")
    puts FPGA_SURFER_LINUX_HINT if fpga_os == :linux && !fpga_tool?("surfer")
    # 並べる本数と YJIT (参照インタプリタの速さ)。本数は CPU の数・cgroup の割り当て・記憶から決まる (FPGA_JOBS で上書き)
    puts format("%-10s %d (cpus %d, memory %s MB)", "jobs", FpgaParallel.jobs, FpgaParallel.cpus, FpgaParallel.mem_mb || "?")
    puts format("%-10s %s", "yjit", defined?(RubyVM::YJIT) ? "on (#{RUBY_VERSION})" : "missing (optional, #{RUBY_VERSION} was built without YJIT; build Ruby with rustc present)")
    spinel = File.join(HARNESS_ROOT, "vendor", "spinel", "bin", "spinel")
    puts format("%-10s %s", "spinel", File.executable?(spinel) ? "ok (the v2 reference runs native)" : "missing (optional, the v2 reference runs on CRuby, 25 to 35 times slower; tools/fpga/v2/setup_spinel.sh)")
    require_fpga_tools!
  end

  desc "Install the FPGA simulators (brew on macOS, apt-get on Linux) and, on Linux, build Spinel for the v2 reference"
  task :setup do
    missing = fpga_missing_tools(required_only: false)
    cmd = fpga_install_command(missing)
    if cmd
      sh "#{'sudo ' unless Process.uid.zero?}apt-get update" if fpga_os == :linux
      sh cmd
    elsif missing.any? { |n| FPGA_TOOLS[n][:required] }
      raise "don't know how to install #{missing.join(', ')} on #{RbConfig::CONFIG['host_os']}"
    end
    puts FPGA_SURFER_LINUX_HINT if fpga_os == :linux && !fpga_tool?("surfer")
    fpga_install_sv2v if fpga_os == :linux && FpgaSynth.sv2v.nil?
    # 参照 v2 を native にする Spinel (版は script が固定)。無くても CRuby で走るので、失敗しても止めない。macOS では確かめていない。
    # CI の fpga:setup は HDL のテストベンチのためで、参照 v2 を走らせないので省く
    if fpga_os == :linux && !ENV["CI"] && !system(File.join(HARNESS_ROOT, "tools", "fpga", "v2", "setup_spinel.sh"))
      warn "could not build Spinel; the v2 reference will run on CRuby"
    end
    Rake::Task["fpga:doctor"].invoke
  end

  desc "Run one testbench with Verilator (e.g. rake fpga:sim[counter8_tb])"
  task :sim, [:tb] do |_t, args|
    raise "usage: rake fpga:sim[<testbench>]. Known: #{fpga_testbenches.join(', ')}" unless args[:tb]
    require_fpga_tools!
    fpga_sim_verilator(args[:tb])
  end

  namespace :sim do
    desc "Run one testbench with Icarus Verilog (4-state, shows X from missing resets)"
    task :icarus, [:tb] do |_t, args|
      raise "usage: rake fpga:sim:icarus[<testbench>]. Known: #{fpga_testbenches.join(', ')}" unless args[:tb]
      require_fpga_tools!
      fpga_sim_icarus(args[:tb])
    end
  end

  namespace :tb do
    desc "Run each mrb_core_tb case's ROM on the reference interpreter and print how it ends (to write expectations)"
    task :ref do
      require_fpga_tools!
      tb, path = fpga_testbench_path("mrb_core_tb")
      dir = File.join(FPGA_BUILD_DIR, "tbref")
      FileUtils.rm_rf dir
      FileUtils.mkdir_p dir
      vvp = File.join(dir, "#{tb}.vvp")
      fpga_quiet_sh(File.join(dir, "build.log"), "iverilog", "-g2012", "-o", vvp, "-s", tb, *fpga_rtl_sources, path)
      system("vvp", "-n", vvp, "+dumprom=#{dir}", out: File::NULL) # 途中のケースで止まっても、そこまでは書いてある
      nregs = File.read(path)[/localparam int NREGS\s*=\s*(\d+)/, 1].to_i
      heap_size = File.read(path)[/\.HEAP_WORDS\((\d+)\)/, 1].to_i
      File.readlines(File.join(dir, "cases.txt"), chomp: true).each do |line|
        n, name = line.split(" ", 2)
        words = File.read(File.join(dir, "#{n}.hex")).gsub(%r{//[^\n]*}, "").split.map(&:hex) # $writememh は1行に数語、注釈つき
        vm = FpgaRefVm.new(words, nregs: nregs, heap_size: heap_size)
        last = vm.run(100_000).last
        show = lambda do |(tag, x)|
          case tag
          when FpgaIsa::TAG_INT then (x >= 2**63 ? x - 2**64 : x).to_s
          when FpgaIsa::TAG_TRUE then "true"
          when FpgaIsa::TAG_FALSE then "false"
          when FpgaIsa::TAG_SYM then ":#{x}"
          when FpgaIsa::TAG_CLASS then "C#{x}"
          else "@#{x}"
          end
        end
        regs = vm.regs.each_with_index.map { |v, i| v == FpgaRefVm::NIL ? nil : "R#{i}=#{show.(v)}" }.compact
        puts "#{name}: #{last}\n  #{regs.join(' ')}"
      end
    end
  end

  desc "Run every fpga/tb/*_tb.sv with Verilator and Icarus Verilog"
  task :tb do
    require_fpga_tools!
    tbs = fpga_testbenches
    raise "no testbenches in fpga/tb/" if tbs.empty?
    # (tb, シミュレーター) ごとに並べる。build の dir は tb ごと・シミュレーターごとに別。出力は組ごとにまとめて出す
    runs = FpgaParallel.map(tbs.product(%w[verilator icarus]), timing: "tb") do |tb, sim|
      ok, out = fpga_capture do
        puts "\n=== #{tb} (#{sim}) ==="
        begin
          sim == "verilator" ? fpga_sim_verilator(tb) : fpga_sim_icarus(tb)
          true
        rescue StandardError => e
          puts e.message
          false
        end
      end
      ["#{tb} (#{sim})", ok, out]
    end
    runs.each { |_, _, out| print out }
    failed = runs.reject { |_, ok, _| ok }.map(&:first)
    raise "fpga testbenches failed: #{failed.join(', ')}" unless failed.empty?
    puts "\nall #{tbs.size} testbench(es) passed on verilator and icarus"
  end
end

# ---- mruby バイトコードを実行する CPU コア (issue #6 #7 #8 #9)
#
# fpga/corpus/*.rb が対象のプログラム。.mrb .dump .hex .lst は commit してあり (tools/fpga/corpus.rb)、
# CI の fpga job は picoruby 無しでそれを使う。
#
# .mrb -> ROM の変換器 (tools/fpga/mrb2rom.rb ほか) は mruby ソースコードで、PicoRuby の host VM で走らせる
# (FpgaConverter.run)。rake は起動と、参照インタプリタ (Ruby コード、CRuby) やシミュレーションとの受け渡しだけをする。
require_relative "../tools/fpga/converter"
require_relative "../tools/fpga/ref_vm"
require_relative "../tools/fpga/compare"
require_relative "../tools/fpga/corpus"
require_relative "../tools/fpga/gen_pkg"
require_relative "../tools/fpga/quartus"
require_relative "../tools/fpga/emu"
require_relative "../tools/fpga/fuzz"
require_relative "../tools/fpga/gap"
require_relative "../tools/fpga/parallel"
FpgaParallel.enable_yjit # 参照インタプリタ (CRuby) を YJIT で (Ruby が YJIT 付きの時だけ)
require_relative "../tools/fpga/synth"
require_relative "../tools/fpga/oracle"
require "open3"
require "stringio"

FPGA_SIM_DIR       = File.join(FPGA_DIR, "sim")
FPGA_ROM_DIR       = File.join(FPGA_BUILD_DIR, "rom")
FPGA_CORE_NREGS    = FpgaIsa::RF_SIZE
FPGA_DEFAULT_STEPS = 200_000
FPGA_BOARD_BUILD   = File.join(FPGA_BUILD_DIR, "peridot_air")

def fpga_rel(path)
  path.sub("#{HARNESS_ROOT}/", "")
end

# .rb (mrbc で compile してから) か .mrb を、PicoRuby の変換器で build/fpga/rom/<name>.hex と .lst にする。
# 返り値は hex の path。
def fpga_rom(src)
  Rake::Task["fpga:picoruby"].invoke # mrbc (compiler2) と変換器を走らせる VM
  name = File.basename(src, ".*")
  FileUtils.mkdir_p FPGA_ROM_DIR
  mrb = case File.extname(src)
        when ".mrb" then src
        when ".rb"
          out = File.join(FPGA_ROM_DIR, "#{name}.mrb")
          File.binwrite(out, FpgaCorpus.compile(src, FpgaCorpus.default_mrbc).first)
          out
        else raise "#{src}: expected a .rb or .mrb"
        end
  base = File.join(FPGA_ROM_DIR, name)
  msg = FpgaConverter.run(mrb, "#{base}.hex", "#{base}.lst", max_regs: FPGA_CORE_NREGS)
  puts "#{fpga_rel(src)}: #{msg} (picoruby)"
  "#{base}.hex"
end

# プログラムの入力の刺激: <src と同じ場所>/<name>.stim
def fpga_stim_path(src)
  path = File.join(File.dirname(src), "#{File.basename(src, '.*')}.stim")
  File.file?(path) ? path : nil
end

# fpga/sim/mrb_run_tb.sv を Verilator で1回だけ build する (ヒープの語数ごと。既定は FpgaIsa::HEAP_SIZE)
def fpga_runner(heap = nil)
  @fpga_runner ||= {}
  @fpga_runner[heap] ||= begin
    mdir = File.join(FPGA_BUILD_DIR, "verilator", heap ? "mrb_run_tb_heap#{heap}" : "mrb_run_tb")
    FileUtils.rm_rf mdir
    FileUtils.mkdir_p mdir
    fpga_quiet_sh(File.join(mdir, "build.log"),
                  "verilator", "--binary", "--timing", "--assert", "-Wall", "--trace-fst",
                  "-j", "0", "--Mdir", mdir, "--top-module", "mrb_run_tb", "-o", "mrb_run_tb",
                  *(heap ? ["-GHEAP_WORDS=#{heap}"] : []),
                  *fpga_rtl_sources, File.join(FPGA_SIM_DIR, "mrb_run_tb.sv"))
    File.join(mdir, "mrb_run_tb")
  end
end

# PERIDOT-Air のボードエミュレーターで src を ms だけ走らせ、ピンの変化を表示する。
# <name>.buttons があればボタンを押す (その時は参照との突き合わせはしない)。返り値は参照と一致したか。
# CE_DIV と MHz に合う board_emu (build してあればそれ)。[実行ファイル, シミュレーションの CE_DIV, 時刻の倍率]
def fpga_emu_exe(ce_div, mhz)
  sim_ce, k = FpgaEmu.scale(ce_div, fast: ENV["FPGA_EMU_EXACT"].nil?)
  [fpga_board_emu(sim_ce, k, [(mhz * 1000.0 / k).round, 1].max), sim_ce, k]
end

def fpga_emulate(src, ms:, ce_div:, mhz: FpgaEmu::DEFAULT_MHZ, verbose: true)
  hex = File.extname(src) == ".hex" ? src : fpga_rom(src)
  name = File.basename(src, ".*")
  buttons = File.join(File.dirname(src), "#{name}.buttons")
  buttons = nil unless File.file?(buttons)
  exe, sim_ce, k = fpga_emu_exe(ce_div, mhz)
  FileUtils.mkdir_p FPGA_ROM_DIR
  log = File.join(FPGA_ROM_DIR, "#{name}.emu.log")
  cmd = [exe, "+rom=#{hex}", "+ms=#{ms}", "+log=#{log}", "+mhz=#{mhz}"]
  if buttons
    plain = File.join(FPGA_ROM_DIR, "#{name}.buttons")
    File.write(plain, FpgaCompare.read_stim(buttons).map { |r| r.join(" ") + "\n" }.join)
    cmd << "+button=#{plain}"
  end
  out = IO.popen(cmd, err: [:child, :out], &:read)
  raise "board emulator failed:\n#{out}" unless $?.success? && out.include?("PASS board_emu_tb")

  events = FpgaEmu.read_log(log)
  if verbose
    puts "PERIDOT-Air emulation: #{fpga_rel(hex)}, #{ms} ms, #{mhz} MHz, CE_DIV=#{ce_div}" +
         (k > 1 ? " (run with CE_DIV=#{sim_ce}, time x#{k}; FPGA_EMU_EXACT=1 for 1:1)" : "")
    puts FpgaEmu.format_events(events)
    unless buttons
      FpgaEmu.periods(events).each { |pin, sec| puts format("  %-4s flips every %.4f s on average", pin, sec) if sec }
    end
  end

  if buttons
    puts "  #{name}: buttons in #{fpga_rel(buttons)}, not compared with the reference interpreter"
    ok = true
  else
    window = FpgaEmu.executed_steps(events) || FpgaEmu.window_steps(ms, ce_div, mhz)
    trace = fpga_ref_trace(hex, stim: nil, max: window + FpgaEmu::STEP_SLACK)
    results = FpgaEmu.check_against_ref(events, trace, window)
    results.each { |r_ok, msg| puts "  #{r_ok ? 'ok' : 'FAIL'} #{name} #{msg}" }
    ok = results.all?(&:first)
  end
  puts "log: #{fpga_rel(log)}" if verbose
  ok
end

# fpga/sim/board_emu_tb.sv を CE_DIV と時刻の倍率ごとに build する (parameter は build 時に決まる)
def fpga_board_emu(ce_div, time_scale, ms_cycles)
  mdir = File.join(FPGA_BUILD_DIR, "verilator", "board_emu_#{ce_div}_x#{time_scale}_ms#{ms_cycles}")
  exe = File.join(mdir, "board_emu")
  sources = [*fpga_rtl_sources, File.join(FPGA_SIM_DIR, "board_emu_tb.sv")]
  return exe if File.executable?(exe) && sources.all? { |s| File.mtime(s) < File.mtime(exe) }
  FileUtils.rm_rf mdir
  FileUtils.mkdir_p mdir
  fpga_quiet_sh(File.join(mdir, "build.log"),
                "verilator", "--binary", "--timing", "--assert", "-Wall", "-O3", "--trace-fst",
                "-j", "0", "-GCE_DIV=#{ce_div}", "-GTIME_SCALE=#{time_scale}", "-GMS_CYCLES=#{ms_cycles}",
                "--Mdir", mdir, "--top-module", "board_emu_tb", "-o", "board_emu", *sources)
  exe
end

# fork した子の puts をまとめて親へ返す (並べて回した時に出力が混ざらないように)。[ブロックの値, 出力]
def fpga_capture
  old = $stdout
  $stdout = StringIO.new
  value = yield
  [value, $stdout.string]
ensure
  $stdout = old
end

# シミュレーションで走らせてトレースを返す。トレースなどは build/fpga/rom/<name>.* に書く
def fpga_sim_trace(hex, name:, stim:, max:, dump: nil, heap: nil)
  FileUtils.mkdir_p FPGA_ROM_DIR
  base = File.join(FPGA_ROM_DIR, name)
  trace = "#{base}.sim.trace"
  cmd = [fpga_runner(heap), "+rom=#{hex}", "+trace=#{trace}", "+max=#{max}"]
  if stim
    # テストベンチの $fscanf はコメント行を読めないので、数字だけにしたものを渡す
    plain = "#{base}.stim"
    File.write(plain, FpgaCompare.read_stim(stim).map { |r| r.join(" ") + "\n" }.join)
    cmd << "+stim=#{plain}"
  end
  cmd << "+dump=#{dump}" if dump
  out = IO.popen(cmd, err: [:child, :out], &:read)
  raise "mrb_run_tb failed on #{hex}:\n#{out}" unless $?.success? && out.include?("PASS mrb_run_tb")
  File.readlines(trace, chomp: true)
end

def fpga_ref_trace(hex, stim:, max:)
  vm = FpgaRefVm.new(FpgaConverter.read_hex(hex), nregs: FPGA_CORE_NREGS, stim: FpgaCompare.read_stim(stim))
  vm.run(max)
end

def fpga_show_outputs(trace)
  names = FpgaIoMap::PORTS.to_h { |p| [p.num, p.name] }
  FpgaCompare.outputs(trace).each { |port, v| puts "  #{names[port] || port} = #{v.inspect}" }
  FpgaPsg.format_events(FpgaPsg.from_trace(trace)).each { |l| puts l } # PSG の音 (P 行)
  puts "  (#{trace.last})"
end

def fpga_cable
  ENV["FPGA_CABLE"] || "usb-blaster"
end

def fpga_require_loader!
  unless fpga_tool?("openFPGALoader")
    raise "openFPGALoader not found. `brew install openfpgaloader` (macOS) / `apt-get install openfpgaloader` (Linux)"
  end
end

def fpga_load_bridge(skip_reset: true)
  cmd = ["openFPGALoader", "-c", fpga_cable, "--fpga-part", FpgaQuartus::BRIDGE_PART, "--detect", "-f"]
  cmd << "--skip-reset" if skip_reset
  sh(*cmd)
end

def fpga_dump_flash(path, size)
  FileUtils.mkdir_p File.dirname(path)
  FileUtils.rm_f path
  sh "openFPGALoader", "-c", fpga_cable, "--fpga-part", FpgaQuartus::BRIDGE_PART,
     "--skip-load-bridge", "--skip-reset", "--dump-flash", "--file-size", size.to_s, path
  raise "dump #{fpga_rel(path)} has #{File.size(path)} bytes, expected #{size}" unless File.size(path) == size
end

namespace :fpga do
  desc "Make a ROM image ($readmemh) from a .rb or .mrb with the PicoRuby converter (e.g. rake fpga:rom[fpga/corpus/blink.mrb])"
  task :rom, [:src] do |_t, args|
    raise "usage: rake fpga:rom[<file.rb|file.mrb>]" unless args[:src]
    hex = fpga_rom(args[:src])
    print File.read(hex.sub(/\.hex\z/, ".lst"))
    puts "rom: #{fpga_rel(hex)}"
  end

  desc "Run a .rb/.mrb on the simulated CPU core and print its I/O (e.g. rake fpga:run[fpga/corpus/counter.mrb])"
  task :run, [:src, :max] do |_t, args|
    raise "usage: rake fpga:run[<file.rb|file.mrb>,<max steps>]" unless args[:src]
    require_fpga_tools!
    hex = fpga_rom(args[:src])
    name = File.basename(hex, ".hex")
    dump = File.join(FPGA_ROM_DIR, "#{name}.fst")
    trace = fpga_sim_trace(hex, name: name, stim: fpga_stim_path(args[:src]),
                                max: (args[:max] || FPGA_DEFAULT_STEPS).to_i, dump: dump)
    fpga_show_outputs(trace)
    puts "trace: #{fpga_rel(File.join(FPGA_ROM_DIR, "#{name}.sim.trace"))}"
    puts "waveform: #{fpga_rel(dump)}"
  end

  desc "Emulate PERIDOT-Air (clock default 125MHz, CE_DIV, pins) running a .rb/.mrb/.hex for <ms> ms (e.g. rake fpga:emu[fpga/corpus/blink.mrb,2000,1000,125])"
  task :emu, [:src, :ms, :ce_div, :mhz] do |_t, args|
    raise "usage: rake fpga:emu[<file.rb|file.mrb|file.hex>,<ms>,<CE_DIV>,<MHz>]" unless args[:src]
    require_fpga_tools!
    mhz = args[:mhz] ? Float(args[:mhz]) : FpgaEmu::DEFAULT_MHZ
    raise "MHz must be positive" unless mhz.positive?
    ok = fpga_emulate(args[:src], ms: (args[:ms] || 2000).to_i, ce_div: (args[:ce_div] || 1000).to_i, mhz: mhz)
    raise "board emulation differs from the reference interpreter" unless ok
  end

  namespace :emu do
    desc "Emulate PERIDOT-Air for every fpga/corpus/*.hex (600 ms, 125MHz, CE_DIV=1000) and compare the LEDs with the reference"
    task :check do
      require_fpga_tools!
      fpga_emu_exe(1000, FpgaEmu::DEFAULT_MHZ) # 並べる前に親で build する
      hexes = Dir[File.join(FpgaCorpus::DIR, "*.hex")].sort
      runs = FpgaParallel.map(hexes, timing: "emu") { |hex| fpga_capture { fpga_emulate(hex, ms: 600, ce_div: 1000, verbose: false) } }
      runs.each { |_, out| print out }
      failed = hexes.zip(runs).reject { |_, (ok, _)| ok }.map(&:first)
      raise "board emulation differs from the reference: #{failed.map { |h| File.basename(h) }.join(', ')}" unless failed.empty?
    end
  end

  desc "Run every fpga/corpus/*.hex on the reference interpreter and the simulated core, and compare"
  task :check do
    require_fpga_tools!
    hexes = Dir[File.join(FpgaCorpus::DIR, "*.hex")].sort
    raise "no fpga/corpus/*.hex. Run `rake fpga:corpus`" if hexes.empty?
    fpga_runner # 並べる前に親で1回だけ build する
    rows = FpgaParallel.map(hexes, timing: "check") do |hex|
      name = File.basename(hex, ".hex")
      stim = fpga_stim_path(hex)
      ref = fpga_ref_trace(hex, stim: stim, max: FPGA_DEFAULT_STEPS)
      FileUtils.mkdir_p FPGA_ROM_DIR
      File.write(File.join(FPGA_ROM_DIR, "#{name}.ref.trace"), ref.join("\n") + "\n")
      sim = fpga_sim_trace(hex, name: name, stim: stim, max: FPGA_DEFAULT_STEPS)
      r = FpgaCompare.compare(ref, sim)
      [name, r.ok, r.ok ? format("ok %-10s %5d I/O writes, %s", name, r.io_count, r.ending) : "FAIL #{name}\n#{r.message}"]
    end
    rows.each { |_, _, line| puts line }
    failed = rows.reject { |_, ok, _| ok }.map(&:first)
    raise "reference and simulation differ: #{failed.join(', ')} (traces in build/fpga/rom/)" unless failed.empty?
  end

  desc "Differential fuzzing: random ROMs on the reference interpreter vs the simulated core, full traces compared (e.g. rake fpga:fuzz[500,1])"
  task :fuzz, [:count, :seed] do |_t, args|
    require_fpga_tools!
    count = (args[:count] || 200).to_i
    seed = (args[:seed] || Random.new_seed % 100_000).to_i
    rng = Random.new(seed)
    dir = File.join(FPGA_BUILD_DIR, "fuzz")
    FileUtils.mkdir_p dir
    endings = Hash.new(0)
    stats = Hash.new(0)
    gc_progs = 0
    # program は親で rng の順に作る (seed ごとの program の列は1本ずつ回した時と同じ)。参照とシミュレーションを並べる
    progs = Array.new(count) do |i|
      heap = i % 4 == 3 # 4本に1本はヒープ (配列・Proc・GC) を突く形
      words = heap ? FpgaFuzz.heap_program(rng) : FpgaFuzz.program(rng)
      [i, heap, words, heap ? FpgaFuzz::HEAP_STEPS : 400, FpgaFuzz.stim(rng)]
    end
    fpga_runner
    fpga_runner(FpgaFuzz::HEAP_WORDS)
    runs = FpgaParallel.map(progs) do |i, heap, words, max, stim|
      hex = File.join(dir, "prog#{i}.hex")
      File.write(hex, FpgaFuzz.hex(words))
      stim_file = nil
      unless stim.empty?
        stim_file = File.join(dir, "prog#{i}.stimsrc")
        File.write(stim_file, stim.map { |r| r.join(" ") + "\n" }.join)
      end
      heap_size = heap ? FpgaFuzz::HEAP_WORDS : FpgaIsa::HEAP_SIZE # ヒープを突く形は小さいヒープで GC を何度も起こす
      vm = FpgaRefVm.new(words, stim: stim, heap_size: heap_size)
      ref = vm.run(max)
      sim = fpga_sim_trace(hex, name: "fuzz#{i}", stim: stim_file, max: max, heap: heap ? FpgaFuzz::HEAP_WORDS : nil)
      same = ref == sim
      File.delete(hex) if same
      File.delete(stim_file) if same && stim_file
      File.delete(*Dir[File.join(FPGA_ROM_DIR, "fuzz#{i}.*")]) if same
      [vm.stats, vm.gcs, same ? nil : [ref, sim], ref.last.split.first]
    end
    runs.each_with_index do |(vstats, gcs, diff, ending), i|
      if diff
        ref, sim = diff
        stim = progs[i][4]
        keep = File.join(dir, "fail_seed#{seed}_#{i}")
        FileUtils.mv File.join(dir, "prog#{i}.hex"), "#{keep}.hex"
        File.write("#{keep}.ref.trace", ref.join("\n") + "\n")
        File.write("#{keep}.sim.trace", sim.join("\n") + "\n")
        File.write("#{keep}.stim", stim.map { |r| r.join(" ") + "\n" }.join)
        raise "fuzz: program #{i} (seed #{seed}) differs.\n#{FpgaCompare.divergence(ref, sim, nil)}\nkept in #{fpga_rel(keep)}.*"
      end
      vstats.each { |k, v| stats[k] += v }
      gc_progs += 1 if gcs > 0
      endings[ending] += 1
    end
    puts "fuzz: #{count} random programs (seed #{seed}) identical on the reference and the core " \
         "(ended by halt #{endings['H']}, error #{endings['E']}, step limit #{endings['L']}; #{stats[:gc]} GC in #{gc_progs} program(s))\n" \
         "  reached: #{stats.sort.map { |k, v| "#{k} #{v}" }.join(', ')}"
  end

  desc "Run every gap target (corpus, gem examples and tests, examples/) on host PicoRuby and keep the output: the correctness oracle"
  task oracle: "fpga:picoruby" do
    dir = File.join(FPGA_BUILD_DIR, "oracle")
    FileUtils.rm_rf dir
    FileUtils.mkdir_p dir
    results = FpgaParallel.threads(FpgaGap.targets, timing: "oracle") { |path| FpgaOracle.run(path, dir: dir) }
    File.write(File.join(dir, "oracle.json"), JSON.pretty_generate(results.map(&:to_h).map { |h| h.merge(path: FpgaGap.rel(h[:path])) }))
    results.group_by(&:status).sort_by { |k, _| k.to_s }.each { |st, rs| puts format("%-13s %d", st, rs.size) }
    puts "outputs: #{fpga_rel(dir)}"
  end

  desc "Measure how many real PicoRuby programs (gem examples and tests, examples/, fpga/corpus) convert and run on the core, give the same output as host PicoRuby, and what blocks the rest"
  task :gap, [:verbose] => "fpga:picoruby" do |_t, args|
    require_fpga_tools!
    mrbc = FpgaCorpus.default_mrbc
    raise "#{mrbc} is not built. Run `rake fpga:picoruby`" unless File.executable?(mrbc)
    dir = File.join(FPGA_BUILD_DIR, "gap")
    FileUtils.rm_rf dir
    FileUtils.mkdir_p dir
    fpga_runner # 並べる前に親で1回だけ build する
    # 1 本ごとに変換し、変換できたものは参照とコアで走らせて突き合わせ、コアのコンソールの出力を host の PicoRuby (oracle) と比べる
    results = FpgaParallel.map(FpgaGap.targets, timing: "gap") do |path|
      r = FpgaGap.check(path, mrbc: mrbc, dir: dir)
      if r[:status] == :converted
        ref = fpga_ref_trace(r[:hex], stim: nil, max: FPGA_DEFAULT_STEPS)
        sim = fpga_sim_trace(r[:hex], name: "gap_#{File.basename(r[:hex], '.hex')}", stim: nil, max: FPGA_DEFAULT_STEPS)
        r[:status] = FpgaCompare.compare(ref, sim).ok ? :matched : :differs
        host = FpgaOracle.run(path, dir: dir)
        cut = FpgaCompare.io_lines(sim).last.to_s.match?(/\A[LT] /)
        r[:host] = FpgaOracle.judge(host, FpgaCompare.console(sim), fpga_cut: cut)
      end
      r
    end
    lines = []
    count = ->(st) { results.count { |r| r[:status] == st } }
    in_scope = results.size - count.(:out_of_scope)
    lines << "#{results.size} program(s): #{in_scope} in scope, #{count.(:out_of_scope)} out of scope (hardware the board lacks, or host-side tools)"
    lines << "in scope: #{count.(:matched) + count.(:differs)} convert, #{count.(:matched)} match the reference, " \
             "#{count.(:differs)} differ, #{count.(:blocked)} blocked"
    host = ->(v) { results.count { |r| r[:host] == v } }
    lines << "against host PicoRuby (the oracle): #{host.(:same)} same output, #{host.(:prefix)} same up to a cut (timeout or step limit), " \
             "#{host.(:differs)} different output, #{host.(:host_error)} not runnable on host (no gem or posix port)"
    lines << "blocked by (programs):"
    FpgaGap.histogram(results).each { |reason, n| lines << format("  %4d  %s", n, reason) }
    lines << "per program:"
    results.each do |r|
      host = r[:host] ? " host:#{r[:host]}" : ""
      lines << format("  %-13s %s%s%s", r[:status], FpgaGap.rel(r[:path]), host, r[:reasons].empty? ? "" : "  (#{r[:reasons].join(', ')})")
    end
    report = File.join(FPGA_BUILD_DIR, "gap.txt")
    File.write(report, lines.join("\n") + "\n")
    puts(args[:verbose] ? lines : lines.take_while { |l| l != "per program:" }.first(30))
    puts "full report: #{fpga_rel(report)}"
  end

  desc "Build the host picoruby that runs the converter and the oracle (build_config/fpga-tools.rb, no PICORB_DEBUG) into build/picoruby-fpga"
  task :picoruby do
    # vendor の rake の `all`。build の dir と、bin の symlink を置く dir (INSTALL_DIR) を harness の build/ に向け、
    # vendor/picoruby/bin (host のテストの VM) には触らない。firmware-patches/ を当てて build する (実機の firmware と同じ直し)。
    # GPIO の pin_num が MRB_INT64 でスタックを壊す不具合は picoruby master で直った (2026-12-16 時点) ので patch は持たない
    dir = FpgaConverter::PICORUBY_DIR
    with_firmware_patches do
      vendor_rake({ "MRUBY_CONFIG" => File.join(HARNESS_ROOT, "build_config", "fpga-tools.rb"), "MRUBY_BUILD_DIR" => dir,
                    "INSTALL_DIR" => File.join(dir, "bin"), "PICORB_DEBUG" => nil }, "all")
    end
  end

  desc "Regenerate fpga/corpus/*.{mrb,dump,hex,lst} and docs/fpga-opcodes.md (mrbc and the PicoRuby converter)"
  task corpus: :picoruby do
    FpgaCorpus.write(FpgaCorpus.default_mrbc, FpgaConverter.default_picoruby)
    puts "wrote #{FpgaCorpus.names.size} program(s) and #{fpga_rel(FpgaCorpus::TABLE)}"
  end

  namespace :corpus do
    desc "Check that fpga/corpus/* and docs/fpga-opcodes.md match mrbc and the PicoRuby converter (needs vendor/picoruby)"
    task check: "fpga:picoruby" do
      stale = FpgaCorpus.stale(FpgaCorpus.default_mrbc, FpgaConverter.default_picoruby)
      raise "out of date (run `rake fpga:corpus`): #{stale.join(', ')}" unless stale.empty?
      puts "fpga corpus is up to date"
    end
  end

  desc "Regenerate fpga/rtl/mrb_pkg.sv from tools/fpga/isa.rb and io_map.rb"
  task :gen do
    FpgaGenPkg.write
    puts "wrote #{FpgaGenPkg::PATH.sub("#{HARNESS_ROOT}/", '')}"
  end

  namespace :fpconv do
    desc "Regenerate fpga/tb/mrb_fpconv_vectors.txt (Float <-> decimal answers from tools/fpga/fpconv.rb for mrb_fpconv_tb)"
    task :vectors do
      require_relative "../tools/fpga/fpconv_vectors"
      path = File.join(FPGA_TB_DIR, "mrb_fpconv_vectors.txt")
      File.write(path, FpgaFpconvVectors.lines.join("\n") + "\n")
      puts "wrote #{path.sub("#{HARNESS_ROOT}/", '')}"
    end
  end

  desc "Everything for the FPGA core without a board: Ruby tools, testbenches, reference vs simulation, board emulation"
  task test: ["test:fpga", "fpga:tb", "fpga:check", "fpga:emu:check", "fpga:fuzz:ci"]

  namespace :fuzz do
    desc "fpga:fuzz with a fixed seed and 300 programs (part of fpga:test)"
    task :ci do
      Rake::Task["fpga:fuzz"].invoke(300, 1)
    end
  end

  # ---- PERIDOT-Air 実機 (issue #10 #11)。合成は Quartus、書き込みは openFPGALoader
  desc "Synthesize for PERIDOT-Air with Quartus (local quartus_sh, or FPGA_QUARTUS_HOST over ssh). e.g. rake fpga:build[fpga/corpus/blink.mrb]"
  task :build, [:src, :ce_div] do |_t, args|
    raise "usage: rake fpga:build[<file.rb|file.mrb>,<CE_DIV>]" unless args[:src]
    hex = fpga_rom(args[:src])
    fpga_quartus_compile(FpgaQuartus.write_project(FPGA_BOARD_BUILD, hex, ce_div: (args[:ce_div] || 1000).to_i))
  end

  desc "Write the last fpga:build into PERIDOT-Air's SRAM over USB-Blaster with openFPGALoader (lost at power off)"
  task :flash do
    svf = FpgaQuartus.svf_path(FPGA_BOARD_BUILD)
    raise "no #{svf.sub("#{HARNESS_ROOT}/", '')}. Run `rake fpga:build[...]` first" unless File.file?(svf)
    unless fpga_tool?("openFPGALoader")
      raise "openFPGALoader not found. `brew install openfpgaloader` (macOS) / `apt-get install openfpgaloader` (Linux)"
    end
    sh "openFPGALoader", "-c", ENV["FPGA_CABLE"] || "usb-blaster", svf
  end

  desc "Show the JTAG chain and the configuration flash (EPCQ16 compatible) over USB-Blaster with openFPGALoader"
  task :detect do
    fpga_require_loader!
    fpga_load_bridge(skip_reset: false)
  end

  namespace :flash do
    desc "Back up PERIDOT-Air's configuration flash (2 MiB) read twice and checked equal (default tmp/epcq-backup/peridot_air-epcq-<YYYYMMDD-HHMMSS>.bin)"
    task :backup, [:path] do |_t, args|
      fpga_require_loader!
      path = args[:path] || File.join(HARNESS_ROOT, "tmp", "epcq-backup", "peridot_air-epcq-#{Time.now.strftime('%Y%m%d-%H%M%S')}.bin")
      second = "#{path}.second"
      fpga_load_bridge
      fpga_dump_flash(path, FpgaQuartus::FLASH_SIZE)
      fpga_dump_flash(second, FpgaQuartus::FLASH_SIZE)
      same = FileUtils.compare_file(path, second)
      FileUtils.rm_f second
      raise "two reads of the flash differ; #{fpga_rel(path)} is not trustworthy" unless same
      puts "backup: #{fpga_rel(path)} (#{FpgaQuartus::FLASH_SIZE} bytes, two reads identical)"
    end

    desc "Write the last fpga:build / fpga:rite:build .rbf into the configuration flash (EPCQ) and verify it; boots from it after a micro-B replug"
    task :epcq do
      rbf = FpgaQuartus.rbf_path(FPGA_BOARD_BUILD)
      raise "no #{fpga_rel(rbf)}. Run `rake fpga:rite:build` first" unless File.file?(rbf)
      fpga_require_loader!
      bytes = File.binread(rbf)
      raise "#{fpga_rel(rbf)} has #{bytes.bytesize} bytes, the flash holds #{FpgaQuartus::FLASH_SIZE}" if bytes.bytesize > FpgaQuartus::FLASH_SIZE
      fpga_load_bridge
      sh "openFPGALoader", "-c", fpga_cable, "--fpga-part", FpgaQuartus::BRIDGE_PART,
         "-f", "--skip-load-bridge", "--skip-reset", rbf
      fpga_load_bridge
      dump = File.join(FPGA_BUILD_DIR, "epcq-verify.bin")
      fpga_dump_flash(dump, bytes.bytesize)
      bad = FpgaQuartus.mismatches(FpgaQuartus.flash_image(bytes), File.binread(dump))
      unless bad.empty?
        raise "flash differs from #{fpga_rel(rbf)} at #{bad.size} byte(s), first offsets: #{bad.first(10).map { |i| format('0x%X', i) }.join(' ')}"
      end
      puts "verified: #{bytes.bytesize} bytes of #{fpga_rel(rbf)} are in the flash"
      puts "Unplug and replug micro-B to boot from the EPCQ."
    end
  end

  desc "Resource gate: count RTL parts with yosys for a board (gw5a = ModRetro Chromatic, the default; cycloneiv = PERIDOT-Air) and compare with the budget (e.g. rake fpga:synth[rite_core] or rake fpga:synth[rite_core,cycloneiv])"
  task :synth, [:name, :device] do |_, args|
    raise "fpga:synth: device must be one of #{FpgaSynth::DEVICES.join(', ')}" if args[:device] && !FpgaSynth::DEVICES.include?(args[:device].to_sym)
    device = (args[:device] || :gw5a).to_sym
    fpga_synth_gate(args[:name] ? [args[:name]] : FpgaSynth::TARGETS.select { |_, t| t[:budget].key?(device) }.keys, device)
  end
end

def fpga_synth_gate(names, device)
  over = []
  names.each do |name|
    t = FpgaSynth::TARGETS.fetch(name) { raise "unknown synth target #{name} (#{FpgaSynth::TARGETS.keys.join(', ')})" }
    budget = t[:budget].fetch(device)
    if name.start_with?("rite_v2_") # マイクロ命令の記憶と package は生成物
      require_relative "../tools/fpga/v2/core_sim"
      FpgaV2::CoreSim.write_ucode
    end
    r = FpgaSynth.run(files: t[:files].map { |f| File.join(HARNESS_ROOT, f) }, top: t[:top], params: t[:params] || {},
                      blackbox: t[:blackbox] || [], flatten: t[:flatten] || false, cut_memory: t[:cut_memory] || false, device: device)
    puts FpgaSynth.report(r, budget)
    over << name unless r.over(budget).empty?
  end
  raise "over budget (#{device}): #{over.join(', ')}" unless over.empty?
end

# v2 のコア (docs/superpowers/plans/2026-09-27-fpga-v2.md)。参照 v2 と firmware を host の PicoRuby と比べる
namespace :fpga do
  namespace :v2 do
    # fpga/v2/programs を host と比べる。gc_stress: stress の N (D87、起動の後から)。heap: "small" で小さいヒープ (計画 S6 §9.3)。
    # stress か小さいヒープの時は GC の検査 (gc_check.rb) が付き、GC の数を出す
    def v2_programs(gc_stress: 0, heap_size: nil, gc_stress_incremental: false)
      require_relative "../tools/fpga/v2/build"
      progs = Dir[File.join(FPGA_DIR, "v2", "programs", "*.rb")].sort
      max = gc_stress.zero? ? 100_000_000 : 4_000_000_000 # 起動は約 1,200 万命令 (板の gem の mrblib、S7-4)
      results = FpgaParallel.map(progs, timing: "v2programs") do |path|
        host, = Open3.capture2(FpgaConverter.default_picoruby, path)
        out, ref = begin
          FpgaV2::Build.run_source(File.read(path), max_steps: max, gc_stress: gc_stress, heap_size: heap_size,
                                                         gc_stress_incremental: gc_stress_incremental)
        rescue FpgaV2::Ref::Error => e
          ["[ref stopped: #{e.message}]", nil]
        end
        st = ref ? %i[trap gc gc_freed heap_page_free stress_alloc].to_h { |k| [k, ref.stats[k]] } : {}
        [File.basename(path, ".rb"), host.b == out, ref&.steps.to_i, st]
      end
      results.each do |name, ok, steps, st|
        gc = heap_size || !gc_stress.zero? ? format("  gc %d freed %d pages freed %d E %d", st[:gc], st[:gc_freed], st[:heap_page_free], st[:stress_alloc]) : ""
        puts format("%-4s %-16s %10d insns %6d traps%s", ok ? "ok" : "DIFF", name, steps, st[:trap].to_i, gc)
      end
      bad = results.reject { |r| r[1] }.map(&:first)
      raise "differ from host: #{bad.join(', ')}" unless bad.empty?
      low = gc_stress.zero? ? [] : results.reject { |_, _, _, st| FpgaV2::Build.stress_gc_ok?(st, gc_stress) }.map(&:first)
      raise "stress did not run enough GCs (plan S6 section 9.2): #{low.join(', ')}" unless low.empty?
      results
    end

    desc "Run fpga/v2/programs/*.rb on the v2 reference + firmware and compare the output with host PicoRuby (rake fpga:v2:check[small] for the small heap)"
    task :check, [:heap] => "fpga:picoruby" do |_, args|
      require_relative "../tools/fpga/v2/image"
      v2_programs(heap_size: args[:heap] == "small" ? FpgaV2::Image::SMALL_HEAP : nil)
    end

    desc "GC stress (plan S6 section 9.2, D87): boot with a full GC on every allocation, then fpga/v2/programs with stress N from the end of boot, with the GC checks (rake fpga:v2:stress[inc] for one incremental step per allocation, stress[minor] for one minor GC per allocation)"
    task :stress, [:n] => "fpga:picoruby" do |_, args|
      require_relative "../tools/fpga/v2/build"
      n, inc = FpgaV2::Build.stress_arg(args[:n] || 1)
      t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      out, ref = FpgaV2::Build.run_source("", max_steps: 40_000_000_000, gc_stress: 1, gc_stress_boot: true, gc_stress_incremental: inc)
      raise "boot under stress printed #{out.inspect}" unless out.empty?

      st = ref.stats
      puts format("ok   boot (stress #{inc ? args[:n] : 1})  %12d insns  gc %d freed %d E %d  %.0f s", ref.steps, st[:gc], st[:gc_freed], st[:stress_alloc],
                  Process.clock_gettime(Process::CLOCK_MONOTONIC) - t)
      v2_programs(gc_stress: n, gc_stress_incremental: inc)
    end

    desc "Run fpga/v2/board/*.rb (blink, endless loops) on host PicoRuby and the v2 reference with the board model, and compare the pin changes up to a virtual time (e.g. rake fpga:v2:pins[3000], ms)"
    task :pins, [:until_ms] => "fpga:picoruby" do |_, args|
      require_relative "../tools/fpga/v2/pins"
      until_ms = (args[:until_ms] || FpgaV2::Pins::UNTIL_MS).to_i
      results = FpgaParallel.map(FpgaV2::Pins.programs, timing: "v2pins") { |path| FpgaV2::Pins.check(path, until_ms: until_ms) }
      results.each do |r|
        puts format("%-4s %-16s %4d pin change(s) up to %d ms, %8d insns", r.ok? ? "ok" : "DIFF", r.name, r.ref_pins.size, until_ms, r.steps)
        next if r.ok?

        puts "  host:", FpgaV2::Pins.format_pins(r.host_pins).map { |l| "    #{l}" }, "  ref:", FpgaV2::Pins.format_pins(r.ref_pins).map { |l| "    #{l}" }
        puts "  console differs: host #{r.host_out.inspect} ref #{r.ref_out.inspect}" unless r.host_out == r.ref_out
      end
      bad = results.reject(&:ok?).map(&:name)
      raise "differ from host: #{bad.join(', ')}" unless bad.empty?
    end

    desc "Run the rite apps (fpga/rite/*.rb with their .stim, the game included) on the v2 reference with the board model, and compare the pin, lcd and psg lines with host PicoRuby (rake fpga:v2:apps[ms])"
    task :apps, [:until_ms] => "fpga:picoruby" do |_, args|
      require_relative "../tools/fpga/v2/pins"
      until_ms = (args[:until_ms] || FpgaRite::UNTIL_MS).to_i
      results = FpgaParallel.map(FpgaRite.programs, timing: "v2apps") { |rb| FpgaV2::Pins.app(rb, until_ms: until_ms) }
      results.each do |r|
        puts format("%-4s %-12s %5d line(s) up to %d ms, %9d insns", r.ok? ? "ok" : "DIFF", r.name, r.ref.size, until_ms, r.steps)
        puts "  #{FpgaRite.first_difference(r.host, r.ref)}" unless r.ok?
      end
      bad = results.reject(&:ok?).map(&:name)
      raise "differ from host: #{bad.join(', ')}" unless bad.empty?
    end

    desc "Make a playable page of an app on the v2 reference compiled to wasm: screen, sound, buttons, instructions per frame (rake fpga:v2:play[fpga/rite/rhythm.rb], open the .html in a browser). Building the engine needs Spinel and emcc; after that only mrbc"
    task :play, [:app] => "fpga:picoruby" do |_, args|
      require_relative "../tools/fpga/v2/emu_build"
      puts fpga_rel(FpgaV2::Emu.page(args[:app] || "fpga/rite/rhythm.rb"))
    end

    desc "Run the rite apps in the wasm of fpga:v2:play (on node) and compare the pin, lcd and psg lines with host PicoRuby. Also compare the .mrb of the page's compiler with the host mrbc, byte for byte. Needs node, Spinel and emcc"
    task play_check: "fpga:picoruby" do
      require_relative "../tools/fpga/v2/emu_build"
      require_relative "../tools/fpga/v2/pins"
      FpgaV2::Emu.engine
      bad = FpgaParallel.map(FpgaRite.programs, timing: "v2play") do |rb|
        r = FpgaV2::Emu.run(rb, stim: FpgaV2::Pins.stim(rb), until_ms: FpgaRite::UNTIL_MS)
        [rb, FpgaRite.first_difference(FpgaRite.host(rb), r.lines), r.lines == FpgaRite.host(rb), r.lines.size]
      end.reject do |rb, diff, ok, n|
        puts format("%-4s %-12s %5d line(s)", ok ? "ok" : "DIFF", File.basename(rb, ".rb"), n)
        puts "  #{diff}" unless ok
        ok
      end
      raise "differ from host: #{bad.map(&:first).join(', ')}" unless bad.empty?

      n, wrong = FpgaV2::Emu.check_compiler
      puts "compiler: #{n - wrong.size} of #{n} .rb files give the same .mrb as the host mrbc"
      raise "the page's compiler differs: #{wrong.join(', ')}" unless wrong.empty?
    end

    desc "Cost of v2 in instructions on the reference (firmware and GC included): one operation, and one frame of the game loads in fpga/v2/loads"
    task cost: "fpga:picoruby" do
      require_relative "../tools/fpga/v2/cost"
      FpgaV2::Cost.loads.each { |l| puts format("%-24s %8d insns/frame", l, FpgaV2::Cost.frame(l)) }
      FpgaV2::Cost.ops.each { |op, v| puts format("%-24s %8.0f insns", op, v) }
    end

    desc "Run mruby's tests (accept), the tests of the board's gems (gem_accept) and fpga/v2/programs from the end of the boot to the end on the v2 core alone (RTL, Verilator), and compare the output with the reference. All of them take about an hour and a half (rake fpga:v2:core_accept[array+programs/basics], or a group with a slash at the end: gem/)"
    task :core_accept, [:names] => "fpga:picoruby" do |_, args|
      require_relative "../tools/fpga/v2/core_accept"
      names = args[:names].to_s.empty? ? FpgaV2::CoreAccept.names : args[:names].split(/[ +]/).flat_map { |n| n.end_with?("/") ? FpgaV2::CoreAccept.names.select { |x| x.start_with?(n) } : [n] }
      FpgaV2::CoreAccept.prepare(names)
      results = FpgaParallel.map(names, timing: "v2coreaccept") do |n|
        FpgaV2::CoreAccept.check(n).tap { |r| warn format("%-4s %-28s %10d insns %11d cycles  %s", r.ok ? "ok" : "BAD", r.name, r.insns, r.cycles, r.text) }
      end
      insns, cycles = %i[insns cycles].map { |k| results.sum(&k) }
      bad = results.reject(&:ok)
      puts "v2 core accept: #{results.size - bad.size} of #{results.size} file(s) same as the reference, #{insns} insns, #{format('%.2f', cycles.fdiv([insns, 1].max))} cycles/insn"
      raise "the core differs: #{bad.map(&:name).join(', ')}" unless bad.empty?
    end

    desc "Run the rite apps on the whole v2 circuit (core, caches, a model of the PSRAM shared with the video, clock, devices; Verilator) and compare the pin, lcd and psg lines with host PicoRuby (rake fpga:v2:sys[ms,blink+rhythm]; 2000 ms take about a minute an app)"
    task :sys, [:until_ms, :names] => "fpga:picoruby" do |_, args|
      require_relative "../tools/fpga/v2/sys_sim"
      until_ms = args[:until_ms].to_s.empty? ? FpgaRite::UNTIL_MS : args[:until_ms].to_i
      names = args[:names].to_s.split(/[ +]/)
      apps = FpgaRite.programs.select { |rb| names.empty? || names.include?(File.basename(rb, ".rb")) }
      FpgaV2::SysSim.sim_bin
      FpgaV2::Build.booted(heap_size: FpgaV2::CoreSim::HEAP)
      results = FpgaParallel.map(apps, timing: "v2sys") { |rb| FpgaV2::SysSim.check(rb, File.join(FpgaV2::CoreSim::BUILD, "sysrun", File.basename(rb, ".rb")), until_ms: until_ms) }
      results.each do |r|
        puts format("%-4s %-8s %5d line(s) up to %d ms, late %3d ms, %8d insns, %.1f%% busy  %s", r.ok ? "ok" : "DIFF", r.name, r.lines, until_ms, r.lag, r.insns.to_i, 100.0 * r.busy.to_i / [r.cycles.to_i, 1].max, r.ok ? (r.moved.zero? ? "" : "(#{r.moved} button edge(s) moved on the host to meet the same turn of the loop)") : r.text)
      end
      bad = results.reject(&:ok).map(&:name)
      raise "differ from host: #{bad.join(', ')}" unless bad.empty?
    end

    desc "Write tools/fpga/v2/ref_gen.rb, the reference's side of the firmware functions annotated %a{place:microcode} (run it after changing an annotation or one of them)"
    task :ugen do
      require_relative "../tools/fpga/v2/image"
      File.write("tools/fpga/v2/ref_gen.rb", FpgaV2::Ugen.ref_source)
      FpgaV2::Ugen.names.each { |n| puts format("%-20s %s", FpgaV2::Ugen.find(n)[1], n) }
      puts "#{FpgaV2::Ugen.names.size} function(s)"
    end

    desc "Write docs/research/fpga-ledger.md (balance sheet, where the cycles go, journal and yields) from fpga/v2/ledger.rb and the last measurement"
    task :ledger do
      require_relative "../tools/fpga/v2/ledger"
      l = FpgaV2::Ledger
      File.write(l::DOC, l.load.document(JSON.parse(File.read(l::PL))))
      puts l::DOC
    end

    desc "Measure for the ledger: where the cycles go (fpga/v2/ledger_pl.json) and the cycles of the fixed jobs, to be posted in fpga/v2/ledger.rb. AWFY=<dir> adds deltablue and bounce"
    task ledger_measure: :picoruby do
      require_relative "../tools/fpga/v2/ledger"
      l = FpgaV2::Ledger
      books = l.measure
      File.write(l::PL, "#{JSON.pretty_generate(books)}\n")
      puts "work: { #{books[:ideal].map { |k, s| "#{k}: #{s[:cycles]}" }.join(', ')} }"
      Rake::Task["fpga:v2:ledger"].invoke
    end

    desc "RuboCop: can the firmware functions annotated %a{place:microcode} become microcode? (.rubocop.yml, tools/fpga/v2/microcode_cop.rb)"
    task :lint do
      ruby Gem.bin_path("rubocop", "rubocop"), "--cache", "false"
    end

    desc "Assemble the microcode of the v2 core (fpga/v2/ucode/*.rb) into build/fpga/v2core/{ucode.hex,rite_v2_ucode_pkg.sv}, for a synthesis outside of rake"
    task :ucode do
      require_relative "../tools/fpga/v2/core_sim"
      puts FpgaV2::CoreSim.write_ucode.map { |f| fpga_rel(f) }, "#{FpgaV2::CoreSim.ucode.code.size} of #{FpgaV2::Ucode::DEPTH} microinstructions"
    end

    desc "Measure the v2 core with its caches in Gowin (size and Fmax, not for the board): writes build/fpga/v2gowin and runs gw_sh there. " \
         "Without gw_sh it only writes the project; copy the directory and run `gw_sh build.tcl` in it"
    task :gowin do
      require_relative "../tools/fpga/v2/gowin"
      dir = FpgaV2::GowinProject.write
      puts "project: #{fpga_rel(dir)}"
      gw = ChromaticGowin.gw_sh or next puts("gw_sh is not here (GOWIN_SH=<path>, or tools/chromatic/container on PATH). The project is ready")
      lic = ENV["GOWIN_LICENSE"].to_s
      FileUtils.cd(dir) { sh(lic.empty? ? {} : { "GOWIN_LICENSE" => File.expand_path(lic, HARNESS_ROOT) }, gw, "build.tcl") }
      puts ChromaticGowin.format_report(ChromaticGowin.report(dir))
      puts "timing paths: #{Dir[File.join(ChromaticGowin.pnr_dir(dir), '*_tr_content.html')].map { |f| fpga_rel(f) }.join(' ')}"
    end

    desc "Write the board image of an app: the memory after the boot with the app in place, as the word stream that fpga/rtl/rite_v2_load.sv reads (rake fpga:v2:image[fpga/rite/rhythm.rb] -> build/fpga/v2core/<app>.img)"
    task :image, [:app] => "fpga:picoruby" do |_, args|
      require_relative "../tools/fpga/v2/board_image"
      app = args[:app] || "fpga/rite/rhythm.rb"
      out = File.join(FpgaV2::CoreSim::BUILD, "#{File.basename(app, '.*')}.img")
      FpgaV2::CoreSim.write_ucode
      stream = FpgaV2::BoardImage.stream(FpgaV2::BoardImage.memory(File.extname(app) == ".mrb" ? File.binread(app) : FpgaV2::Build.compile([app])))
      File.binwrite(out, stream)
      puts "#{fpga_rel(out)}: #{stream.bytesize} bytes"
    end

    desc "Lockstep: run the v2 core (RTL, microcode in fpga/v2/ucode) from the middle of a load and compare every instruction and the whole memory with the reference (rake fpga:v2:core[load,count])"
    task :core, [:load, :count] => "fpga:picoruby" do |_, args|
      require_relative "../tools/fpga/v2/core_sim"
      require_relative "../tools/fpga/v2/cost"
      (args[:load] ? [args[:load]] : FpgaV2::Cost.loads).each do |l|
        r = FpgaV2::CoreSim.check(FpgaV2::Cost.load_source(l, 100_000), File.join(FpgaV2::CoreSim::BUILD, l), skip: 1_500_000, count: (args[:count] || 60_000).to_i)
        raise "#{l}: #{r.text}" unless r.ok

        puts format("ok   %-12s %d insns, %.2f cycles/insn", l, r.insns, r.cycles.fdiv(r.insns))
        puts "       " + r.ops.sort_by { |_, (_, c)| -c }.first(12).map { |n, (k, c)| format("%s %.1f%% (%d x %.1f)", n, 100.0 * c / r.cycles, k, c.fdiv(k)) }.join(", ")
      end
    end
    desc "Memory waits of the game loads: replay the reference's memory accesses through the caches and the PSRAM port (rite_mem) in Verilator, with and without the video traffic"
    task mem: "fpga:picoruby" do
      require_relative "../tools/fpga/v2/cost"
      require_relative "../tools/fpga/rite_mem"
      FpgaRiteMem.sim_bin
      FpgaV2::Cost.loads.map do |l|
        Thread.new do
          f = File.join(FpgaRiteMem::BUILD, "#{l}.txt")
          FpgaV2::Cost.trace(l, f, skip: 1_500_000, count: 1_000_000)
          [l, [false, true].map { |v| FpgaRiteMem.trace(f, video: v) }]
        end
      end.map(&:value).each do |l, ws|
        w = ws[0]
        puts format("%-12s per 1000 insns: %.1f data accesses, insn miss %.1f, data miss %.1f, writeback %.1f; wait per insn %.2f cycles, %.2f with video",
                    l, *[w.data, w.i_miss, w.d_miss, w.writebacks].map { |x| x * 1000.0 / w.insns }, *ws.map(&:per_insn))
      end
    end
    desc "Differential fuzzing of v2: random mruby source programs on host PicoRuby vs the v2 reference + firmware; gc_stress N runs a full GC every N allocations from the end of boot (e.g. rake fpga:v2:fuzz[100,1,1]); heap small for the small heap"
    task :fuzz, [:count, :seed, :gc_stress, :heap] => "fpga:picoruby" do |_, args|
      require_relative "../tools/fpga/v2/fuzz"
      count = (args[:count] || 100).to_i
      seed = (args[:seed] || 1).to_i
      stress, inc = FpgaV2::Build.stress_arg(args[:gc_stress] || 0)
      heap = args[:heap] == "small" ? FpgaV2::Image::SMALL_HEAP : nil
      rng = Random.new(seed)
      srcs = Array.new(count) { FpgaV2::Fuzz.program(rng) } # 親が seed の順に作る (並べても同じ列)
      FpgaV2::Build.booted(gc_stress: stress, heap_size: heap, gc_stress_incremental: inc) # 起動は親で 1 回
      results = FpgaParallel.map(srcs) { |src| FpgaV2::Fuzz.check(src, picoruby: FpgaConverter.default_picoruby, gc_stress: stress, heap_size: heap, gc_stress_incremental: inc) }
      dir = File.join(FPGA_BUILD_DIR, "v2fuzz")
      FileUtils.mkdir_p dir
      bad = results.each_with_index.reject { |r, _| r.ok }
      bad.each { |r, i| File.write(File.join(dir, "seed#{seed}_stress#{inc ? 'inc' : stress}_#{i}.rb"), r.src) }
      stats = Hash.new(0)
      results.each { |r| r.stats.each { |k, v| stats[k] += v } }
      puts "v2 fuzz: #{count} program(s) (seed #{seed}, gc_stress #{inc ? 'inc' : stress}#{heap ? ', small heap' : ''}), #{count - bad.size} same as host, #{bad.size} differ"
      puts "  reached: " + stats.sort.map { |k, v| "#{k} #{v}" }.join(", ")
      raise "#{bad.size} program(s) differ (kept in #{fpga_rel(dir)})" unless bad.empty?
      low = stress.zero? ? [] : results.each_index.reject { |i| FpgaV2::Build.stress_gc_ok?(results[i].stats, stress) }
      raise "stress did not run enough GCs (plan S6 section 9.2) in program(s) #{low.join(', ')}" unless low.empty?
    end

    desc "Inventory: host reflection vs C and mrblib sources, written to fpga/v2/inventory.tsv (plan S2)"
    task inventory: "fpga:picoruby" do
      require_relative "../tools/fpga/v2/inventory"
      inv = FpgaV2::Inventory
      r = inv.build(picoruby: FpgaConverter.default_picoruby)
      require_relative "../tools/fpga/v2/vm_table"
      ops, uncovered = FpgaV2::VmTable.build
      File.write(FpgaV2::VmTable::OUT, FpgaV2::VmTable.tsv(ops))
      File.write(inv::OUT, inv.tsv(r))
      File.write(inv::UNMATCHED, inv.unmatched_tsv(r, arena_outside_ops: uncovered))
      require_relative "../tools/fpga/v2/needs"
      File.write(FpgaV2::Needs::ASSERT_NEEDS, FpgaV2::Needs.assert_needs)
      File.write(FpgaV2::Needs::GEMS, FpgaV2::Needs.assert_gems)
      require_relative "../tools/fpga/v2/annotations"
      gc_rows = FpgaV2::Annotations.gc_rows
      File.write(FpgaV2::Annotations::GC_CALLS, FpgaV2::Annotations.gc_calls_tsv(gc_rows))
      puts "v2 gc calls: #{gc_rows.size} firmware def(s) touch the GC API, #{gc_rows.count { |x| !x[4].empty? }} still miss some (plan S6 §3.5)"
      puts "v2 ops: #{ops.size} opcodes, #{ops.count { |o| o[:arena] != 'none' }} restore the arena, " \
           "#{uncovered.size} restore site(s) outside any opcode"
      board = r.rows.count { |x| x[:board] == "yes" }
      found = r.rows.count { |x| x[:board] == "yes" && x[:src] != "-" }
      puts "v2 inventory: #{r.rows.size} entries on host (#{board} in board gems, #{found} of them with a source), " \
           "#{r.host_only.size} host only, #{r.source_only.size} source only, #{r.problems.size} unresolved, " \
           "#{(r.board - r.host).size} board gem(s) not on host"
      puts "  wrote #{fpga_rel(inv::OUT)} and #{fpga_rel(inv::UNMATCHED)}"
    end

    desc "Build the host picoruby the acceptance runs compare with (build_config/fpga-accept.rb: fpga-tools.rb plus the C helpers of mruby's tests) into build/picoruby-accept"
    task :accept_picoruby do
      require_relative "../tools/fpga/v2/accept"
      dir = FpgaV2::Accept::PICORUBY_DIR
      with_firmware_patches do
        vendor_rake({ "MRUBY_CONFIG" => File.join(HARNESS_ROOT, "build_config", "fpga-accept.rb"), "MRUBY_BUILD_DIR" => dir,
                      "INSTALL_DIR" => File.join(dir, "bin"), "PICORB_DEBUG" => nil }, "all")
      end
    end

    desc "Build the host picoruby with gcov counters (build_config/fpga-accept.rb, --coverage -O0) into build/picoruby-gcov"
    task :gcov_picoruby do
      require_relative "../tools/fpga/v2/host_gcov"
      dir = FpgaV2::HostGcov::DIR
      with_firmware_patches do
        vendor_rake({ "MRUBY_CONFIG" => File.join(HARNESS_ROOT, "build_config", "fpga-accept.rb"), "MRUBY_BUILD_DIR" => dir,
                      "INSTALL_DIR" => File.join(dir, "bin"), "PICORB_DEBUG" => nil,
                      "CFLAGS" => "-g -O0 -Wall --coverage", "LDFLAGS" => "--coverage" }, "all")
      end
    end

    desc "Test reach on host C: run the accept and gem_accept host side on the gcov picoruby and sum gcov per C function (docs/fpga-v2-accept-method.md)"
    task gcov: :gcov_picoruby do
      require_relative "../tools/fpga/v2/host_gcov"
      hg = FpgaV2::HostGcov
      hg.reset
      FpgaParallel.map(FpgaV2::Accept.names, timing: "gcov") { |n| hg.run_accept(n) }
      FpgaParallel.map(FpgaV2::GemAccept::GEMS, timing: "gcov_gem") { |g| hg.run_gem(g) }
      fns = hg.functions
      FileUtils.mkdir_p hg::OUT
      rel = ->(p) { p.delete_prefix("#{FpgaV2::Inventory::VENDOR}/") }
      File.write(File.join(hg::OUT, "functions.tsv"),
                 (["file\tfunction\tline\tcalls\tlines_hit\tlines\tbranches_hit\tbranches"] +
                  fns.sort_by { |f| [f.file, f.line.to_i] }.map { |f| [rel.(f.file), f.name, f.line, f.count, f.lines_hit, f.lines, f.branches_hit, f.branches].join("\t") }).join("\n") + "\n")
      defs = hg.firmware_defs(fns)
      File.write(File.join(hg::OUT, "firmware.tsv"),
                 (["firmware\tdef\tc_file\tc_function\tc_calls\tc_lines_hit\tc_lines"] +
                  defs.map do |d, f|
                    [d.file + ":#{d.line}", "#{d.owner}#{d.sing ? '.' : '#'}#{d.name}", *d.ann.split[0, 2], f&.count, f&.lines_hit, f&.lines].join("\t")
                  end).join("\n") + "\n")
      lh = fns.sum(&:lines_hit)
      ln = fns.sum(&:lines)
      bh = fns.sum(&:branches_hit)
      bn = fns.sum(&:branches)
      pct = ->(a, b) { b.zero? ? "-" : format("%.1f%%", 100.0 * a / b) }
      mruby = fns.select { |f| f.file.include?("/picoruby-mruby/lib/mruby/") }
      puts "host C (vendor/picoruby): #{fns.count { |f| f.count.to_i.positive? }} / #{fns.size} functions called, " \
           "lines #{lh} / #{ln} (#{pct.(lh, ln)}), branches #{bh} / #{bn} (#{pct.(bh, bn)})"
      ml = mruby.sum(&:lines_hit)
      mn = mruby.sum(&:lines)
      mb = mruby.sum(&:branches_hit)
      mbn = mruby.sum(&:branches)
      puts "  of which mruby (picoruby-mruby/lib/mruby): lines #{ml} / #{mn} (#{pct.(ml, mn)}), branches #{mb} / #{mbn} (#{pct.(mb, mbn)})"
      reached = defs.count { |_, f| f&.count.to_i.positive? }
      unreached = defs.count { |_, f| f && f.count.to_i.zero? }
      unbuilt = defs.count { |_, f| f.nil? }
      puts "firmware defs with a C function: #{defs.size}; C reached by the tests #{reached}, not reached #{unreached}, " \
           "not in the host build #{unbuilt}. details in #{fpga_rel(hg::OUT)}"
    end

    desc "Coverage: look up every host method and constant (fpga/v2/inventory.tsv) by name on the v2 reference, per gem (issue #30)"
    task coverage: "fpga:picoruby" do
      require_relative "../tools/fpga/v2/coverage"
      cov = FpgaV2::Coverage
      rows = cov.rows
      src = cov.probe_source(rows)
      host = cov.run_host(src, picoruby: FpgaConverter.default_picoruby)
      bad = rows.each_index.reject { |i| host[i] == "y" }
      raise "coverage probe is not all y on host (#{bad.size} row(s), first #{bad.first(5).inspect})" unless bad.empty?
      FpgaParallel.enable_yjit
      res, err = cov.run_ref_all(rows)
      File.write(cov::OUT, cov.tsv(rows, res))
      s = cov.summary(rows, res)
      s.sort_by { |g, h| [-h.values.sum, g] }.each do |g, h|
        puts format("  %-40s y %4d  n %4d  noowner %4d  err %4d  / %4d", g[0, 40], h["y"], h["n"], h["noowner"], h["err"], h.values.sum)
      end
      tot = Hash.new(0)
      s.each_value { |h| h.each { |k, v| tot[k] += v } }
      puts "v2 coverage: #{rows.size} host row(s), #{tot['y']} on the reference, #{tot['n']} missing, " \
           "#{tot['noowner']} with no owner, #{tot['err']} not checked (err)#{err ? ", reference stopped: #{err}" : ''}. " \
           "wrote #{fpga_rel(cov::OUT)}"
    end

    desc "Acceptance: mruby test/t per assert on host PicoRuby vs the v2 reference + firmware (e.g. rake fpga:v2:accept, rake fpga:v2:accept[string], rake fpga:v2:accept[gc+hash,64] for stress N 64, rake fpga:v2:accept[,0,small] for the small heap). With Spinel the whole run on the normal heap includes accept_heavy"
    task :accept, [:names, :gc_stress, :heap] => ["fpga:picoruby", "fpga:v2:accept_picoruby"] do |_, args|
      require_relative "../tools/fpga/v2/accept"
      acc = FpgaV2::Accept
      errors = acc.check_scope
      raise "scope.tsv is wrong:\n  #{errors.join("\n  ")}" unless errors.empty?
      names = args[:names].to_s.empty? ? acc.names : args[:names].split(/[ +]/)
      stress, inc = FpgaV2::Build.stress_arg(args[:gc_stress] || 0)
      heap = args[:heap] == "small" ? FpgaV2::Image::SMALL_HEAP : nil
      # 命令の数の上限。像の gem の mrblib (S7-2〜S7-5) で GC の 1 周が長くなり、hash は 4.2 億命令 (S7-5) かかる
      max = stress.zero? ? 600_000_000 : 40_000_000_000
      t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      boot = FpgaV2::Build.booted(helpers: true, gc_stress: stress, heap_size: heap, gc_stress_incremental: inc) # 起動は親で 1 回
      puts format("v2 accept: booted once, %d insns in %.1f s", boot.steps, Process.clock_gettime(Process::CLOCK_MONOTONIC) - t)
      # 長い assert (D116) は、native で走れる時だけ同じ列で回す (CRuby では 2 時間半かかるので accept_heavy に分けたまま)
      heavy = args[:names].to_s.empty? && stress.zero? && heap.nil? && FpgaV2::Ref::Native.spinel? ? acc.heavy : []
      results = FpgaParallel.map(heavy + names, timing: "accept") do |n|
        next acc.check_heavy(n, picoruby: acc::PICORUBY) if n.is_a?(Hash)

        acc.check(n, picoruby: acc::PICORUBY, gc_stress: stress, heap_size: heap, max_steps: max, gc_stress_incremental: inc)
      end
      heavy_results = results.shift(heavy.size)
      dir = File.join(FPGA_BUILD_DIR, "v2accept" + (stress.zero? ? "" : "_stress#{inc ? 'inc' : stress}") + (heap ? "_small" : ""))
      FileUtils.mkdir_p dir
      rows = results.map do |r|
        File.binwrite(File.join(dir, "#{r.file}.host.txt"), r.host_out)
        File.binwrite(File.join(dir, "#{r.file}.ref.txt"), r.ref_out + (r.ref_error ? "\n[ref stopped: #{r.ref_error}]\n" : ""))
        st = r.ref_stats
        [r.file, r.rows.size, r.in_scope.size, r.same, format("%.1f", st[:sec]), st[:insn], st[:trap], st[:heap], r.ref_error.to_s]
      end
      head = %w[file asserts in_scope same sec insn trap heap ref_stopped]
      File.write(File.join(dir, "summary.tsv"), ([head] + rows).map { |x| x.join("\t") }.join("\n") + "\n")
      rows.each { |x| puts format("%-16s %4d asserts %4d in scope %4d same  %6ss %10d insns %6d traps %9d heap  %s", *x[0..7], x[8][0, 60]) }
      in_scope = results.sum { |r| r.in_scope.size }
      same = results.sum(&:same)
      sec = results.sum { |r| r.ref_stats[:sec] }
      insn = results.sum { |r| r.ref_stats[:own] }
      puts "v2 accept: #{results.size} file(s), #{in_scope} assert(s) in scope, #{same} same as host " \
           "(ref #{insn} insns after the boot in #{format('%.1f', sec)} s, #{sec.positive? ? (insn / sec).round : 0} insns/s). details in #{fpga_rel(dir)}"
      unless stress.zero? && heap.nil?
        results.each { |r| puts format("  %-16s gc %6d  E %8d", r.file, r.ref_stats[:gc].to_i, r.ref_stats[:stress_alloc].to_i) }
        low = stress.zero? ? [] : results.reject { |r| FpgaV2::Build.stress_gc_ok?(r.ref_stats, stress) }.map(&:file)
        raise "stress did not run enough GCs (plan S6 section 9.2): #{low.join(', ')}" unless low.empty?
      end
      next unless stress.zero?

      # 合否 (docs/fpga-v2-accept-method.md): 範囲内の assert はどれも host と同じ。外せる範囲外の行は知らせる
      v = acc.verdict(results, tags: heap ? acc.scope_small : [])
      list = heap ? fpga_rel(acc::SCOPE_SMALL) : fpga_rel(acc::SCOPE)
      v[:fixed].each { |f, k| puts "  passes now, take it out of #{list}: #{f}\t#{k}" }
      if args[:names].to_s.empty?
        v[:stale].each { |f, k| puts "  no such assert, take it out of #{list}: #{f}\t#{k}" }
        raise "#{list} names assert(s) that are gone" unless v[:stale].empty?
      end
      heavy_bad = v2_heavy_report(heavy, heavy_results)
      v[:differ].each { |f, k, h, r| puts "  differs: #{f}\t#{k}\thost #{h}\tref #{r}" }
      raise "#{heavy_bad} heavy assert(s) differ from host" if v[:differ].empty? && heavy_bad.positive?
      next if v[:differ].empty?

      raise "#{v[:differ].size} assert(s) in scope differ from host#{heap ? " on the small heap (not in #{list})" : ''}"
    end

    # D116 の assert の結果を印字し、host と違う数を返す
    def v2_heavy_report(rows, results)
      return 0 if rows.empty?

      bad = rows.zip(results).count do |row, r|
        puts format("%-16s %-70s host %-6s ref %-6s %8.1fs %11d insns after the boot  %s", row[:file], row[:name][0, 70],
                    r.rows[0]&.host, r.rows[0]&.ref, r.ref_stats[:sec], r.ref_stats[:own], r.ref_error.to_s[0, 80])
        r.rows.size != 1 || !r.differ.empty?
      end
      puts "v2 accept_heavy: #{rows.size} assert(s), #{rows.size - bad} same as host"
      bad
    end

    desc "Acceptance of the asserts too long for one file of fpga:v2:accept (D116 in scope.tsv), one job each (minutes with Spinel, where fpga:v2:accept includes it; hours on CRuby)"
    task accept_heavy: ["fpga:picoruby", "fpga:v2:accept_picoruby"] do
      require_relative "../tools/fpga/v2/accept"
      acc = FpgaV2::Accept
      FpgaV2::Build.booted(helpers: true) # 起動は親で 1 回
      rows = acc.heavy
      results = FpgaParallel.map(rows, timing: "accept_heavy") { |r| acc.check_heavy(r, picoruby: acc::PICORUBY) }
      bad = v2_heavy_report(rows, results)
      raise "#{bad} heavy assert(s) differ from host" if bad.positive?
    end

    desc "Acceptance: board gem tests (picotest) per test method on host PicoRuby vs the v2 reference + firmware (e.g. rake fpga:v2:gem_accept, rake fpga:v2:gem_accept[picoruby-json])"
    task :gem_accept, [:names] => "fpga:picoruby" do |_, args|
      require_relative "../tools/fpga/v2/gem_accept"
      ga = FpgaV2::GemAccept
      errors = ga.check_scope
      raise "gem_scope.tsv is wrong:\n  #{errors.join("\n  ")}" unless errors.empty?
      gems = args[:names].to_s.empty? ? ga::GEMS : args[:names].split(/[ +]/)
      FpgaV2::Build.booted # 起動は親で 1 回
      results = FpgaParallel.map(gems, timing: "gem_accept") { |g| ga.check(g, picoruby: FpgaConverter.default_picoruby) }.flatten
      dir = File.join(FPGA_BUILD_DIR, "v2gem_accept")
      FileUtils.mkdir_p dir
      rows = results.map do |r|
        File.binwrite(File.join(dir, "#{r.klass}.host.txt"), r.host_out)
        File.binwrite(File.join(dir, "#{r.klass}.ref.txt"), r.ref_out + (r.ref_error ? "\n[ref stopped: #{r.ref_error}]\n" : ""))
        [r.gem, r.klass, r.rows.size, r.in_scope.size, r.same, format("%.1f", r.ref_stats[:sec]), r.ref_stats[:insn], r.ref_error.to_s]
      end
      head = %w[gem class tests in_scope same sec insn ref_stopped]
      File.write(File.join(dir, "summary.tsv"), ([head] + rows).map { |x| x.join("\t") }.join("\n") + "\n")
      rows.each { |x| puts format("%-22s %-22s %3d tests %3d in scope %3d same  %6ss %10d insns  %s", *x[0..6], x[7][0, 60]) }
      results.each do |r|
        r.in_scope.reject { |x| x.host == x.ref }.each { |x| puts "  differs: #{x.key}\n    host: #{x.host[0, 200]}\n    ref:  #{x.ref[0, 200]}" }
      end
      in_scope = results.sum { |r| r.in_scope.size }
      same = results.sum(&:same)
      puts "v2 gem accept: #{results.size} test class(es), #{in_scope} test(s) in scope, #{same} same as host. details in #{fpga_rel(dir)}"
      next unless args[:names].to_s.empty?

      # 合否 (docs/fpga-v2-accept-method.md): 範囲内の test はどれも host と同じ (違うものは上に differs で出ている)
      results.each { |r| r.rows.select(&:scope).select { |x| x.host == x.ref }.each { |x| puts "  same as host now, take it out of #{fpga_rel(ga::SCOPE)}: #{r.gem}\t#{x.key}" } }
      raise "#{in_scope - same} test(s) in scope differ from host" if same < in_scope
    end
  end
end

namespace :test do
  desc "Run the FPGA Ruby tools' tests (tools/fpga, no simulator needed)"
  task :fpga do
    # 変換器を走らせるテスト (rom_test、gen_pkg_test) の VM。vendor/picoruby が無ければ (CI の fpga job) そのテストは skip する
    %w[fpga:picoruby fpga:v2:accept_picoruby].each { |t| Rake::Task[t].invoke } if vendor_ready?
    # テストのファイルごとに ruby を並べて回す (FPGA_JOBS)。出力はファイルの名前の順にまとめて出す
    tests = Dir[File.join(HARNESS_ROOT, "tools", "{fpga,picoruby}", "**", "*_test.rb")].sort # v2/ も
    runs = FpgaParallel.threads(tests, timing: "test") do |test_file|
      out, st = Open3.capture2e(RbConfig.ruby, *FpgaParallel.yjit_opts, test_file)
      [test_file, out, st.success?]
    end
    runs.each { |test_file, out, _| puts "#{RbConfig.ruby} #{test_file}", out }
    failed = runs.reject { |_, _, ok| ok }.map { |test_file, _, _| File.basename(test_file) }
    raise "tools/fpga tests failed: #{failed.join(', ')}" unless failed.empty?
  end
end
# Quartus で合成し、書き込み用の .svf を作る (rake fpga:build と fpga:rite:build)
def fpga_quartus_compile(dir)
  rel = fpga_rel(dir)
  puts "project: #{rel}"
  host = ENV["FPGA_QUARTUS_HOST"]
  if fpga_tool?("quartus_sh")
    FileUtils.cd(dir) { sh FpgaQuartus.compile_script }
  elsif host
    remote = ENV["FPGA_QUARTUS_DIR"] || "r2p2-fpga-build"
    sh "rsync", "-a", "--delete", "#{dir}/", "#{host}:#{remote}/"
    sh "ssh", host, "cd #{remote.shellescape} && #{FpgaQuartus.compile_script}"
    sh "rsync", "-a", "#{host}:#{remote}/output_files/", File.join(dir, "output_files/")
  else
    raise "Quartus is not here. Put quartus_sh on PATH, or set FPGA_QUARTUS_HOST=<ssh host> " \
          "(a Linux VM with Quartus Lite; docs/spec.md §10). The project is ready in #{rel}"
  end
  summary = FpgaQuartus.fit_summary(dir)
  puts summary ? summary.join("\n") : "no fit summary in #{rel}/output_files"
  puts "svf: #{FpgaQuartus.svf_path(dir).sub("#{HARNESS_ROOT}/", '')}"
end

# mruby のバイトコードを直接実行する回路 (fpga/rtl/rite_core.sv、反復 R2: Lチカと mrblib の Kernel#loop)
namespace :fpga do
  namespace :rite do
    desc "Write fpga/rite/*.hex (mrblib kernel.rb and the .rb as .mrb, the ROM) and *.pins (host PicoRuby's pin, lcd and psg lines up to 2000 ms) for rite_core_tb"
    task hex: "fpga:picoruby" do
      require_relative "../tools/fpga/rite_rtl"
      File.write(FpgaRiteImage::PKG, FpgaRiteImage.pkg)
      puts "wrote #{fpga_rel(FpgaRiteImage::PKG)}"
      File.write(FpgaMmio::PKG, FpgaMmio.pkg)
      puts "wrote #{fpga_rel(FpgaMmio::PKG)}"
      FpgaRite.programs.each do |rb|
        base = rb.sub(/\.rb\z/, "")
        File.write("#{base}.hex", FpgaRite.rom_hex(rb))
        File.write("#{base}.pins", FpgaRite.host(rb).join("\n") + "\n")
        puts "wrote #{fpga_rel(base)}.{hex,pins}"
      end
    end

    desc "Run fpga/rite/*.rb on rite_core (Verilator) and on host PicoRuby with the board model, and compare the pin, lcd and psg lines up to <ms> (default 2000)"
    task :check, [:ms] => "fpga:picoruby" do |_t, args|
      require_relative "../tools/fpga/rite_rtl"
      ms = (args[:ms] || FpgaRite::UNTIL_MS).to_i
      FpgaRite.sim_bin # 並べる前に親で 1 回 build する
      results = FpgaParallel.map(FpgaRite.programs, timing: "rite_check") { |rb| FpgaRite.check(rb, until_ms: ms) }
      bad = results.reject do |r|
        status = r.sim.error ? "error op=#{r.sim.op} pc=#{r.sim.pc}" : "#{r.sim.events.size} pin/lcd/psg line(s)"
        puts format("%-4s %-12s %s up to %d ms", r.ok? ? "ok" : "DIFF", r.name, status, ms)
        unless r.ok?
          puts "  #{FpgaRite.first_difference(r.host_events, r.sim.events)}"
        end
        puts "  #{r.sim.tables}"
        r.ok?
      end
      raise "differ: #{bad.map(&:name).join(' ')}" unless bad.empty?
    end

    desc "Synthesize rite_core for PERIDOT-Air with Quartus after the Cyclone IV budget check (USER_LED[0] = pin 28, USER_LED[1] = error). e.g. rake fpga:rite:build[fpga/rite/blink.rb]"
    task :build, [:src] => "fpga:picoruby" do |_t, args|
      require_relative "../tools/fpga/rite_rtl"
      src = args[:src] || File.join(FpgaRite::DIR, "blink.rb")
      # PERIDOT-Air は R3 で凍結した板。載せる前だけ、そのコアの割り当て (LE 4,000) を見る
      fpga_synth_gate(["rite_core"], :cycloneiv) if FpgaSynth.available?
      fpga_quartus_compile(FpgaQuartus.write_rite_project(FPGA_BOARD_BUILD, FpgaRite.rom_hex(src, rom_bytes: FpgaRite::PERIDOT_ROM_BYTES)))
    end
  end
end
