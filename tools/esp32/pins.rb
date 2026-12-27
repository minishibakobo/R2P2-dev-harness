# ESP32 の firmware を作る物の版。板 (rake esp32:build) と QEMU (rake esp32:qemu:setup) が同じ組を使う。
require_relative "../common/picoruby_lock"

module Esp32Pins
  Repo = Struct.new(:url, :sha, :submodules, keyword_init: true)

  # R2P2-ESP32 が決めている版 (docker/Dockerfile) に合わせる。違えば rake esp32:setup が止まる。container の image の tag も、これで決まる
  IDF_VERSION = "5.5.4".freeze
  # この firmware の build が見る submodule だけを取る (全部だと数 GB になる)
  IDF = Repo.new(
    url: "https://github.com/espressif/esp-idf.git",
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

  # 2026-12-27 の master
  R2P2 = Repo.new(url: "https://github.com/picoruby/R2P2-ESP32.git", sha: "bdb575aeeb61292dfe5a0b007968599a63700b90", submodules: [])
  # v1.23.4。components.espressif.com の registry を使わずに、GitHub から取る
  LITTLEFS = Repo.new(url: "https://github.com/joltwallet/esp_littlefs.git", sha: "999328e76f1af43e8c12ba5e26dbce48a757eb9c", submodules: %w[src/littlefs])

  # dockerfile: R2P2-ESP32 の docker/Dockerfile の中身
  def self.check_idf!(dockerfile)
    wanted = dockerfile[/^ARG ESP_IDF_DOCKER_TAG=v(\S+)/, 1]
    return if wanted == IDF_VERSION

    raise "R2P2-ESP32 の ESP-IDF は #{wanted || '不明'}、tools/esp32/pins.rb は #{IDF_VERSION} です。IDF_VERSION と IDF の sha を合わせてください"
  end

  # R2P2-ESP32 の中での置き場所
  PICORUBY_SLOT = "components/picoruby-esp32/picoruby".freeze
  LITTLEFS_SLOT = "components/littlefs".freeze

  IDF_TOOLS = %w[xtensa-esp-elf cmake ninja esp-rom-elfs].freeze
  # IDF の tools.json の物より新しい。QEMU で起動する時は、build しなくてもこれを取る
  QEMU_URL = "https://github.com/espressif/qemu/releases/download/esp-develop-9.2.2-20261109/qemu-xtensa-softmmu-esp_develop_9.2.2_20261109-x86_64-linux-gnu.tar.xz".freeze
  QEMU_SHA256 = "fbc3bffa9fa71192847969a627a584aabe2e86d85bed4902a096ff06c2b8a815".freeze
  LITTLEFS_PYTHON = "littlefs-python==0.19.2".freeze
  # IDF の constraints は dl.espressif.com にあって取れない。無いと 5 系が入り、IDF v5.5 の efuse-burn が落ちる
  ESPTOOL = "esptool==4.14.0".freeze
  APT = { "libslirp0" => "libslirp.so.0", "python3-venv" => nil }.freeze

  # R2P2-ESP32/partitions.csv の storage
  STORAGE_OFFSET = 0x210000
  STORAGE_SIZE = 0x100000
end
