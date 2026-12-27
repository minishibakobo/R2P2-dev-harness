# DualKey 用の sdkconfig。
# R2P2-ESP32 の既定のままだと無印の ESP32 を build し、console は UART0 になる。DualKey に UART0 の配線は無く、
# 出力は USB に写って見えるのに入力だけが届かない (docs/spec.md §9)。
module Esp32Sdkconfig
  TARGET = "esp32s3".freeze
  DEFAULTS = "sdkconfig.defaults;sdkconfigs/usb_console".freeze
  LINES = [%(CONFIG_IDF_TARGET="#{TARGET}"), "CONFIG_ESP_CONSOLE_USB_SERIAL_JTAG=y"].freeze

  # sdkconfig は一度できると defaults を変えても残るので、中身で確かめる
  def self.dualkey?(sdkconfig) = (LINES - sdkconfig.lines(chomp: true)).empty?
end
