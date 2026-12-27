# 板を reset し、起動した R2P2 の shell へ PicoModem で file を送る。
#   ruby pmput.rb <src> <dst> [port]
require_relative "../common/device_lock"
DeviceLock.hold("esp32")
require_relative "../common/board_port"
require_relative "../common/picomodem"

src, dst, port = ARGV
begin
  Deploy::Picomodem.upload(src: src, dst: dst, port: port || BoardPort.find!("esp32"))
  puts "[pmput] OK"
rescue StandardError => e
  abort "[pmput] FAILED: #{e.message}"
end
