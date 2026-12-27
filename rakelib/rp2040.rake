# Raspberry Pi Pico 2 W 向けのタスク。
#
# 本 repo の完了条件は実機まで通って green (docs/spec.md §5) なので、
# build 以外はまだ「無い」ことを明示的に言う。黙って通ったふりはしない。
require "open3"

namespace :rp2040 do
  BOARD = "pico2_w".freeze

  desc "Get the pico-sdk submodule (big; only needed for firmware builds)"
  task setup: "^setup" do
    sdk = File.join(PICORUBY_SRC, PicorubyLock::PICO_SDK)
    PinnedCheckout.update_submodules(sdk, PicorubyLock::PICO_SDK_SUBMODULES)
    # 浅く取ると tag が付いてこない。upstream の r2p2:check_pico_sdk は tag で版を見る
    tag = File.read(File.join(PICORUBY_SRC, "mrbgems/picoruby-r2p2/r2p2_config.rb"))[/PICO_SDK_TAG\s*=\s*['"]([^'"]+)/, 1]
    sh "git", "fetch", "-q", "--depth", "1", "origin", "tag", tag, chdir: sdk if `git -C #{sdk.shellescape} tag -l #{tag.shellescape}`.empty?
  end

  desc "Build the R2P2 firmware for Pico 2 W with the harness gems (prod)"
  task build: :setup do
    config = Dir[File.join(HARNESS_ROOT, "build_config", "{rp2040-pico2_w.rb,r2p2_rakelib/*}")].sort
    inputs = BuildInputs.collect(trees: [PICORUBY_SRC], files: config + harness_gem_files, compilers: %w[arm-none-eabi-gcc gcc cmake])
    clean = lambda do
      FileUtils.rm_rf [firmware_build_dir, *%w[mrbc prism r2p2-picoruby-pico2_w].map { |name| File.join(PICORUBY_SRC, "build", name) }]
    end
    inputs.build(File.join(firmware_build_dir, "inputs.json"), -> { Dir[File.join(firmware_build_dir, "*.uf2")] }, clean: clean) do
      # CMake は libmruby.a を依存に数えないので、前の .elf が残っていると link し直さない
      FileUtils.rm_f Dir[File.join(firmware_build_dir, "R2P2-*")]
      vendor_rake({ "CMAKE_BUILD_PARALLEL_LEVEL" => Etc.nprocessors.to_s },
                  "--rakelibdir", File.join(HARNESS_ROOT, "build_config", "r2p2_rakelib"), "r2p2:picoruby:#{BOARD}:prod")
    end
    puts "firmware: #{latest_uf2 or raise 'no .uf2 came out of the build'}"
  end

  desc "Print the .uf2 the last build produced"
  task :firmware do
    uf2 = latest_uf2
    raise "no firmware built yet. Run `rake rp2040:build`." unless uf2
    puts uf2
  end

  desc "Flash the firmware; a running board is dropped into BOOTSEL without the button"
  task :flash do
    with_board("rp2040") do
      uf2 = latest_uf2
      raise "no firmware built yet. Run `rake rp2040:build`." unless uf2
      require_picotool!
      enter_bootsel!
      # picotool は mount を待つ。/Volumes/RP2350 への cp は mount 完了前に走ると
      # Device not configured で落ちる。ボリュームは見えているのに、である。
      sh "picotool load -x #{uf2.shellescape}"
      wait_for_booted_shell! "flashed"
    end
  end

  desc "Compile a local .rb to .mrb (HARNESS_SEND_RB=1: send source) and copy it over PicoModem (/home/app.mrb autostarts at boot)"
  task :upload, [:src, :dst] do |_t, args|
    src = args[:src] or raise "usage: rake rp2040:upload[<local .rb>,</home/name.rb>]"
    payload = prepare_payload(src, args[:dst])
    with_board("rp2040") do
      require_shell!
      bounded_device_tool!(60, "pmput.rb", payload.local, payload.remote) or raise_wedged!("upload")
    end
  end

  desc "Run an app on the board and capture its log"
  task :run, [:app, :seconds] do |_t, args|
    app = args[:app] or raise "usage: rake rp2040:run[<local .rb>,<seconds>]"
    seconds = (args[:seconds] || "20").to_i
    payload = prepare_payload(app, nil)
    with_board("rp2040") do
      require_shell!
      bounded_device_tool!(60, "pmput.rb", payload.local, payload.remote) or raise_wedged!("run (upload step)")
      bounded_device_tool!(seconds + 30, "runapp.rb", payload.remote, seconds.to_s) or raise_wedged!("run")
    end
  end

  desc "Reboot the board and wait for the shell"
  task :reboot do
    with_board("rp2040") do
      # R2P2 shell は入力を Ruby として評価しないので、プロンプトに Machine.reboot と
      # 打っても何も起きない。script を置いて実行する。
      require_shell!
      bounded_device_tool!(60, "pmput.rb", File.join(HARNESS_ROOT, "tools", "pico2w", "reboot_app.rb"), "/home/reboot.rb") or
        raise_wedged!("reboot (upload step)")
      # 効いた時は実行中に CDC が落ちて rsh.rb が ENXIO で失敗する。それが reboot した印。
      _, output = bounded_device_tool 40, "rsh.rb", "/home/reboot.rb", "4"
      raise "the shell ran /home/reboot.rb but the board did not drop off USB" unless output.match?(/ENXIO|Device not configured/)
      wait_for_booted_shell! "rebooted"
    end
  end

  desc "build -> flash -> run -> judge (not implemented yet)"
  task :verify do
    raise <<~MSG
      rake rp2040:verify is not implemented yet.

      build / flash / run は揃ったが、**判定が無い**。CDC-MIDI なら
      「3本目の CDC で送った event を受け取れたか」
      「teardown のあとに stuck note が残っていないか」を Mac 側で見る必要がある
      (docs/spec.md §5)。その相手役はまだ書いていない。

      判定が無いまま verify が通ると、完了の線引きが消える。だから落とす。
    MSG
  end
end

# 動作中の board を BOOTSEL へ落とす。Machine.reboot(bootloader: true) を board 上の script から呼ぶ。
# picotool reboot -f -u は使えない: R2P2 は VID 0x16c0 で reset interface も無く、
# picotool は動作中の board を列挙すらしない。BOOTSEL 中は ROM なので見える。
#
# BOOTSEL に来なかった時、原因で頼む操作が違うので、shell が生きているかで分ける。
#   - shell が答える → board の firmware に bootloader へ落ちる口が無い (PicoRuby 2026-12-24 より前)。人が BOOTSEL で挿し直す
#   - 何も返らない → wedge。まず USB の抜き差し
def enter_bootsel!
  # 中断した run は board を BOOTSEL に置き去りにする。その時 shell は居ない。
  return if bootsel?

  if r2p2_ports.empty?
    ask_for_bootsel "No R2P2 board on USB and picotool sees no BOOTSEL device."
    return
  end

  # /home/app.rb が動いていると usbboot.rb を打てないので、先に止める。
  ensure_shell
  # wedge した board への serial open は macOS で返らないので、壁時計で切る。
  uploaded, = bounded_device_tool 60, "pmput.rb", File.join(HARNESS_ROOT, "tools", "pico2w", "usbboot_app.rb"), "/home/usbboot.rb"
  # 効いた時は実行中に CDC が落ちるので失敗扱いで返ってくる。正常。
  bounded_device_tool 40, "rsh.rb", "/home/usbboot.rb", "5" if uploaded
  return if wait_until(30) { bootsel? }

  if shell_answers?
    ask_for_bootsel "The shell answers, but the board did not go to BOOTSEL. Its firmware may be older than Machine.reboot(bootloader: true)."
    return
  end

  raise <<~MSG
    The board did not reach BOOTSEL and the shell does not answer (wedged).
    #{uploaded ? 'usbboot.rb was copied and run.' : 'Copying usbboot.rb over PicoModem failed.'}

    Unplug and replug USB, then re-run.
  MSG
end

def ask_for_bootsel(reason)
  puts <<~ASK
    #{reason}
    Put the board into BOOTSEL: unplug USB, hold BOOTSEL, plug in, release.
  ASK
  wait_until(300) { bootsel? } or raise "the board never reached BOOTSEL"
end

# /home/app.rb は起動時に自動実行され、動いている間 shell は黙っている。
# Ctrl-C で app を止めて "$>" を出す。止めた app は USB の挿し直しか reboot でまた起動する。
def ensure_shell
  return true if shell_answers?
  return false if r2p2_ports.empty?
  bounded_device_tool 10, "interrupt.rb"
  wait_until(10) { shell_answers? }
end

def require_shell!
  ensure_shell or raise <<~MSG
    The R2P2 shell does not answer, even after Ctrl-C.
    If the board is enumerated but silent it is wedged: unplug and replug USB, then re-run.
  MSG
end

# boot 直後は shell が上がるまで数秒かかる。/home/app.rb が自動起動していると
# shell は出ない。tools/pico2w/boot_state.rb が再列挙直後の出力を読んで
# shell/app/hung を判定するので、app が居るせいで $> が絶対に返らない
# ケースでも 20 秒を盲目に待たない (issue #16)。判定できなかった (unknown:
# 読み逃した等) ときだけ、以前どおりの盲目 wait + Ctrl-C に落ちる。
def wait_for_booted_shell!(what)
  case boot_state
  when "shell"
    puts "#{what}; shell is up"
  when "app"
    puts "#{what}; an app is running (left it running)"
  when "hung"
    raise <<~MSG
      #{what}, but the board is stuck loading /etc/init.d/r2p2 (normal boot
      reaches shell or an app within a few seconds -- see docs/spec.md §6's
      compiler heap section for one known cause).
      If it stays stuck, unplug and replug USB, then re-run.
    MSG
  else
    return if wait_until(20) { shell_answers? }
    return puts("#{what}; the shell answered only after Ctrl-C, so an autostarted app was stopped") if ensure_shell
    raise "#{what}, but the R2P2 shell never answered, even after Ctrl-C"
  end
end

def boot_state
  `#{RbConfig.ruby.shellescape} #{File.join(HARNESS_ROOT, 'tools', 'pico2w', 'boot_state.rb').shellescape} 2>&1`.strip
end

def bootsel?
  system("picotool info > /dev/null 2>&1")
end

# 小さい方が CDC0 = R2P2 shell。/dev/cu.usbmodem* の glob で選ばない
# (ESP32 が先に並び、開くだけでそちらがリセットされる)。
def r2p2_ports
  `ioreg -w 0 -r -n "R2P2" -l 2>/dev/null`.scan(/"IOCalloutDevice" = "([^"]+)"/).flatten.sort
end

def shell_answers?
  system("#{RbConfig.ruby.shellescape} #{File.join(HARNESS_ROOT, 'tools', 'pico2w', 'shell_ok.rb').shellescape} > /dev/null 2>&1")
end

def wait_until(seconds)
  deadline = Time.now + seconds
  until Time.now > deadline
    return true if yield
    sleep 1
  end
  false
end

# device_tool を tmo.rb 越しに回す。失敗しても raise せず [成否, 出力] を返す。
def bounded_device_tool(seconds, name, *args)
  tools = File.join(HARNESS_ROOT, "tools", "pico2w")
  command = [RbConfig.ruby, File.join(tools, "tmo.rb"), seconds.to_s,
             RbConfig.ruby, File.join(tools, name), *args.map(&:to_s)]
  puts command.shelljoin
  output, status = Open3.capture2e(*command)
  puts output
  [status.success?, output]
end

# bounded_device_tool と同じ壁時計の上限を tmo.rb 越しに掛けるが、出力を
# 溜め込まず子の stdout/stderr をそのまま継承する。upload / run はログを
# その場で見たい (run は特に、実行中のアプリのログをそのまま流す)。
# 出力を検査したい呼び出しは bounded_device_tool (Open3 版) を使うこと。
def bounded_device_tool!(seconds, name, *args)
  tools = File.join(HARNESS_ROOT, "tools", "pico2w")
  command = [RbConfig.ruby, File.join(tools, "tmo.rb"), seconds.to_s,
             RbConfig.ruby, File.join(tools, name), *args.map(&:to_s)]
  puts command.shelljoin
  system(*command)
end

# wedge した board への blocking な serial open は macOS で返らず、SIGTERM も
# 効かない (docs/spec.md §6)。bounded_device_tool! が壁時計で切ったあとの
# 診断メッセージを、enter_bootsel! と同じ言い方で揃える。
def raise_wedged!(step)
  raise <<~MSG
    rp2040:#{step} timed out or failed.
    shell_ok.rb says: #{shell_answers? ? 'the shell answers' : 'the shell does not answer (wedged)'}

    If it is wedged, unplug and replug USB, then re-run.
  MSG
end

def require_picotool!
  return if system("which picotool > /dev/null 2>&1")
  raise <<~MSG
    picotool is not on PATH.

    The firmware exposes no mass storage, so picotool is the only way to flash.
    `cp` to /Volumes/RP2350 is not a substitute.
  MSG
end

def firmware_build_dir
  File.join(PICORUBY_SRC, "build", "r2p2", "picoruby", "pico2_w", "prod")
end

def latest_uf2
  Dir[File.join(firmware_build_dir, "*.uf2")].max_by { |f| File.mtime(f) }
end
