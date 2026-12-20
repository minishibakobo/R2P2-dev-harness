# ModRetro Chromatic (Gowin GW5A-25) に rite_core を載せるためのタスク (docs/superpowers/plans/2026-12-16-chromatic-rite.md)。
#
# - 上流 (chromatic_fpga / chromatic_mcu は GPL-3.0) は vendor/ に版を固定して取り、commit しない
# - 合成は Gowin の gw_sh (ホスト、container、ssh 先のどれか。tools/chromatic/gowin.rb)
# - 板に触るもの (detect、flash:sram、backup) はホストで動かす。USB は container に渡せない
# - 書くのは SRAM だけ。外部 flash と ESP32 の書き込みのタスクは作らない (人の承認を得て一度ずつ手で)
require "open3"
require_relative "../tools/chromatic/pins"
require_relative "../tools/chromatic/loader"
require_relative "../tools/chromatic/gowin"
require_relative "../tools/chromatic/container_run"
require_relative "../tools/chromatic/port"
require_relative "../tools/chromatic/esp"
require_relative "../tools/chromatic/invariants"
require_relative "../tools/chromatic/rite"
require_relative "../tools/chromatic/font"
require "digest"
require_relative "../tools/common/device_lock"

CHROMATIC_BUILD = File.join(BUILD_DIR, "chromatic")
CHROMATIC_LOCK = "chromatic".freeze
# rake clean (build/ を消す) で消えない所に、公式の合成の像を sha256 付きで残す (戻す道 2: JTAG で公式の .fs)
CHROMATIC_RECOVERY = File.join(HARNESS_ROOT, "tmp", "chromatic-recovery")
# ESP32 の 4 MB を 115200 baud で読むのは 1 回 6 分ほど。wedge した port の open は返らないので tmo.rb で区切る
CHROMATIC_BACKUP_SECS = Integer(ENV["CHROMATIC_BACKUP_SECS"] || 900)

def chromatic_vendor(repo) = File.join(VENDOR_DIR, repo.name)
def chromatic_rel(path) = path.sub("#{HARNESS_ROOT}/", "")

def chromatic_head(dir)
  return nil unless File.directory?(dir)
  out, _err, st = Open3.capture3("git", "-C", dir, "rev-parse", "HEAD")
  st.success? ? out.strip : nil
end

def chromatic_fetch(repo)
  dir = chromatic_vendor(repo)
  if chromatic_head(dir) == repo.sha
    puts "#{chromatic_rel(dir)} is at #{repo.tag || repo.sha[0, 7]}"
  else
    FileUtils.rm_rf dir
    FileUtils.mkdir_p dir
    sh "git", "-C", dir, "init", "-q"
    sh "git", "-C", dir, "remote", "add", "origin", repo.url
    sh "git", "-C", dir, "fetch", "-q", "--depth", "1", "origin", repo.sha
    sh "git", "-C", dir, "checkout", "-q", "--detach", "FETCH_HEAD"
  end
  head = chromatic_head(dir)
  raise "#{chromatic_rel(dir)} is at #{head}, expected #{repo.sha}" unless head == repo.sha
  repo.submodules.each do |path, sha|
    sh "git", "-C", dir, "submodule", "update", "--init", "--depth", "1", path
    got = chromatic_head(File.join(dir, path))
    raise "#{chromatic_rel(dir)}/#{path} is at #{got}, expected #{sha}" unless got == sha
  end
end

def chromatic_tool?(name)
  ENV["PATH"].to_s.split(File::PATH_SEPARATOR).any? { |d| File.file?(File.join(d, name)) && File.executable?(File.join(d, name)) }
end

def chromatic_require_loader!
  return if chromatic_tool?(ChromaticLoader.loader) || File.executable?(ChromaticLoader.loader)
  raise "openFPGALoader not found. It must be built with GWU2X support (`openFPGALoader --list-cables` shows gwu2x). " \
        "macOS: brew install openfpgaloader / Linux: apt-get install openfpgaloader, or build from source (ask first on the Mac)"
end

def chromatic_capture(*argv)
  out, st = Open3.capture2e(*argv)
  puts out
  [out, st]
end

# 公式の木を build/chromatic/<name>/esp32t に写して gw_sh build.tcl を回し、報告を出す
def chromatic_gowin_build(name, official: false, rite: false)
  src = File.join(chromatic_vendor(ChromaticPins::FPGA), "esp32t")
  raise "#{chromatic_rel(src)} is not there. Run `rake chromatic:setup`" unless File.directory?(src)
  esp32t = ChromaticGowin.copy_tree(src, File.join(CHROMATIC_BUILD, name, "esp32t"))
  ChromaticGowin.drop_text_timing_option!(esp32t)
  yield esp32t if block_given? # overlay を当てる口 (C1 以降)
  bad = ChromaticInvariants.violations(esp32t, official: official, rite: rite)
  raise "#{chromatic_rel(esp32t)} breaks the invariants:\n  #{bad.join("\n  ")}" unless bad.empty?
  gw = ChromaticGowin.gw_sh
  host = ENV["GOWIN_HOST"]
  puts "project: #{chromatic_rel(esp32t)}"
  if gw
    puts "gw_sh: #{gw}#{' (container)' if ChromaticGowin.wrapped?(gw)}"
    lic = ENV["GOWIN_LICENSE"].to_s
    env = lic.empty? ? {} : { "GOWIN_LICENSE" => File.expand_path(lic, HARNESS_ROOT) }
    FileUtils.cd(esp32t) { sh env, gw, "build.tcl" }
  elsif host
    ChromaticGowin.ssh_commands(esp32t, host: host, remote: ENV["GOWIN_REMOTE_DIR"] || "r2p2-chromatic-build",
                                        gw_sh: ENV["GOWIN_REMOTE_SH"] || "gw_sh").each { |c| sh(*c) }
  else
    raise "gw_sh is not here. Set GOWIN_SH=<path>, put tools/chromatic/container on PATH (rake chromatic:image and " \
          "tools/chromatic/container/install.sh first), or set GOWIN_HOST=<ssh host>. The project is ready in #{chromatic_rel(esp32t)}"
  end
  fs = ChromaticGowin.fs_path(esp32t)
  raise "no #{chromatic_rel(fs)} after the build" unless File.file?(fs)
  puts ChromaticGowin.format_report(ChromaticGowin.report(esp32t))
  puts "fs: #{chromatic_rel(fs)}"
  File.write(File.join(CHROMATIC_BUILD, "last"), fs)
  fs
end

def chromatic_keep_recovery(esp32t)
  FileUtils.mkdir_p CHROMATIC_RECOVERY
  [ChromaticGowin.fs_path(esp32t), ChromaticGowin.bin_path(esp32t)].select { |f| File.file?(f) }.each do |f|
    dest = File.join(CHROMATIC_RECOVERY, "#{ChromaticPins::FPGA.tag}-#{File.basename(f)}")
    FileUtils.cp f, dest
    File.write("#{dest}.sha256", "#{Digest::SHA256.file(dest).hexdigest}  #{File.basename(dest)}\n")
    puts "recovery: #{chromatic_rel(dest)} (sha256 #{Digest::SHA256.file(dest).hexdigest[0, 16]}...)"
  end
end

namespace :chromatic do
  desc "Fetch chromatic_fpga #{ChromaticPins::FPGA.tag}, chromatic_mcu #{ChromaticPins::MCU.tag} and mruby-porting-kit into vendor/ at pinned commits"
  task :setup do
    ChromaticPins::REPOS.each { |r| chromatic_fetch(r) }
  end

  desc "Show what Chromatic work needs on this machine (openFPGALoader with gwu2x, gw_sh, container runtime, esptool, simulators)"
  task :doctor do
    rows = []
    loader = chromatic_tool?(ChromaticLoader.loader)
    rows << ["openFPGALoader", loader ? "found" : "missing", true]
    if loader
      out, = Open3.capture2e(*ChromaticLoader.list_cables_argv)
      rows << ["  cable gwu2x", ChromaticLoader.gwu2x?(out) ? "yes" : "NO (build openFPGALoader with ENABLE_GOWIN_GWU2X)", true]
    end
    gw = ChromaticGowin.gw_sh
    rows << ["gw_sh", gw ? "#{gw}#{' (container)' if ChromaticGowin.wrapped?(gw)}" : (ENV["GOWIN_HOST"] ? "ssh #{ENV['GOWIN_HOST']}" : "missing"), false]
    rt = ChromaticContainer.runtime
rows << ["container runtime", chromatic_tool?(rt) ? rt : "#{rt} missing", false]
if RUBY_PLATFORM.include?("linux") && !RUBY_PLATFORM.start_with?("x86_64")
  # Linux arm64 で amd64 の image を回すには binfmt (qemu-user) が要る
  ok = File.exist?("/proc/sys/fs/binfmt_misc/qemu-x86_64")
  rows << ["  binfmt qemu-x86_64", ok ? "yes" : "NO (apt-get install qemu-user-static binfmt-support)", false]
end
if RUBY_PLATFORM.include?("linux")
  # GWU2X (33aa:0120) と CDC (374e) を root 無しで開く udev の rule (chromatic_mcu の README)
  rule = Dir["/etc/udev/rules.d/*"].any? { |f| File.read(f).match?(/33aa|374e/i) rescue false }
  rows << ["  udev rules", rule ? "yes" : "none for 33aa / 374e (see chromatic_mcu README)", false]
end
    lic = ENV["GOWIN_LICENSE"] || ENV["GOWIN_LICENSE_SERVER"]
    rows << ["Gowin license", lic ? lic : "unset (GOWIN_LICENSE=<.lic> or GOWIN_LICENSE_SERVER=<port>@<host>)", false]
    esp = ChromaticEsp.esptool
    rows << ["esptool", esp || "missing (ESPTOOL=)", false]
    %w[verilator iverilog].each { |t| rows << [t, chromatic_tool?(t) ? "found" : "missing", false] }
    ChromaticPins::REPOS.each do |r|
      head = chromatic_head(chromatic_vendor(r))
      rows << ["vendor/#{r.name}", head == r.sha ? (r.tag || r.sha[0, 7]) : (head ? "at #{head[0, 7]}, expected #{r.sha[0, 7]}" : "missing (rake chromatic:setup)"), false]
    end
    rows.each { |name, state, _| puts format("  %-26s %s", name, state) }
    bad = rows.select { |_, state, must| must && state.match?(/missing|NO /) }
    raise "missing: #{bad.map(&:first).join(', ')}" unless bad.empty?
  end

  desc "Build the Gowin container image #{ChromaticContainer::IMAGE} (Apple container on macOS, docker/podman on Linux; CHROMATIC_CONTAINER=)"
  task :image do
    sh(*ChromaticContainer.build_argv(dir: File.join(HARNESS_ROOT, "tools", "chromatic", "container")))
  end

  desc "Show the JTAG chain over the built-in GWU2X and check the GW5A-25 idcode 0x#{ChromaticPins::IDCODE.to_s(16)}"
  task :detect do
    chromatic_require_loader!
    DeviceLock.synchronize(CHROMATIC_LOCK) do
      out, st = chromatic_capture(*ChromaticLoader.detect_argv)
      raise "openFPGALoader --detect failed (exit #{st.exitstatus}). Suspect GWU2X support in openFPGALoader first" unless st.success?
      raise "idcode 0x#{ChromaticPins::IDCODE.to_s(16)} not found (got #{ChromaticLoader.idcodes(out).map { |i| format('0x%x', i) }.join(' ')})" unless ChromaticLoader.detect_ok?(out)
      puts "ok: GW5A-25 (idcode 0x#{ChromaticPins::IDCODE.to_s(16)})"
    end
  end

  namespace :build do
    desc "Synthesize the official chromatic_fpga #{ChromaticPins::FPGA.tag} with gw_sh build.tcl into build/chromatic/official and print the resource report"
    task :official do
      esp32t = File.dirname(File.dirname(File.dirname(chromatic_gowin_build("official", official: true))))
      chromatic_keep_recovery(esp32t)
    end

    # 公式と同じ v18.14 を SRAM に載せると、載ったのか flash のままなのか見分けられない。
    # version の minor だけを小さくした像を載せ、chromatic:fwversion の fpga が 18.<minor> → 電源断と USB 抜きで 18.14 に戻るのを見る
    desc "Synthesize the official design with only its version changed to 18.<minor> (default 13) to tell SRAM from flash by chromatic:fwversion"
    task :marked, [:minor] do |_t, args|
      minor = (args[:minor] || 13).to_i
      raise "minor must be < #{ChromaticInvariants::OFFICIAL_VERSION[1]}" unless minor < ChromaticInvariants::OFFICIAL_VERSION[1]
      chromatic_gowin_build("marked") { |dir| ChromaticInvariants.set_minor!(dir, minor) }
    end

    desc "Synthesize the official design with rite_core running fpga/rite/<src> (default lcd.rb) in place of the Gameboy core " \
         "(buttons A B SEL START UP DOWN LEFT RIGHT MENU -> pins 0..8, pins[28] -> green LED, error -> red, reset -> blue, LCD.put -> 20x9 text on the screen, " \
         "version 18.#{ChromaticRite::MINOR}) into build/chromatic/rite. e.g. rake chromatic:build:rite[fpga/rite/blink.rb]"
    task :rite, [:src] => "fpga:picoruby" do |_t, args|
      require_relative "../tools/fpga/rite_rtl"
      puts ChromaticRite.testbench.lines.grep(/PASS|FAIL/)
      rom = FpgaRite.rom_hex(args[:src] || File.join(FpgaRite::DIR, "lcd.rb"))
      chromatic_gowin_build("rite", rite: true) do |dir|
        ChromaticRite.apply!(dir, rom_hex: rom)
      end
    end
  end

  desc "Regenerate fpga/boards/chromatic/font8x16.hex from the Shinonome 8x16 BDF in vendor/picoruby"
  task :font do
    puts chromatic_rel(ChromaticFont.write_hex)
  end

  desc "Print the resource and Fmax report of a Gowin build (default build/chromatic/official/esp32t)"
  task :report, [:dir] do |_t, args|
    dir = args[:dir] || File.join(CHROMATIC_BUILD, "official", "esp32t")
    puts ChromaticGowin.format_report(ChromaticGowin.report(dir))
  end

  namespace :flash do
    desc "Write a .fs (default: the last chromatic build) into the FPGA's SRAM over GWU2X (lost at power off; never the external flash)"
    task :sram, [:fs] do |_t, args|
      last = File.join(CHROMATIC_BUILD, "last")
      fs = args[:fs] || (File.file?(last) && File.read(last).strip)
      raise "no .fs. Run `rake chromatic:build:marked` first, or pass rake chromatic:flash:sram[<path.fs>]" unless fs && File.file?(fs)
      fs = File.expand_path(fs)
      allowed = [CHROMATIC_BUILD, CHROMATIC_RECOVERY].map { |d| "#{File.expand_path(d)}/" }
      raise "only .fs under build/chromatic/ or tmp/chromatic-recovery/ (got #{fs})" unless allowed.any? { |d| fs.start_with?(d) }
      chromatic_require_loader!
      DeviceLock.synchronize(CHROMATIC_LOCK) { sh(*ChromaticLoader.sram_argv(fs)) }
      puts "SRAM written: #{chromatic_rel(fs)}. To go back: power switch off AND unplug USB (USB keeps the FPGA powered), wait, replug."
    end
  end

  desc "Back up the ESP32 flash (size from flash_id) twice over the FPGA USB CDC and check both reads are equal (default tmp/chromatic-backup/esp32-<time>.bin; reads only)"
  task :backup, [:path] do |_t, args|
    tool = ChromaticEsp.esptool or raise "esptool not found (ESPTOOL=<path>). Ask before installing it on the Mac"
    path = args[:path] || File.join(HARNESS_ROOT, "tmp", "chromatic-backup", "esp32-#{Time.now.strftime('%Y%m%d-%H%M%S')}.bin")
    second = "#{path}.second"
    FileUtils.mkdir_p File.dirname(path)
    tmo = [RbConfig.ruby, File.join(HARNESS_ROOT, "tools", "pico2w", "tmo.rb")]
    size = nil
    DeviceLock.synchronize(CHROMATIC_LOCK) do
      port = ChromaticPort.find
      puts "port: #{port} (opening it pulses RTS: the FPGA maps ~RTS to ESP32_EN, so the ESP32 resets)"
      info, st = chromatic_capture(*tmo, "60", *ChromaticEsp.info_argv(port, tool: tool))
      raise "esptool flash_id failed (exit #{st.exitstatus})" unless st.success?
      size = ChromaticEsp.flash_size(info) or raise "no flash size in the flash_id output"
      File.write("#{path}.info.txt", info)
      [path, second].each do |p|
        sh(*tmo, CHROMATIC_BACKUP_SECS.to_s, *ChromaticEsp.read_flash_argv(port, p, tool: tool, size: size))
        raise "#{p} has #{File.size(p)} bytes, expected #{size}" unless File.size(p) == size
      end
    end
    same = FileUtils.compare_file(path, second)
    FileUtils.rm_f second
    raise "two reads of the ESP32 flash differ; #{chromatic_rel(path)} is not trustworthy" unless same
    puts "backup: #{chromatic_rel(path)} (#{size} bytes, two reads identical; info in #{chromatic_rel(path)}.info.txt)"
    puts "This file is specific to this unit (MAC, NVS). Do not commit or share it. The ESP32 was reset; with no cartridge the screen stays white and the menu does not open."
  end

  desc "Print the firmware versions (mcu, fpga, chromatic) from the ESP32 console's fwversion over the FPGA USB CDC (the ESP32 resets)"
  task :fwversion do
    DeviceLock.synchronize(CHROMATIC_LOCK) do
      sh RbConfig.ruby, File.join(HARNESS_ROOT, "tools", "pico2w", "tmo.rb"), "30",
         RbConfig.ruby, File.join(HARNESS_ROOT, "tools", "chromatic", "fwversion.rb"), ChromaticPort.find
    end
  end
end

namespace :test do
  desc "Run the Chromatic tools' tests (tools/chromatic, no board, no Gowin)"
  task :chromatic do
    tests = Dir[File.join(HARNESS_ROOT, "tools", "chromatic", "*_test.rb")].sort
    sh RbConfig.ruby, "-e", "ARGV.each { |f| require f }", *tests
  end
end
