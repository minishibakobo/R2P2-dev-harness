# ESP32-S3 の QEMU 用 firmware を build する (rake esp32:qemu:setup から。rake の sh を使う)。
# この file、idf_build.rb、pins.rb、picoruby.lock、firmware-patches/ の中身が firmware の名前になる (QemuBoard::INPUTS)。
require_relative "idf_build"
require_relative "qemu_board"

# IDF と toolchain は読むだけなので、worktree の間で共有する (約 2 GB)
QEMU_IDF = File.join(Cache::ROOT, "idf-#{Esp32Pins::IDF_VERSION}")

def qemu_build
  project = QemuBoard::BUILD
  picoruby = File.join(project, Esp32Pins::PICORUBY_SLOT)
  esp32_checkout(project)
  qemu_idf
  env = qemu_toolchain_env
  esp32_prepare_picoruby(picoruby, env)
  # PSRAM 付き。無いと heap が 172 KB で、テストを読み込み切れない
  esp32_idf_build(env, project, "build", "sdkconfig.defaults;sdkconfigs/spiram;sdkconfigs/qemu")
  # 板が初めての起動で書く /bin などの file。先に置いておくと、起動のたびに書かずに済む
  sh env, RbConfig.ruby, "-S", "rake", "storage_image", chdir: project
  esp32_merge_flash(env, project, "build", File.join(QemuBoard::RUNTIME, "flash.bin"))
  qemu_runtime("system", File.join(project, "build", "storage_image"))
  qemu_runtime("json", File.join(picoruby, "mrbgems", "picoruby-json", "mrblib"))
  qemu_runtime("mrbc", File.join(picoruby, "build", "mrbc", "int32", "bin", "mrbc"))
  File.write(QemuBoard::REVISION, PicorubyLock::SHA)
end

def qemu_runtime(name, from)
  FileUtils.rm_rf File.join(QemuBoard::RUNTIME, name)
  FileUtils.cp_r from, File.join(QemuBoard::RUNTIME, name)
end

def qemu_only(pattern)
  found = Dir[File.join(QEMU_IDF, "tools", pattern)]
  raise "expected one #{pattern} in #{QEMU_IDF}/tools, found #{found.size}. Delete that directory and run setup again" unless found.size == 1

  found.first
end

def qemu_idf_env
  { "IDF_PATH" => File.join(QEMU_IDF, "idf"), "IDF_TOOLS_PATH" => File.join(QEMU_IDF, "tools"),
    "IDF_PYTHON_CHECK_CONSTRAINTS" => "no", "IDF_PIP_WHEELS_URL" => "", "IDF_COMPONENT_MANAGER" => "0",
    # 使わない component の submodule まで、履歴ごと取りに行くのを止める
    "IDF_SKIP_CHECK_SUBMODULES" => "1", "LC_ALL" => "C.UTF-8" }
end

def qemu_idf
  PinnedCheckout.ensure!(**Esp32Pins::IDF.to_h, dir: File.join(QEMU_IDF, "idf"))
  ready = File.join(QEMU_IDF, "tools", "harness-ready")
  wanted = [*Esp32Pins::IDF_TOOLS, Esp32Pins::ESPTOOL].join("\n")
  return if File.file?(ready) && File.read(ready) == wanted

  tools = File.join(QEMU_IDF, "idf", "tools", "idf_tools.py")
  # 進み具合の表示が何万行にもなる
  sh qemu_idf_env, "python3", tools, "install", *Esp32Pins::IDF_TOOLS, out: File::NULL
  sh qemu_idf_env, "python3", tools, "install-python-env"
  sh File.join(qemu_only("python_env/*/bin"), "pip"), "install", "-q", Esp32Pins::ESPTOOL
  File.write(ready, wanted)
end

# idf.py と toolchain が動く環境変数
def qemu_toolchain_env
  python = qemu_only("python_env/*/bin")
  path = [python, qemu_only("tools/xtensa-esp-elf/*/xtensa-esp-elf/bin"), File.dirname(QemuBoard::QEMU),
          qemu_only("tools/cmake/*/bin"), qemu_only("tools/ninja/*"), File.join(QEMU_IDF, "idf", "tools"), ENV["PATH"]].join(":")
  Cache.compiler_env(path: path, base: HARNESS_ROOT).merge(
    qemu_idf_env, "IDF_PYTHON_ENV_PATH" => File.dirname(python), "ESP_IDF_VERSION" => Esp32Pins::IDF_VERSION[/\A\d+\.\d+/],
                  "ESP_ROM_ELF_DIR" => "#{qemu_only('tools/esp-rom-elfs/*')}/"
  )
end
