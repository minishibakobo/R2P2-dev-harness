# 板を reset し、R2P2 の shell に command を 1 行打ち、N 秒の出力を印字する。
#   ruby rsh.rb "<command>" [seconds] [port]
require_relative "../common/device_lock"
DeviceLock.hold("esp32")
require "serialport"
require_relative "../common/board_port"
require_relative "../common/term"
require_relative "reset"

sp = SerialPort.new(ARGV[2] || BoardPort.find!("esp32"), 115_200, 8, 1, SerialPort::NONE)
sp.read_timeout = 100
Reset.pulse(sp)
Term.settle(sp)
sp.write("#{ARGV.fetch(0)}\r\n")
Term.capture(sp, (ARGV[1] || "3").to_f) { |text| print text }
sp.close
