# ESP32-S3 の QEMU 用 firmware を build する (rake esp32:qemu:setup から。rake の sh を使う)。
# この file と qemu_pins.rb の中身が firmware の名前になる (QemuBoard::INPUTS)。
def qemu_build
  QemuPins::REPOS.each { |repo| qemu_fetch(repo.url, repo.sha, File.join(QemuBoard::BUILD, repo.name), repo.submodules) }
  qemu_fetch(QemuPins::PICORUBY.url, QemuPins::PICORUBY.sha, QemuBoard::PICORUBY, nil)
  qemu_idf_tools
  # esp32/CMakeLists が呼ぶ mrbc。先に作らないと firmware の build が途中で止まる
  sh({ "MRUBY_CONFIG" => "mrbc", "LC_ALL" => "C.UTF-8" }, RbConfig.ruby, "-S", "rake", "-C", QemuBoard::PICORUBY)
  qemu_firmware
  FileUtils.cp File.join(QemuBoard::PICORUBY, "build", "mrbc", "int32", "bin", "mrbc"), QemuBoard::MRBC
  FileUtils.rm_rf File.join(QemuBoard::RUNTIME, "json")
  FileUtils.cp_r File.join(QemuBoard::PICORUBY, "mrbgems", "picoruby-json", "mrblib"), File.join(QemuBoard::RUNTIME, "json")
  File.write(QemuBoard::REVISION, QemuPins::PICORUBY.sha)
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
  found = Dir[File.join(QemuBoard::BUILD, "tools", pattern)]
  raise "expected one #{pattern} in vendor/esp32-qemu/tools, found #{found.size}. Delete that directory and run setup again" unless found.size == 1

  found.first
end

def qemu_idf_env
  { "IDF_PATH" => File.join(QemuBoard::BUILD, "idf"), "IDF_TOOLS_PATH" => File.join(QemuBoard::BUILD, "tools"),
    "IDF_PYTHON_CHECK_CONSTRAINTS" => "no", "IDF_PIP_WHEELS_URL" => "", "IDF_COMPONENT_MANAGER" => "0",
    # 使わない component の submodule まで、履歴ごと取りに行くのを止める
    "IDF_SKIP_CHECK_SUBMODULES" => "1", "LC_ALL" => "C.UTF-8" }
end

def qemu_idf_tools
  tools = File.join(QemuBoard::BUILD, "idf", "tools", "idf_tools.py")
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
  idf = [File.join(python, "python"), File.join(QemuBoard::BUILD, "idf", "tools", "idf.py"), "-B", "build"]
  Dir.chdir(File.join(QemuBoard::BUILD, "R2P2-ESP32")) do
    # PSRAM 付き。無いと heap が 172 KB で、テストを読み込み切れない
    sh env, *idf, "-D", "SDKCONFIG_DEFAULTS=sdkconfig.defaults;sdkconfigs/spiram;sdkconfigs/qemu", "-D", "SDKCONFIG=build/sdkconfig",
       "-D", "PICORB_VM=mruby", "-D", "EXTRA_COMPONENT_DIRS=#{File.join(QemuBoard::BUILD, 'littlefs')}", "set-target", "esp32s3"
    sh env, *idf, "build"
    # QEMU の既定の efuse は chip の版が 0 で、firmware が起動を断る
    FileUtils.rm_f "build/qemu_efuse.bin"
    sh env, *idf, "qemu", "efuse-burn", "--do-not-confirm", "BLK_VERSION_MAJOR", "1"
    FileUtils.cp "build/qemu_efuse.bin", File.join(QemuBoard::RUNTIME, "efuse.bin")
    Dir.chdir("build") do
      sh env, File.join(python, "python"), "-m", "esptool", "--chip", "esp32s3", "merge_bin", "-o", File.join(QemuBoard::RUNTIME, "flash.bin"),
         "--fill-flash-size", "4MB", "@flash_args"
    end
  end
end
