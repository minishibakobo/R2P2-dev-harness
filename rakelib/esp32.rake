# ESP32 (M5Stack Chain DualKey) 向けのタスク。
#
# firmware は vendor/R2P2-ESP32 (上流の picoruby/R2P2-ESP32。版は tools/esp32/pins.rb) の rake で作る。
# ESP-IDF は Mac に入れない。build / qemu_check は Apple Container の中で回す
# (`rake "container:rake[esp32:build]"`、rakelib/container.rake と docs/spec.md §9)。
# upload/run/reboot はこの harness 自前の tools/esp32/ で picomodem プロトコルを直接話す。
require_relative "../tools/esp32/pins"
require_relative "../tools/esp32/port"
require_relative "../tools/esp32/qemu_verdict"
require_relative "../tools/esp32/sdkconfig"

# QEMU の firmware (rakelib/esp32_qemu.rake) と同じ版の組を dir に置く。どれかが動いた時に true
def esp32_checkout(dir)
  slot = File.join(dir, Esp32Pins::PICORUBY_SLOT)
  moved = [PinnedCheckout.ensure!(**Esp32Pins::R2P2.to_h, dir: dir),
           esp32_picoruby(slot),
           PinnedCheckout.ensure!(**Esp32Pins::LITTLEFS.to_h, dir: File.join(dir, Esp32Pins::LITTLEFS_SLOT))].any?
  Esp32Pins.check_idf!(File.read(File.join(dir, "docker", "Dockerfile")))
  return false unless moved

  FileUtils.rm_rf(%w[build build-qemu sdkconfig].map { |name| File.join(dir, name) })
  remove_picoruby_build(slot)
  true
end

# container の中では、ESP32_PICORUBY の tree が slot に重なっていることがある (rakelib/container.rake)
def esp32_picoruby(slot)
  return PicorubyLock.checkout(slot) unless PinnedCheckout.foreign?(slot)

  puts "[esp32] PicoRuby under test: #{PinnedCheckout.head(slot)} (not picoruby.lock)"
  false
end

# firmware の build が main_task.rb を compile する <picoruby>/bin/mrbc。先に作らないと build が途中で止まる
def esp32_mrbc(picoruby)
  sh({ "MRUBY_CONFIG" => "mrbc", "LC_ALL" => "C.UTF-8" }, RbConfig.ruby, "-S", "rake", "-C", picoruby)
end

# littlefs は components/ に置いた物を使うので、registry へ取りに行かせない
ESP32_IDF_ENV = { "IDF_COMPONENT_MANAGER" => "0", "SDKCONFIG_DEFAULTS" => ENV["SDKCONFIG_DEFAULTS"] || Esp32Sdkconfig::DEFAULTS }.freeze

namespace :esp32 do
  desc "Put vendor/R2P2-ESP32 at the pinned versions, with the PicoRuby of picoruby.lock inside (a checkout given by R2P2_ESP32_REPO is left alone)"
  task :setup do
    next if ENV["R2P2_ESP32_REPO"]

    puts "#{esp32_repo_dir} is now at the pinned versions" if esp32_checkout(esp32_repo_dir)
  end

  desc "Build the ESP32-S3 firmware (mruby VM, USB Serial/JTAG console) and boot it under QEMU"
  task build: :setup do
    esp32_mrbc(File.join(esp32_repo_dir, Esp32Pins::PICORUBY_SLOT))
    FileUtils.cd(esp32_repo_dir) do
      unless File.exist?("sdkconfig") && Esp32Sdkconfig.dualkey?(File.read("sdkconfig"))
        FileUtils.rm_f "sdkconfig"
        sh ESP32_IDF_ENV, "idf.py", "set-target", Esp32Sdkconfig::TARGET
      end
      sh ESP32_IDF_ENV, "rake", "native:picoruby:build"
    end
    Rake::Task["esp32:qemu_check"].invoke
  end

  desc "Boot the firmware under QEMU and judge the log: the shell prompt must come up without a panic"
  task qemu_check: :setup do
    log_path = File.join(esp32_repo_dir, "qemu-boot-mruby.log")
    FileUtils.rm_f log_path
    # 合否は log で決める (script は panic でも時間切れでも 1 で終わる)
    system(ESP32_IDF_ENV, "bash", "scripts/qemu_boot_check.sh", "mruby", chdir: esp32_repo_dir)
    raise "#{log_path} was not produced" unless File.file?(log_path)

    result = QemuVerdict.judge(File.read(log_path, encoding: "UTF-8").scrub)
    puts "[esp32:qemu_check] #{result.pass ? 'PASS' : 'FAIL'}: #{result.message}"
    exit 1 unless result.pass
  end

  desc "Flash the last build to the board (only what changed; FULL_FLASH=1 for everything)"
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

namespace :test do
  desc "Run the plain-Ruby host tests for tools/common and tools/esp32 (no board needed)"
  task :esp32 do
    Dir[File.join(HARNESS_ROOT, "tools", "{common,esp32}", "*_test.rb")].sort.each { |test_file| ruby test_file }
  end
end

# R2P2_ESP32_REPO は、手を入れた R2P2-ESP32 を build する時に使う
def esp32_repo_dir = ENV["R2P2_ESP32_REPO"] || File.join(VENDOR_DIR, "R2P2-ESP32")

# 書き込みは上流の rake が esp_flash gem でする
def esp32_flash(task)
  with_board("esp32") { sh({ "PORT" => Esp32Port.find }, "rake", task, chdir: esp32_repo_dir) }
end

def esp32_device_tool(name, *args)
  sh RbConfig.ruby, File.join(HARNESS_ROOT, "tools", "esp32", name), *args
end
