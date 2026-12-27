# ESP32 (M5Stack Chain DualKey) 向けのタスク。
#
# firmware は vendor/R2P2-ESP32 (上流の picoruby/R2P2-ESP32。版は tools/esp32/pins.rb) の rake で作る。
# ESP-IDF は Mac に入れない。build / qemu_check は Apple Container の中で回す
# (`rake "container:rake[esp32:build]"`、rakelib/container.rake と docs/spec.md §8)。
# upload/run/reboot はこの harness 自前の tools/esp32/ で picomodem プロトコルを直接話す。
require_relative "../tools/common/board_port"
require_relative "../tools/esp32/idf_build"
require_relative "../tools/esp32/qemu_build"
require_relative "../tools/esp32/qemu_verdict"

def esp32_build_inputs(dir)
  idf = ENV.fetch("IDF_PATH")
  version = File.read(File.join(idf, "components", "esp_common", "include", "esp_idf_version.h")).scan(/^#define ESP_IDF_VERSION_(?:MAJOR|MINOR|PATCH)\s+(\d+)/).join(".")
  raise "ESP-IDF #{version} is on this shell, expected #{Esp32Pins::IDF_VERSION} (tools/esp32/pins.rb)" unless version == Esp32Pins::IDF_VERSION

  trees = [dir, File.join(dir, Esp32Pins::PICORUBY_SLOT), File.join(dir, Esp32Pins::LITTLEFS_SLOT)]
  BuildInputs.collect(trees: trees, files: [__FILE__, File.join(HARNESS_ROOT, "tools", "esp32", "idf_build.rb")], compilers: %w[xtensa-esp32s3-elf-gcc gcc],
                      settings: { idf: version, defaults: ESP32_DEFAULTS })
end

ESP32_DEFAULTS = ENV["SDKCONFIG_DEFAULTS"] || Esp32Sdkconfig::DEFAULTS

namespace :esp32 do
  desc "Put vendor/R2P2-ESP32 at the pinned versions, with the PicoRuby of picoruby.lock inside (a checkout given by R2P2_ESP32_REPO is left alone)"
  task :setup do
    esp32_checkout(esp32_repo_dir) unless ENV["R2P2_ESP32_REPO"]
  end

  # 板に焼く firmware (build/) と、console だけを UART に替えて QEMU で起動する物 (build-qemu/)
  desc "Build the ESP32-S3 firmware (mruby VM, USB Serial/JTAG console), then boot it under QEMU: the shell prompt must come up without a panic"
  task build: :setup do
    unless ENV["IDF_PATH"]
      raise "run it in the container: rake \"container:rake[esp32:build]\"" unless RUBY_PLATFORM == "x86_64-linux"

      # QEMU の firmware を build する時と同じ IDF を使う
      Rake::Task["esp32:qemu:setup"].invoke
      qemu_idf
      ENV.update(qemu_toolchain_env)
    end
    dir = esp32_repo_dir
    # littlefs は components/ に置いた物を使うので、registry へ取りに行かせない
    env = { "IDF_COMPONENT_MANAGER" => "0" }
    cached = Cache.compiler_env(base: HARNESS_ROOT).merge(env)
    outputs = %w[build/R2P2-ESP32.bin build/storage.bin build-qemu/flash.bin].map { |name| File.join(dir, name) }
    esp32_build_inputs(dir).build(File.join(dir, "build", "harness-inputs.json"), -> { outputs }, clean: -> {}) do
      esp32_prepare_picoruby(File.join(dir, Esp32Pins::PICORUBY_SLOT), cached)
      FileUtils.rm_f File.join(dir, "sdkconfig")
      esp32_idf_build(cached, dir, "build", ESP32_DEFAULTS, sdkconfig: "sdkconfig")
      Esp32Sdkconfig.check!(File.read(File.join(dir, "sdkconfig"))) unless ENV["SDKCONFIG_DEFAULTS"]
      sh cached, "rake", "storage_image", chdir: dir
      esp32_idf_build(cached, dir, "build-qemu", "sdkconfig.defaults;sdkconfigs/qemu")
      FileUtils.cp File.join(dir, "build", "storage.bin"), File.join(dir, "build-qemu")
      esp32_merge_flash(cached, dir, "build-qemu", "flash.bin")
    end
    # QEMU は image に書き込むので、控えと照らす物は使わない
    flash, efuse = %w[boot-flash.bin boot-efuse.bin].map { |name| File.join(dir, "build-qemu", name) }
    FileUtils.cp File.join(dir, "build-qemu", "flash.bin"), flash
    File.binwrite(efuse, QemuBoard::EFUSE)
    log = File.join(dir, "build-qemu", "boot.log")
    result = QemuVerdict.watch(QemuBoard.qemu_argv("qemu-system-xtensa", flash, efuse), log: log, timeout: 120)
    puts "[esp32:build] #{result.pass ? 'PASS' : 'FAIL'}: #{result.message} (#{log})"
    exit 1 unless result.pass
  end

  desc "Flash the last build to the board (the app only when the rest is as the last flash from this checkout wrote it; otherwise everything, and /home is lost)"
  task(:flash) { esp32_flash "flash" }

  desc "Rewrite the storage partition: /home is lost, the firmware stays (for an app.mrb that never returns)"
  task(:flash_storage) { esp32_flash "flash_storage" }

  desc "Compile a local .rb to .mrb (HARNESS_SEND_RB=1: send source) and copy it over PicoModem (/home/app.mrb autostarts at boot)"
  task :upload, [:src, :dst] do |_t, args|
    src = args[:src] or raise "usage: rake esp32:upload[<local .rb>,</home/name.rb>]"
    payload = prepare_payload(src, args[:dst])
    with_board("esp32") { esp32_device_tool "pmput.rb", payload.local, payload.remote }
  end

  desc "Run an app on the board and capture its log"
  task :run, [:app, :seconds] do |_t, args|
    app = args[:app] or raise "usage: rake esp32:run[<local .rb>,<seconds>]"
    payload = prepare_payload(app, nil)
    with_board("esp32") do
      esp32_device_tool "pmput.rb", payload.local, payload.remote
      esp32_device_tool "runapp.rb", payload.remote, args[:seconds] || "20"
    end
  end

  desc "Reset the board (RTS pulse)"
  task :reboot do
    with_board("esp32") { esp32_device_tool "reset.rb" }
  end
end

# R2P2_ESP32_REPO は、手を入れた R2P2-ESP32 を build する時に使う
def esp32_repo_dir = ENV["R2P2_ESP32_REPO"] || File.join(VENDOR_DIR, "R2P2-ESP32")

# 書き込みは上流の rake が esp_flash gem でする
def esp32_flash(task)
  with_board("esp32") { sh({ "PORT" => BoardPort.find!("esp32") }, "rake", task, chdir: esp32_repo_dir) }
end

def esp32_device_tool(name, *args)
  sh RbConfig.ruby, File.join(HARNESS_ROOT, "tools", "esp32", name), *args
end
