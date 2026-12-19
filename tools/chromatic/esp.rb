# Chromatic の ESP32 (classic、flash 4 MB) を esptool で読む argv。書く argv はここに無い (人の承認が要る)。
# 経路は FPGA のソフト USB の CDC: DTR/RTS → ESP32_EN / ESP32_IO0 (FPGA が握る) なので、esptool の既定のリセットで入る。
require "json"
require_relative "pins"

module ChromaticEsp
  module_function

  def esptool(env: ENV)
    return env["ESPTOOL"] if env["ESPTOOL"] && !env["ESPTOOL"].empty?
    %w[esptool esptool.py].find do |n|
      env["PATH"].to_s.split(File::PATH_SEPARATOR).any? { |d| File.executable?(File.join(d, n)) }
    end
  end

  # 読むだけ: flash_id (容量を確かめる。4 MB を決め打ちしない)
  def info_argv(port, tool:)
    [tool, "--chip", "esp32", "--port", port, "--before", "default_reset", "--after", "hard_reset", "flash_id"]
  end

  # flash_id の "Detected flash size: 4MB" -> bytes
  def flash_size(text)
    m = text.match(/Detected flash size:\s*(\d+)\s*([KM])B/i) or return nil
    m[1].to_i * (m[2].upcase == "M" ? 1024 * 1024 : 1024)
  end

  def read_flash_argv(port, path, tool:, baud: 115_200, size: ChromaticPins::ESP32_FLASH_SIZE)
    [tool, "--chip", "esp32", "--port", port, "--baud", baud.to_s, "--before", "default_reset", "--after", "hard_reset",
     "read_flash", "0", format("0x%X", size), path]
  end

  def fwversion(text)
    line = text[/\{[^{}]*"fpga"[^{}]*\}/] or return nil
    JSON.parse(line)
  end

  def query_fwversion(sp, prompt_secs: 5, answer_secs: 2, pulse: 0.15)
    sp.dtr = 0
    sp.rts = 1
    sleep pulse
    sp.rts = 0
    boot = read_serial_until(sp, prompt_secs) { |b| b.include?("mcu>") }
    return [nil, boot] unless boot.include?("mcu>")
    sp.write("fwversion\r\n")
    answer = read_serial_until(sp, answer_secs) { |b| fwversion(b) }
    [fwversion(answer), boot + answer]
  end

  def read_serial_until(sp, secs)
    buf = +""
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + secs
    until yield(buf) || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
      chunk = sp.read(4096)
      buf << chunk if chunk
    end
    buf
  end
end
