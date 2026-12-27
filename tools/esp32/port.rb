# DualKey の serial port。/dev/cu.usbmodem* の glob では、一緒に挿した Pico 2 W と取り違えるので、USB の製品名で引く。
module Esp32Port
  PRODUCT = "USB JTAG/serial debug unit".freeze

  def self.find
    `ioreg -w 0 -r -n "#{PRODUCT}" -l`[/"IOCalloutDevice" = "([^"]+)"/, 1] or
      raise "ESP32 board not found on USB (no \"#{PRODUCT}\")"
  end
end
