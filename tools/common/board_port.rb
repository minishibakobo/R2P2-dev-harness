# 板の serial port。/dev/cu.usbmodem* の glob では選ばない: USB を挿し直すと名前が変わり、
# 2 種類の板を同時に挿していると取り違える。USB の製品名で引く (macOS の ioreg)。
module BoardPort
  PRODUCTS = { "rp2040" => "R2P2", "esp32" => "USB JTAG/serial debug unit" }.freeze

  module_function

  # 小さい順。Pico 2 W は 3 本あり、最初が CDC0 = R2P2 の shell
  def all(target, ioreg: method(:ioreg))
    boards = ioreg.call(PRODUCTS.fetch(target)).split(/^\+-o /).map { |board| board.scan(/"IOCalloutDevice" = "([^"]+)"/).flatten.sort }.reject(&:empty?)
    raise "#{boards.size} boards named \"#{PRODUCTS.fetch(target)}\" are on USB (#{boards.map(&:first).join(', ')}). Leave only the #{target} board plugged in" if boards.size > 1

    boards.flatten
  end

  def find!(target, **options)
    all(target, **options).first or raise "#{target} board not found on USB (no \"#{PRODUCTS.fetch(target)}\")"
  end

  def ioreg(product) = IO.popen(["ioreg", "-w", "0", "-r", "-n", product, "-l"], err: File::NULL, &:read)
end
