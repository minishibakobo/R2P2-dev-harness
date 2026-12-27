# Pico 2 W の firmware 用 build_config。upstream のものを読み込み、ハーネスの gem を足す。
# build の名前は upstream のものを引き継ぐ (upstream の r2p2 task が build/<name>/ を名前で探すため)。

load "#{MRUBY_ROOT}/build_config/r2p2-picoruby-pico2_w.rb"

MRuby.each_target do |conf|
  next unless conf.name.start_with?("r2p2-picoruby-pico2_w")

  Dir[File.expand_path("../gems/*/mrbgem.rake", __dir__)].sort.each { |path| conf.gem gemdir: File.dirname(path) }

  # examples/rp2040/ble_dev_bridge.rb が app の差し替えに使う。upstream の pico2_w には入っていない。
  # 実機での動作は未確認 (docs/research/picoruby-ble-dfu-survey.md)
  conf.gem core: "picoruby-dfu"
end
