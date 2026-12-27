# picoruby.lock が指す PicoRuby。板の firmware も QEMU も host のテストも、この commit から作る。
module PicorubyLock
  URL = "https://github.com/picoruby/picoruby.git".freeze
  FILE = File.expand_path("../../picoruby.lock", __dir__)
  # どの build にも要る物だけ。pico-sdk の残りは大きいので、rake rp2040:setup が取る
  SUBMODULES = {
    "mrbgems/picoruby-mruby/lib/mruby" => [],
    "mrbgems/picoruby-mrubyc/lib/mrubyc" => [],
    "mrbgems/mruby-compiler" => [],
    "mrbgems/mruby-bin-mrbc" => [],
    "mrbgems/picoruby-machine/lib/estalloc" => [],
    "mrbgems/picoruby-regexp_light/lib/regex_light" => [],
    "mrbgems/picoruby-littlefs/lib/littlefs" => [],
    # picoruby-mbedtls の lib/mbedtls は、この中への symlink
    "mrbgems/picoruby-r2p2/lib/pico-sdk" => ["lib/mbedtls"]
  }.freeze
  PICO_SDK = "mrbgems/picoruby-r2p2/lib/pico-sdk".freeze
  # Pico 2 W の firmware にだけ要る物
  PICO_SDK_SUBMODULES = { "lib/btstack" => [], "lib/cyw43-driver" => [], "lib/lwip" => [], "lib/mbedtls" => ["framework"], "lib/tinyusb" => [] }.freeze
  # 上流にまだ入っていない直し。どの木にも同じ物を当てる
  PATCHES = Dir[File.expand_path("../../firmware-patches/*.patch", __dir__)].sort.freeze

  def self.parse(text)
    text[/^picoruby (\h{40})\b/, 1] or raise "picoruby.lock に `picoruby <40 桁の commit>` の行がありません"
  end

  SHA = parse(File.read(FILE, encoding: "UTF-8")).freeze

  def self.checkout(dir)
    PinnedCheckout.ensure!(url: URL, sha: SHA, dir: dir, submodules: SUBMODULES, patches: PATCHES)
  end
end

require_relative "pinned_checkout"
