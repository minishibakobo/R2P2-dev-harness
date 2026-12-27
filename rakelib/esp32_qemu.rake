# ESP32-S3 の PicoRuby を QEMU で動かす (docs/spec.md §9)。Mac では Linux x86_64 の container の中で同じ物を使う。
# 板の firmware (rake esp32:build) と同じ版で、PSRAM と console の構成だけが違う。
require "digest"
require "etc"
require "open3"
require_relative "../tools/esp32/qemu_board"
require_relative "../tools/esp32/qemu_build"

namespace :esp32 do
  namespace :qemu do
    desc "Get what tools/esp32/qemu_vm runs (Linux x86_64, or an Apple container on the Mac): the firmware in tools/esp32/firmware, or build it when the versions, the patches or qemu_build.rb changed"
    task :setup do
      next qemu_setup_in_container if RUBY_PLATFORM.include?("darwin")
      raise "esp32:qemu is for Linux x86_64 and the Mac" unless RUBY_PLATFORM == "x86_64-linux"
      next puts("#{QemuBoard::RUNTIME} is ready.") if QemuBoard.ready?

      qemu_apt
      FileUtils.mkdir_p QemuBoard::RUNTIME
      qemu_unpack(Esp32Pins::QEMU_URL, Esp32Pins::QEMU_SHA256, QemuBoard::RUNTIME)
      if File.file?(QemuBoard::FIRMWARE)
        sh "tar", "-xJf", QemuBoard::FIRMWARE, "-C", QemuBoard::RUNTIME
      else
        qemu_build
      end
      sh "python3", "-m", "pip", "install", "-q", "--disable-pip-version-check", "--root-user-action=ignore", "--upgrade",
         "--target", QemuBoard::LITTLEFS["PYTHONPATH"], Esp32Pins::LITTLEFS_PYTHON
      File.write(File.join(QemuBoard::RUNTIME, "ready"), "")
    end

    desc "Put the firmware built here into tools/esp32/firmware, to commit it (after changing the versions, the patches or qemu_build.rb)"
    task :pack do
      FileUtils.rm_rf File.dirname(QemuBoard::FIRMWARE)
      FileUtils.mkdir_p File.dirname(QemuBoard::FIRMWARE)
      sh "tar", "-cJf", QemuBoard::FIRMWARE, "-C", QemuBoard::RUNTIME, *%w[flash.bin efuse.bin mrbc json picoruby-revision]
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

def qemu_setup_in_container
  cache = File.dirname(QemuBoard::RUNTIME)
  FileUtils.mkdir_p cache
  sh "container", "build", "--arch", "amd64", "-t", "r2p2-esp32-qemu", File.join(HARNESS_ROOT, "tools", "esp32", "container")
  sh "container", "run", "--rm", "--arch", "amd64", "--rosetta", "-c", Etc.nprocessors.to_s, "-m", "8G", "-e", "HOME=#{Dir.home}",
     "-v", "#{HARNESS_ROOT}:#{HARNESS_ROOT}", "-v", "#{cache}:#{cache}", "-w", HARNESS_ROOT, "r2p2-esp32-qemu", "rake", "esp32:qemu:setup"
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
  missing = Esp32Pins::APT.reject do |name, library|
    library ? `/sbin/ldconfig -p`.include?(library) : system("dpkg", "-s", name, out: File::NULL, err: File::NULL)
  end.keys
  return if missing.empty?

  raise "install them first: sudo apt-get install -y #{missing.join(' ')}" unless Process.uid.zero?

  sh "apt-get", "update", "-qq"
  sh({ "DEBIAN_FRONTEND" => "noninteractive" }, "apt-get", "install", "-y", "-qq", *missing)
end
