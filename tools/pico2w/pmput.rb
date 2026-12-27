# 動いている R2P2 の shell へ、PicoModem で file を送る (reset はしない)。
#   ruby pmput.rb <src> <dst> [port]
require_relative "../common/device_lock"
DeviceLock.hold("rp2040")
require_relative "../common/board_port"
require_relative "../common/picomodem"

PM = Deploy::Picomodem
src, dst, port = ARGV
port ||= BoardPort.find!("rp2040")
content = File.binread(src)
puts "[pmput] #{src} -> #{dst} (#{content.bytesize} bytes) on #{port}"

serial = SerialPort.new(port, 115_200, 8, 1, SerialPort::NONE)
begin
  serial.write("\r\n") # prompt を出させる
  PM.settle(serial, $stdout)
  reason = PM.offer_file_write(serial, [content.bytesize].pack("N") + dst, $stdout, 1)
  abort "[pmput] FAILED: #{reason}" if reason
  PM.send_chunks(serial, content, $stdout)
  puts "[pmput] OK"
ensure
  serial.close
end
