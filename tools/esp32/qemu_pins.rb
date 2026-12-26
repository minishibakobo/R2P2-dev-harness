# ESP32-S3 の QEMU (Linux、Claude Code Web) で使う物の版の固定。rake esp32:qemu:setup が vendor/esp32-qemu/ へこの版で取る。
module QemuPins
  Repo = Struct.new(:name, :url, :tag, :sha, :submodules, keyword_init: true)

  # この firmware の build が見る submodule だけを取る (全部だと数 GB になる)。commit は IDF の commit が指す
  IDF = Repo.new(
    name: "idf",
    url: "https://github.com/espressif/esp-idf.git",
    tag: "v5.5.4",
    sha: "735507283d5b2f9fb363a1901172dbd9e847945d",
    submodules: %w[
      components/bootloader/subproject/components/micro-ecc/micro-ecc
      components/cmock/CMock
      components/esp_coex/lib
      components/esp_phy/lib
      components/esp_wifi/lib
      components/heap/tlsf
      components/json/cJSON
      components/lwip/lwip
      components/mbedtls/mbedtls
      components/mqtt/esp-mqtt
      components/protobuf-c/protobuf-c
      components/spiffs/spiffs
      components/unity/unity
    ]
  )

  # components.espressif.com の registry の代わりに、同じ版を GitHub から取る。IDF の component の名前は directory の名前で決まる
  LITTLEFS = Repo.new(
    name: "littlefs",
    url: "https://github.com/joltwallet/esp_littlefs.git",
    tag: "v1.20.0",
    sha: "dfacb11853941c8438d7bd2d9695d94c08a07299",
    submodules: %w[src/littlefs]
  )

  # rake esp32:build の bash0C7/R2P2-ESP32 とは別物。あちらの branch は 4.1.0 の directory の形に追いついていない
  R2P2 = Repo.new(
    name: "R2P2-ESP32",
    url: "https://github.com/picoruby/R2P2-ESP32.git",
    tag: nil,
    sha: "70c9120d18492d4214dac6ffbd0a057723264091",
    submodules: []
  )

  REPOS = [IDF, LITTLEFS, R2P2].freeze
  # picoruby.lock (FPGA v2 が写す master の commit) とは別に、リリースの tag を固定する。
  # pico test --vm esp32 が、手元の PicoRuby のリリースと同じ commit であることを求めるため
  PICORUBY = Repo.new(name: "picoruby", url: "https://github.com/picoruby/picoruby.git", tag: "4.1.0", sha: "09dbb9d040f47916896aae265a44b62241381e14", submodules: nil)

  IDF_TOOLS = %w[xtensa-esp-elf qemu-xtensa cmake ninja esp-rom-elfs].freeze
  # IDF v5.5.4 の tools/tools.json と同じ物。build しない時は、これだけを取る
  QEMU_URL = "https://github.com/espressif/qemu/releases/download/esp-develop-9.2.2-20250817/qemu-xtensa-softmmu-esp_develop_9.2.2_20250817-x86_64-linux-gnu.tar.xz".freeze
  QEMU_SHA256 = "588bfaccd0f929650655d10a580f020c6ba9c131712d8fa519280081b8d126eb".freeze
  LITTLEFS_PYTHON = "littlefs-python==0.13.3".freeze
  # IDF の constraints は dl.espressif.com にあって取れない。無いと 5 系が入り、IDF v5.5 の efuse-burn が落ちる
  ESPTOOL = "esptool==4.14.0".freeze
  APT = { "libslirp0" => "libslirp.so.0", "python3-venv" => nil }.freeze

  # R2P2-ESP32/partitions.csv の storage
  STORAGE_OFFSET = 0x210000
  STORAGE_SIZE = 0x100000
  FLASH_SIZE = 4 * 1024 * 1024
end
