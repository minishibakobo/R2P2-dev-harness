# RTS のパルスで板を reset する。port を開くだけでは reset されない。
#   ruby reset.rb [port]
require "serialport"

module Reset
  PULSE_SECONDS = 0.15

  # sp: dtr= と rts= を持つ、開いた SerialPort
  def self.pulse(sp, sleep_fn: method(:sleep))
    sp.dtr = 0
    sp.rts = 1
    sleep_fn.call(PULSE_SECONDS)
    sp.rts = 0
  end
end

if $PROGRAM_NAME == __FILE__
  require_relative "../common/device_lock"
  DeviceLock.hold("esp32")
  require_relative "../common/board_port"

  port = ARGV[0] || BoardPort.find!("esp32")
  sp = SerialPort.new(port, 115_200, 8, 1, SerialPort::NONE)
  begin
    Reset.pulse(sp)
    puts "[reset] pulsed RTS on #{port}"
  ensure
    sp.close
  end
end
