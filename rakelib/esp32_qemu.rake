# ESP32-S3 の PicoRuby を、Linux (Claude Code Web) の QEMU で動かす (docs/spec.md §9)。
# Mac の build / qemu_check は、これまでどおり Apple Container の esp32:* を使う。
require "digest"
require "json"
require "open3"
require_relative "../tools/esp32/qemu_board"
require_relative "../tools/esp32/qemu_build"

QEMU_PREBUILT = File.join(HARNESS_ROOT, "tools", "esp32", "qemu_prebuilt.json")

namespace :esp32 do
  namespace :qemu do
    desc "Get what tools/esp32/qemu_vm runs (Linux x86_64): the prebuilt firmware of this version, or build it when there is none"
    task :setup do
      Rake::Task["esp32:qemu:fetch"].invoke
      next if QemuBoard.ready?

      qemu_build
      qemu_install
    end

    desc "Only download the prebuilt firmware of this version (seconds; for the cloud setup script). Does nothing when there is none"
    task :fetch do
      raise "esp32:qemu is for Linux x86_64; on the Mac use rake \"container:rake[esp32:build]\"" unless RUBY_PLATFORM == "x86_64-linux"
      next puts("#{QemuBoard::RUNTIME} is ready.") if QemuBoard.ready?

      qemu_apt
      FileUtils.mkdir_p QemuBoard::RUNTIME
      prebuilt = JSON.parse(File.read(QEMU_PREBUILT))
      next puts("no prebuilt firmware for #{QemuBoard::INPUTS[0, 16]}") unless prebuilt["inputs"] == QemuBoard::INPUTS

      qemu_unpack(prebuilt["url"], prebuilt["sha256"], QemuBoard::RUNTIME)
      qemu_install
    end

    desc "Pack the firmware built here for a release (.github/workflows/esp32-qemu.yml)"
    task :pack, [:dir] do |_t, args|
      name = "esp32-qemu-#{QemuBoard::INPUTS[0, 16]}.tar.xz"
      sh "tar", "-cJf", File.join(args[:dir], name), "-C", QemuBoard::RUNTIME, *%w[flash.bin efuse.bin mrbc json picoruby-revision]
      puts JSON.pretty_generate("inputs" => QemuBoard::INPUTS, "sha256" => Digest::SHA256.file(File.join(args[:dir], name)).hexdigest)
    end

    desc "Run small scripts on the ESP32-S3 QEMU through tools/esp32/qemu_vm: output, exit status, exception, require"
    task :check do
      dir = File.join(HARNESS_ROOT, "tmp", "work", "esp32-qemu-check")
      FileUtils.rm_rf dir
      FileUtils.mkdir_p File.join(dir, "lib")
      File.write(File.join(dir, "lib", "greeting.rb"), "GREETING = 'required'\n")
      cases = {
        "hello" => ["puts \"hello from \#{RUBY_ENGINE}\"\nprint ARGV.inspect", 0, "hello from mruby\n[\"a b\"]", ""],
        "exit" => ["puts 1\nexit 3\nputs 2", 3, "1\n", ""],
        "raise" => ["puts 1\nraise 'boom'", 1, "1\n", "boom (RuntimeError)"],
        "require" => ["require 'greeting'\nputs GREETING", 0, "required\n", ""]
      }
      vm = File.join(HARNESS_ROOT, "tools", "esp32", "qemu_vm")
      failed = cases.map do |name, (source, status, out, err)|
        Thread.new do
          File.write(File.join(dir, "#{name}.rb"), source)
          got_out, got_err, got = Open3.capture3({ "RUBYLIB" => File.join(dir, "lib") }, vm, File.join(dir, "#{name}.rb"), "a b")
          ok = got.exitstatus == status && got_out == out && (err.empty? ? got_err.empty? : got_err.include?(err))
          puts "[esp32:qemu:check] #{ok ? 'PASS' : 'FAIL'}: #{name}#{" (exit #{got.exitstatus}) #{got_out.inspect} #{got_err}" unless ok}"
          name unless ok
        end
      end.map(&:value).compact
      raise "failed on QEMU: #{failed.join(', ')}" unless failed.empty?
    end
  end
end

# firmware 以外に実行に要る物: QEMU と、板の filesystem を作る littlefs-python
def qemu_install
  qemu_unpack(QemuPins::QEMU_URL, QemuPins::QEMU_SHA256, QemuBoard::RUNTIME)
  sh "python3", "-m", "pip", "install", "-q", "--disable-pip-version-check", "--root-user-action=ignore", "--upgrade", "--target", QemuBoard::LITTLEFS["PYTHONPATH"], QemuPins::LITTLEFS_PYTHON
  File.write(File.join(QemuBoard::RUNTIME, "ready"), "")
end

def qemu_unpack(url, sha256, dir)
  archive = File.join(dir, "download.tar.xz")
  sh "curl", "-fsSL", "--retry", "3", "-o", archive, url
  actual = Digest::SHA256.file(archive).hexdigest
  raise "#{url}: sha256 is #{actual}, expected #{sha256}" unless actual == sha256

  sh "tar", "-xJf", archive, "-C", dir
  FileUtils.rm_f archive
end

def qemu_apt
  missing = QemuPins::APT.reject do |name, library|
    library ? `/sbin/ldconfig -p`.include?(library) : system("dpkg", "-s", name, out: File::NULL, err: File::NULL)
  end.keys
  return if missing.empty?

  raise "install them first: sudo apt-get install -y #{missing.join(' ')}" unless Process.uid.zero?

  sh "apt-get", "update", "-qq"
  sh({ "DEBIAN_FRONTEND" => "noninteractive" }, "apt-get", "install", "-y", "-qq", *missing)
end
