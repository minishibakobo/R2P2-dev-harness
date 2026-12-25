# mruby のバイトコードを直接実行する回路 (fpga/rtl/rite_core.sv、反復 R3) の道具 (rake fpga:rite:*)。
#
# - rom_hex: 起動の像 (rite_image.rb) の後に、mrblib (MRBLIB、そのまま) と .rb を host の mrbc で .mrb にして並べ、ROM の
#   $readmemh (1 行 1 バイト、ROM_BYTES まで 00 で埋める) にする。回路は mrb_open と同じく mrblib を先に実行してから .rb を実行する
# - sim: Verilator で fpga/tb/rite_core_tb.sv を走らせ、`pin <ms> <pin> <水準>`、`lcd <ms> <x> <y> <c>`、`psg <ms> <init|reg|mute> <a> <v>` の行を出た順に並べた列と、終わり方を得る
# - host: 板のモデル入りの host の picoruby (firmware-patches/posix-board-{clock,gpio,psg}.patch) で同じ .rb を走らせ、同じ形の列を得る
# - check: 2 つの列を比べる
require "fileutils"
require "open3"
require "tmpdir"
require_relative "v2/build"
require_relative "rite_image"
require_relative "mmio"

module FpgaRite
  ROOT = FpgaV2::Build::ROOT
  DIR = File.join(ROOT, "fpga", "rite")
  BUILD = File.join(ROOT, "build", "fpga", "rite")
  ROM_BYTES = 16384
  PERIDOT_ROM_BYTES = 8192
  # 起動の像の後に置く mrblib: mruby の kernel.rb (Kernel#loop)、picoruby-gpio の gpio.rb (GPIO#initialize ほか)、
  # picoruby-psg の driver.rb (PSG::Driver#initialize ほか)
  MRBLIB = ["vendor/picoruby/mrbgems/picoruby-mruby/lib/mruby/mrblib/kernel.rb",
            "vendor/picoruby/mrbgems/picoruby-gpio/mrblib/gpio.rb",
            "vendor/picoruby/mrbgems/picoruby-psg/mrblib/driver.rb"].map { |f| File.join(ROOT, f) }.freeze
  UNTIL_MS = 2000
  EVENT_LINE = /\A(?:pin \d+ \d+ [01]|lcd \d+ \d+ \d+ \d+|psg \d+ (?:init|reg|mute) \d+ \d+)\z/
  STIM_LINE = /\A(\d+) (\d+) ([01])\z/
  END_LINE = /\Aend halted=(\d) error=(\d) op=(\d+) pc=(\d+)\z/
  RTL = %w[fpga/rtl/rite_image_pkg.sv fpga/rtl/rite_mmio_pkg.sv fpga/rtl/rite_int_pkg.sv fpga/rtl/rite_int.sv fpga/rtl/rite_core.sv fpga/rtl/rite_mmio.sv fpga/rtl/rite_rom.sv fpga/rtl/rite_ram.sv].freeze
  TB = "fpga/tb/rite_core_tb.sv".freeze

  Sim = Struct.new(:events, :tables, :halted, :error, :op, :pc, keyword_init: true)
  Result = Struct.new(:name, :host_events, :sim, keyword_init: true) do
    def ok? = !sim.error && host_events == sim.events
  end

  module_function

  def programs = Dir[File.join(DIR, "*.rb")].sort

  def mrb(rb)
    Dir.mktmpdir do |dir|
      out = File.join(dir, "a.mrb")
      o, st = Open3.capture2e(FpgaV2::Build.mrbc, "-o", out, rb)
      raise "mrbc failed: #{o}" unless st.success?
      File.binread(out)
    end
  end

  def rom_hex(rb, rom_bytes: ROM_BYTES)
    bytes = FpgaRiteImage.image + (MRBLIB + [rb]).flat_map { |f| mrb(f).bytes }
    # 最後の .mrb の後に 0 のバイトが要る (回路はそこで止まる)
    raise "#{rb}: the .mrb files are #{bytes.size} bytes, the ROM holds #{rom_bytes - 1}" if bytes.size >= rom_bytes
    (bytes + [0] * (rom_bytes - bytes.size)).map { |b| format("%02x", b) }.join("\n") + "\n"
  end

  def event_lines(text) = text.lines(chomp: true).grep(EVENT_LINE)

  def stim_path(rb)
    path = rb.sub(/\.rb\z/, ".stim")
    return nil unless File.file?(path)
    rows = File.readlines(path, chomp: true).each_with_index.map do |l, i|
      m = l.match(STIM_LINE) or raise "#{path}:#{i + 1}: expected `<ms> <pin> <0|1>`, got #{l.inspect}"
      m.captures.map(&:to_i).tap { |ms, pin, _| raise "#{path}:#{i + 1}: pin #{pin} is not below 32" unless pin < 32 }
    end
    raise "#{path}: lines are not in ms order" unless rows.map(&:first).each_cons(2).all? { |a, b| a <= b }
    raise "#{path}: more than 256 lines" if rows.size > 256
    path
  end

  # Verilator で rite_core_tb を実行ファイルにする (Icarus より速い。1 ms が 33,554 cycle なので 2000 ms は 6,700 万 cycle)
  def sim_bin
    dir = File.join(BUILD, "verilator")
    out = File.join(dir, "rite_core_tb")
    srcs = (RTL + [TB]).map { |f| File.join(ROOT, f) }
    unless File.file?(out) && srcs.all? { |s| File.mtime(s) <= File.mtime(out) }
      FileUtils.rm_rf dir
      FileUtils.mkdir_p BUILD # まっさらな build/ でも (verilator は親の directory を作らない)
      o, st = Open3.capture2e("verilator", "--binary", "--timing", "-Wall", "-j", "0", "--Mdir", dir,
                              "--top-module", "rite_core_tb", "-o", "rite_core_tb", *srcs)
      raise "verilator failed:\n#{o}" unless st.success?
    end
    out
  end

  def sim(hex_path, until_ms: UNTIL_MS, stim: nil)
    args = ["+ROM=#{hex_path}", "+UNTIL_MS=#{until_ms}", "+EXPECT=none"] + (stim ? ["+STIM=#{stim}"] : [])
    o, st = Open3.capture2e(sim_bin, *args, chdir: ROOT)
    raise "simulation failed:\n#{o}" unless st.success?
    e = o.lines(chomp: true).filter_map { |l| l.match(END_LINE) }.last or raise "no end line:\n#{o}"
    Sim.new(events: event_lines(o), tables: o[/^tables (.*)$/, 1], halted: e[1] == "1", error: e[2] == "1", op: e[3].to_i, pc: e[4].to_i)
  end

  def host(rb, until_ms: UNTIL_MS, picoruby: FpgaConverter.default_picoruby, stim: stim_path(rb))
    env = { "FPGA_BOARD_UNTIL_MS" => until_ms.to_s, "FPGA_BOARD_STIM" => stim }
    _out, err, = Open3.capture3(env, picoruby, rb)
    event_lines(err)
  end

  def check(rb, until_ms: UNTIL_MS)
    FileUtils.mkdir_p BUILD
    hex = File.join(BUILD, "#{File.basename(rb, '.rb')}.hex")
    File.write(hex, rom_hex(rb))
    Result.new(name: File.basename(rb, ".rb"), host_events: host(rb, until_ms: until_ms),
               sim: sim(hex, until_ms: until_ms, stim: stim_path(rb)))
  end

  def first_difference(host, rtl)
    i = host.zip(rtl).index { |h, r| h != r } || [host.size, rtl.size].min
    "line #{i + 1}: host #{host[i].inspect}, rtl #{rtl[i].inspect} (host #{host.size} lines, rtl #{rtl.size} lines)"
  end
end
