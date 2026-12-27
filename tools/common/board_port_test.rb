require "minitest/autorun"
require_relative "board_port"

class BoardPortTest < Minitest::Test
  IOREG = %w[/dev/cu.usbmodem103 /dev/cu.usbmodem101].map { |path| %(    "IOCalloutDevice" = "#{path}"\n    "IODialinDevice" = "/dev/tty.x"\n) }.join

  def test_the_shell_is_the_lowest_port_of_the_product
    asked = nil
    ioreg = ->(product) { asked = product; IOREG }
    assert_equal %w[/dev/cu.usbmodem101 /dev/cu.usbmodem103], BoardPort.all("rp2040", ioreg: ioreg)
    assert_equal "R2P2", asked
    assert_equal "/dev/cu.usbmodem101", BoardPort.find!("rp2040", ioreg: ioreg)
  end

  def test_no_board_says_what_was_looked_for
    error = assert_raises(RuntimeError) { BoardPort.find!("esp32", ioreg: ->(_) { "" }) }
    assert_includes error.message, "USB JTAG/serial debug unit"
  end
end
