require "serialport"
require_relative "esp"

port = ARGV.fetch(0)
sp = SerialPort.new(port, 115_200, 8, 1, SerialPort::NONE)
sp.read_timeout = 100
begin
  version, raw = ChromaticEsp.query_fwversion(sp)
ensure
  sp.close
end
abort "no fwversion answer from the ESP32 console on #{port}:\n#{raw}" unless version
puts JSON.generate(version)
