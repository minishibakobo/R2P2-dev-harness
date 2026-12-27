# 板の script を shell から走らせ、N 秒の出力を流してから Ctrl-C で止める。
#   ruby runapp.rb <device path> <seconds> [port]
require_relative "../common/device_lock"
DeviceLock.hold("rp2040")
require "serialport"
require_relative "../common/board_port"
require_relative "../common/term"

$stdout.sync = true
sp = SerialPort.new(ARGV[2] || BoardPort.find!("rp2040"), 115_200, 8, 1, SerialPort::NONE)
sp.read_timeout = 100
Term.settle(sp)
sp.write("#{ARGV.fetch(0)}\r\n")
Term.capture(sp, (ARGV[1] || "20").to_f) { |text| print text }
sp.write("\x03")
sleep 0.5
sp.close
