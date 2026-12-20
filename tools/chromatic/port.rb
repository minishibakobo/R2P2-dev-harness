# FPGA のソフト USB の CDC (ESP32 の UART0 に素通し) のポートを製品名と VID で選ぶ。glob では選ばない。
# macOS は ioreg、Linux は sysfs (/sys/class/tty/ttyACM*)。CHROMATIC_PORT で上書きできる。
require_relative "pins"

module ChromaticPort
  class Error < StandardError; end

  module_function

  def find(env: ENV, platform: RUBY_PLATFORM)
    return env["CHROMATIC_PORT"] if env["CHROMATIC_PORT"] && !env["CHROMATIC_PORT"].empty?
    ports = platform.include?("darwin") ? from_ioreg(`ioreg -w 0 -r -c IOUSBHostDevice -l 2>/dev/null`) : from_sysfs
    raise Error, "no Chromatic CDC port (USB #{format('%04x', ChromaticPins::USB_VENDOR_ID)}, product #{ChromaticPins::USB_PRODUCT_PREFIX}*). Set CHROMATIC_PORT=" if ports.empty?
    raise Error, "several Chromatic CDC ports: #{ports.join(' ')}. Set CHROMATIC_PORT=" if ports.size > 1
    ports.first
  end

  # ioreg の出力を USB 機器ごとに切り、製品名が Chromatic で始まる機器の IOCalloutDevice を集める
  def from_ioreg(text)
    blocks = text.split(/^(?=[ |]*\+-o )/)
    blocks.each_with_index.flat_map do |b, i|
      next [] unless b =~ /"USB Product Name" = "#{Regexp.escape(ChromaticPins::USB_PRODUCT_PREFIX)}[^"]*"/
      # 子 (IOSerialBSDClient) は後ろの block に出るので、次の USB 機器の手前までを見る
      tail = blocks[(i + 1)..].take_while { |c| c !~ /"USB Product Name"/ }
      ([b] + tail).join.scan(/"IOCalloutDevice" = "([^"]+)"/).flatten
    end.uniq.sort
  end

  def from_sysfs(root = "/sys/class/tty")
    Dir[File.join(root, "ttyACM*")].sort.filter_map do |tty|
      dev = File.realpath(File.join(tty, "device")) rescue next
      usb = File.dirname(dev) # インターフェースの親が USB 機器
      vid = File.read(File.join(usb, "idVendor")).strip rescue next
      next unless vid.to_i(16) == ChromaticPins::USB_VENDOR_ID
      "/dev/#{File.basename(tty)}"
    end
  end
end
