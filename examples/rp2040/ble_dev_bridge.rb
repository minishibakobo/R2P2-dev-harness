# BLE UART (Nordic UART Service) の 1 本の接続で、REPL (1 行ずつ Sandbox で実行) と DFU (app.rb の差し替え) の両方を受ける。
#
#   rake "rp2040:upload[examples/rp2040/ble_dev_bridge.rb,/home/app.rb]"
#
# どちらの物が届いたかは BleDevBridge::Framer が決め、ここはそれに従って呼び分ける。
# DFU は A/B スロットを使わず /home/app.rb に直に書く。書いては試す繰り返しを速くするため。
#
# 実機では未確認 (docs/issues/ble-dev-bridge.md)。
require 'ble'
require 'dfu'
require 'ble_dev_bridge'

uart = BLE::UART.new(name: "R2P2")
sandbox = Sandbox.new('ble-dev-bridge')
framer = BleDevBridge::Framer.new
dfu_total = ->(buf) { DFU::Updater.expected_size(buf) }

def run_repl_line(uart, sandbox, code)
  return if code.empty?
  if sandbox.compile("begin; _ = (#{code}); rescue => _; end; _")
    sandbox.execute
    sandbox.wait(timeout: nil)
    sandbox.suspend
    uart.puts "=> #{sandbox.result.inspect}"
  else
    uart.puts "=> SyntaxError"
  end
end

def run_dfu_payload(uart, payload)
  io = BLE::UART::BufferIO.new(payload)
  DFU::Updater.new(path: "/home/app.rb").receive(io)
  uart.puts "OK"
rescue => e
  uart.puts "ERR #{e.message}"
end

uart.start do
  # 1回の tick で新規バイトを1度だけ取り込み、そこから切り出せる単位を
  # framer が nil を返すまで drain する(1つの BLE パケットに複数行や
  # DFU ヘッダの続きがまとまって届くことがあるため)。
  chunk = uart.read_nonblock
  loop do
    unit = framer.feed(chunk, &dfu_total)
    chunk = nil
    break unless unit

    kind, payload = unit
    case kind
    when :line
      run_repl_line(uart, sandbox, payload.chomp)
    when :dfu_payload
      run_dfu_payload(uart, payload)
    end
  end
end
