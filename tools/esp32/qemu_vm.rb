#!/usr/bin/env ruby
# ESP32-S3 の PicoRuby を QEMU で動かす VM。picoruby command と同じ形で使う。
#   tools/esp32/qemu_vm SCRIPT [ARGS]
# RUBYLIB の directory と PICO_PICOTEST は板の同じ path に写し、PICO_* と RUBY は板の ENV に入れる。
# 終了コードは script の exit。例外は 1、時間切れは 124 (QEMU_VM_TIMEOUT 秒、既定 120)。
Encoding.default_external = Encoding::UTF_8
require "etc"
require "fileutils"
require "open3"
require "securerandom"
require "tmpdir"
require_relative "qemu_board"

def capture!(*argv)
  out, status = Open3.capture2e(*argv)
  raise QemuBoard::Error, "#{argv.grep(String).first(3).join(' ')}: #{out}" unless status.success?
end

# 板の compiler は heap を食うので bytecode にして、名前は .rb のまま置く (板の load と require は中身で見分ける)
def put(path, root, name = path)
  dest = File.join(root, name)
  FileUtils.mkdir_p(File.dirname(dest))
  return if path.end_with?(".rb") && Open3.capture2e(QemuBoard::MRBC, "-g", "-o", dest, path).last.success?

  FileUtils.cp(path, dest) # 構文の誤りも、板で load した時に出る
end

def flash(work, script, args, mark)
  root = File.join(work, "root")
  QemuBoard.files(script, ENV).each { |path| put(path, root) }
  app = File.join(work, "app.rb")
  File.write(app, QemuBoard.boot(script, args, ENV.to_h, mark: mark))
  put(app, root, "home/app.rb")
  storage = File.join(work, "storage.bin")
  capture!(QemuBoard::LITTLEFS, "python3", "-m", "littlefs", "create", root, storage, "--fs-size=#{Esp32Pins::STORAGE_SIZE}", "--name-max=64", "--block-size=4096")
  image = File.join(work, "flash.bin")
  FileUtils.cp(File.join(QemuBoard::RUNTIME, "flash.bin"), image)
  File.binwrite(image, File.binread(storage), Esp32Pins::STORAGE_OFFSET)
  FileUtils.cp(File.join(QemuBoard::RUNTIME, "efuse.bin"), work)
end

# QEMU は板の2コアで host の2コアを使う。それ以上に重ねると、4コアに4台で1台の時の7倍かかったので、順番を待つ
def slot
  files = Array.new([Etc.nprocessors / 2, 1].max) { |i| File.open(File.join(QemuBoard::RUNTIME, "slot#{i}"), "w") }
  sleep 0.1 until files.any? { |file| file.flock(File::LOCK_EX | File::LOCK_NB) }
  yield
ensure
  files&.each(&:close)
end

def boot(work, console, timeout)
  deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
  argv = [QemuBoard::QEMU, "-M", "esp32s3", "-m", "8M",
          "-drive", "file=#{work}/flash.bin,if=mtd,format=raw",
          "-drive", "file=#{work}/efuse.bin,if=none,format=raw,id=efuse",
          "-global", "driver=nvram.esp32s3.efuse,property=drive,value=efuse",
          "-global", "driver=timer.esp32s3.timg,property=wdt_disable,value=true",
          "-global", "driver=ssi_psram,property=is_octal,value=true",
          "-nographic", "-monitor", "none", "-serial", "stdio"]
  # stdin が閉じていると、QEMU は UART の出力も捨てる
  uart = IO.popen(argv, "r+b", err: "#{work}/qemu.log")
  until console.status
    left = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
    if left <= 0
      warn "qemu_vm: 時間切れ。板の最後の出力:\n#{console.tail}"
      return 124
    end
    next unless uart.wait_readable([left, 1].min)

    console.feed(uart.readpartial(65_536))
    if (message = console.crash)
      warn "qemu_vm: 板が落ちました: #{message}"
      return 1
    end
  end
  console.status
rescue EOFError
  warn "qemu_vm: QEMU が終わりました\n#{File.read("#{work}/qemu.log")}#{console.tail}"
  1
ensure
  if uart
    Process.kill(:KILL, uart.pid) rescue Errno::ESRCH
    uart.close
  end
end

script, *args = ARGV
abort "usage: qemu_vm SCRIPT [ARGS]" if script.nil?
script = File.expand_path(script)
abort "qemu_vm: #{script} がありません" unless File.file?(script)
%w[INT TERM].each { |name| trap(name) { exit 128 + Signal.list[name] } }

$stdout.sync = true
timeout = Float(ENV["QEMU_VM_TIMEOUT"] || 120)
mark = "\u0001#{SecureRandom.hex(8)} "
begin
  QemuBoard.require_ready!
  mismatch = QemuBoard.mismatch(ENV, File.read(QemuBoard::REVISION))
  raise QemuBoard::Error, mismatch if mismatch
  status = Dir.mktmpdir("qemu-vm") do |work|
    flash(work, script, args, mark)
    slot { boot(work, QemuBoard::Console.new(mark, out: $stdout, err: $stderr), timeout) }
  end
rescue QemuBoard::Error => e
  abort "qemu_vm: #{e.message}"
end
exit status
