# ESP32-S3 の QEMU 用 firmware を build する (rake esp32:qemu:setup から。rake の sh を使う)。
# この file、pins.rb、picoruby.lock、firmware-patches/ の中身が firmware の名前になる (QemuBoard::INPUTS)。
QEMU_IDF_TOOLS = File.join(QemuBoard::BUILD, "tools-#{Esp32Pins::IDF_VERSION}")

def qemu_build
  project = File.join(QemuBoard::BUILD, "R2P2-ESP32")
  picoruby = File.join(project, Esp32Pins::PICORUBY_SLOT)
  esp32_checkout(project)
  PinnedCheckout.ensure!(**Esp32Pins::IDF.to_h, dir: File.join(QemuBoard::BUILD, "idf"))
  qemu_idf_tools
  # libmruby.a は compiler が変わっても作り直されず、前の compiler の物を link しようとして落ちる
  remove_picoruby_build(picoruby)
  esp32_mrbc(picoruby)
  qemu_firmware(project)
  FileUtils.cp File.join(picoruby, "build", "mrbc", "int32", "bin", "mrbc"), QemuBoard::MRBC
  FileUtils.rm_rf File.join(QemuBoard::RUNTIME, "json")
  FileUtils.cp_r File.join(picoruby, "mrbgems", "picoruby-json", "mrblib"), File.join(QemuBoard::RUNTIME, "json")
  File.write(QemuBoard::REVISION, PicorubyLock::SHA)
end

def qemu_only(pattern)
  found = Dir[File.join(QEMU_IDF_TOOLS, pattern)]
  raise "expected one #{pattern} in #{QEMU_IDF_TOOLS}, found #{found.size}. Delete that directory and run setup again" unless found.size == 1

  found.first
end

def qemu_idf_env
  { "IDF_PATH" => File.join(QemuBoard::BUILD, "idf"), "IDF_TOOLS_PATH" => QEMU_IDF_TOOLS,
    "IDF_PYTHON_CHECK_CONSTRAINTS" => "no", "IDF_PIP_WHEELS_URL" => "", "IDF_COMPONENT_MANAGER" => "0",
    # 使わない component の submodule まで、履歴ごと取りに行くのを止める
    "IDF_SKIP_CHECK_SUBMODULES" => "1", "LC_ALL" => "C.UTF-8" }
end

def qemu_idf_tools
  tools = File.join(QemuBoard::BUILD, "idf", "tools", "idf_tools.py")
  # 進み具合の表示が何万行にもなる
  sh qemu_idf_env, "python3", tools, "install", *Esp32Pins::IDF_TOOLS, out: File::NULL
  sh qemu_idf_env, "python3", tools, "install-python-env"
  sh File.join(qemu_only("python_env/*/bin"), "pip"), "install", "-q", Esp32Pins::ESPTOOL
end

# idf.py と toolchain が動く環境変数
def qemu_toolchain_env
  python = qemu_only("python_env/*/bin")
  path = [python, qemu_only("tools/xtensa-esp-elf/*/xtensa-esp-elf/bin"), File.dirname(QemuBoard::QEMU),
          qemu_only("tools/cmake/*/bin"), qemu_only("tools/ninja/*"), ENV["PATH"]].join(":")
  qemu_idf_env.merge("PATH" => path, "IDF_PYTHON_ENV_PATH" => File.dirname(python), "ESP_IDF_VERSION" => Esp32Pins::IDF_VERSION[/\A\d+\.\d+/],
                     "ESP_ROM_ELF_DIR" => "#{qemu_only('tools/esp-rom-elfs/*')}/")
end

def qemu_firmware(project)
  env = qemu_toolchain_env
  python = File.join(env["IDF_PYTHON_ENV_PATH"], "bin", "python")
  idf = [python, File.join(QemuBoard::BUILD, "idf", "tools", "idf.py"), "-B", "build"]
  Dir.chdir(project) do
    # PSRAM 付き。無いと heap が 172 KB で、テストを読み込み切れない
    sh env, *idf, "-D", "SDKCONFIG_DEFAULTS=sdkconfig.defaults;sdkconfigs/spiram;sdkconfigs/qemu", "-D", "SDKCONFIG=build/sdkconfig",
       "-D", "PICORB_VM=mruby", "set-target", Esp32Sdkconfig::TARGET
    sh env, *idf, "build"
    # QEMU の既定の efuse は chip の版が 0 で、firmware が起動を断る
    FileUtils.rm_f "build/qemu_efuse.bin"
    sh env, *idf, "qemu", "efuse-burn", "--do-not-confirm", "BLK_VERSION_MAJOR", "1"
    FileUtils.cp "build/qemu_efuse.bin", File.join(QemuBoard::RUNTIME, "efuse.bin")
    Dir.chdir("build") do
      sh env, python, "-m", "esptool", "--chip", "esp32s3", "merge_bin", "-o", File.join(QemuBoard::RUNTIME, "flash.bin"),
         "--fill-flash-size", "4MB", "@flash_args"
    end
  end
end
