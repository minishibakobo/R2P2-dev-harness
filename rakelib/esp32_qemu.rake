# ESP32-S3 の PicoRuby を、Linux (Claude Code Web) の QEMU で動かす (docs/spec.md §9)。
# Mac の build / qemu_check は、これまでどおり Apple Container の esp32:* を使う。
require "digest"
require "open3"
require_relative "../tools/esp32/qemu_board"

namespace :esp32 do
  namespace :qemu do
    desc "Fetch ESP-IDF, QEMU and PicoRuby (picoruby.lock) into vendor/esp32-qemu and build the firmware tools/esp32/qemu_vm boots (Linux)"
    task :setup do
      raise "esp32:qemu:setup is for Linux x86_64; on the Mac use rake \"container:rake[esp32:build]\"" unless RUBY_PLATFORM == "x86_64-linux"

      stamp = File.join(QemuBoard::IMAGE, "stamp")
      if File.file?(stamp) && File.read(stamp) == qemu_inputs
        puts "vendor/esp32-qemu is up to date."
        next
      end
      qemu_apt
      QemuPins::REPOS.each { |repo| qemu_fetch(repo.url, repo.sha, File.join(QemuBoard::ROOT, repo.name), repo.submodules) }
      qemu_fetch(QemuPins::PICORUBY_URL, qemu_picoruby_sha, qemu_picoruby_dir, nil)
      qemu_idf_tools
      # esp32/CMakeLists が呼ぶ mrbc。先に作らないと firmware の build が途中で止まる
      sh({ "MRUBY_CONFIG" => "mrbc", "LC_ALL" => "C.UTF-8" }, RbConfig.ruby, "-S", "rake", "-C", qemu_picoruby_dir)
      qemu_firmware
      File.write(QemuBoard::REVISION, qemu_picoruby_sha)
      File.write(stamp, qemu_inputs)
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

def qemu_picoruby_sha
  File.read(File.join(HARNESS_ROOT, "picoruby.lock"))[/^picoruby (\h{40})/, 1] or raise "picoruby.lock has no picoruby commit"
end

def qemu_picoruby_dir = QemuBoard::PICORUBY

def qemu_inputs
  Digest::SHA256.hexdigest([qemu_picoruby_sha, __FILE__, "tools/esp32/qemu_pins.rb"].map { |x| File.file?(x) ? File.read(x) : x }.join("\0"))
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

def qemu_head(dir)
  # .git が無い dir では、git は外側の harness を見る
  return unless File.exist?(File.join(dir, ".git"))

  out, status = Open3.capture2e("git", "-C", dir, "rev-parse", "--verify", "--quiet", "HEAD")
  out.strip if status.success?
end

# submodules: 取る path。nil なら全部 (入れ子も)
def qemu_fetch(url, sha, dir, submodules)
  unless qemu_head(dir) == sha
    FileUtils.mkdir_p dir
    sh "git", "init", "-q", dir
    sh "git", "-C", dir, "fetch", "-q", "--depth", "1", url, sha
    sh "git", "-C", dir, "checkout", "-q", "--force", "--detach", sha
  end
  # submodule の相対 URL の元になる
  sh "git", "-C", dir, "config", "remote.origin.url", url
  if submodules.nil?
    sh "git", "-C", dir, "submodule", "--quiet", "update", "--init", "--recursive", "--depth", "1", "--jobs", "4"
  elsif !submodules.empty?
    sh "git", "-C", dir, "submodule", "--quiet", "update", "--init", "--depth", "1", "--jobs", "4", "--", *submodules
  end
  raise "#{dir} is at #{qemu_head(dir)}, expected #{sha}" unless qemu_head(dir) == sha
end

def qemu_only(pattern)
  found = Dir[File.join(QemuBoard::ROOT, "tools", pattern)]
  raise "expected one #{pattern} in vendor/esp32-qemu/tools, found #{found.size}. Delete that directory and run setup again" unless found.size == 1

  found.first
end

def qemu_idf_env
  { "IDF_PATH" => File.join(QemuBoard::ROOT, "idf"), "IDF_TOOLS_PATH" => File.join(QemuBoard::ROOT, "tools"),
    "IDF_PYTHON_CHECK_CONSTRAINTS" => "no", "IDF_PIP_WHEELS_URL" => "", "IDF_COMPONENT_MANAGER" => "0",
    # 使わない component の submodule まで、履歴ごと取りに行くのを止める
    "IDF_SKIP_CHECK_SUBMODULES" => "1", "LC_ALL" => "C.UTF-8" }
end

def qemu_idf_tools
  tools = File.join(QemuBoard::ROOT, "idf", "tools", "idf_tools.py")
  # 進み具合の表示が何万行にもなる
  sh qemu_idf_env, "python3", tools, "install", *QemuPins::IDF_TOOLS, out: File::NULL
  sh qemu_idf_env, "python3", tools, "install-python-env"
  sh File.join(qemu_only("python_env/*/bin"), "pip"), "install", "-q", QemuPins::ESPTOOL
end

def qemu_firmware
  python = qemu_only("python_env/*/bin")
  path = [python, qemu_only("tools/xtensa-esp-elf/*/xtensa-esp-elf/bin"), qemu_only("tools/qemu-xtensa/*/qemu/bin"),
          qemu_only("tools/cmake/*/bin"), qemu_only("tools/ninja/*"), ENV["PATH"]].join(":")
  env = qemu_idf_env.merge("PATH" => path, "IDF_PYTHON_ENV_PATH" => File.dirname(python), "ESP_IDF_VERSION" => "5.5",
                           "ESP_ROM_ELF_DIR" => "#{qemu_only('tools/esp-rom-elfs/*')}/")
  idf = [File.join(python, "python"), File.join(QemuBoard::ROOT, "idf", "tools", "idf.py"), "-B", "build"]
  FileUtils.mkdir_p QemuBoard::IMAGE
  Dir.chdir(File.join(QemuBoard::ROOT, "R2P2-ESP32")) do
    # PSRAM 付き。無いと heap が 172 KB で、テストを読み込み切れない
    sh env, *idf, "-D", "SDKCONFIG_DEFAULTS=sdkconfig.defaults;sdkconfigs/spiram;sdkconfigs/qemu", "-D", "SDKCONFIG=build/sdkconfig",
       "-D", "PICORB_VM=mruby", "-D", "EXTRA_COMPONENT_DIRS=#{File.join(QemuBoard::ROOT, 'littlefs')}", "set-target", "esp32s3"
    sh env, *idf, "build"
    # QEMU の既定の efuse は chip の版が 0 で、firmware が起動を断る
    FileUtils.rm_f "build/qemu_efuse.bin"
    sh env, *idf, "qemu", "efuse-burn", "--do-not-confirm", "BLK_VERSION_MAJOR", "1"
    FileUtils.cp "build/qemu_efuse.bin", File.join(QemuBoard::IMAGE, "efuse.bin")
    Dir.chdir("build") do
      sh env, File.join(python, "python"), "-m", "esptool", "--chip", "esp32s3", "merge_bin", "-o", File.join(QemuBoard::IMAGE, "flash.bin"),
         "--fill-flash-size", "4MB", "@flash_args"
    end
  end
end
