require "minitest/autorun"
require_relative "board_port"

class BoardPortTest < Minitest::Test
  def board(product, *ports)
    clients = ports.map { |port| %(      "IOCalloutDevice" = "#{port}"\n      "IODialinDevice" = "/dev/tty.x"\n) }.join
    "+-o #{product}@00100000  <class IOUSBHostDevice, registered, matched, active>\n  +-o AppleUSBACMData\n#{clients}\n"
  end

  def test_the_shell_is_the_lowest_port_of_the_product
    asked = nil
    ioreg = lambda do |product|
      asked = product
      board(product, "/dev/cu.usbmodem103", "/dev/cu.usbmodem101")
    end
    assert_equal %w[/dev/cu.usbmodem101 /dev/cu.usbmodem103], BoardPort.all("rp2040", ioreg: ioreg)
    assert_equal "R2P2", asked
    assert_equal "/dev/cu.usbmodem101", BoardPort.find!("rp2040", ioreg: ioreg)
  end

  def test_no_board_says_what_was_looked_for
    error = assert_raises(RuntimeError) { BoardPort.find!("esp32", ioreg: ->(_) { "" }) }
    assert_includes error.message, "USB JTAG/serial debug unit"
  end

  def test_two_boards_of_one_product_stop_instead_of_picking_one
    ioreg = ->(product) { board(product, "/dev/cu.usbmodem101") + board(product, "/dev/cu.usbmodem1101") }
    %i[all find!].each do |name|
      error = assert_raises(RuntimeError) { BoardPort.public_send(name, "esp32", ioreg: ioreg) }
      assert_includes error.message, "/dev/cu.usbmodem101"
      assert_includes error.message, "/dev/cu.usbmodem1101"
    end
  end
end
