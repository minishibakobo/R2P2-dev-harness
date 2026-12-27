require "minitest/autorun"
require_relative "sdkconfig"

class Esp32SdkconfigTest < Minitest::Test
  TARGET = %(CONFIG_IDF_TARGET="esp32s3"\n)
  CONSOLE = "CONFIG_ESP_CONSOLE_USB_SERIAL_JTAG=y\n"

  def test_needs_both_the_target_and_the_console
    assert Esp32Sdkconfig.dualkey?("CONFIG_IDF_TARGET_ARCH=\"xtensa\"\n#{TARGET}#{CONSOLE}")
    refute Esp32Sdkconfig.dualkey?(TARGET)
    refute Esp32Sdkconfig.dualkey?(CONSOLE)
    refute Esp32Sdkconfig.dualkey?(%(CONFIG_IDF_TARGET="esp32"\n) + CONSOLE)
  end

  def test_a_commented_line_does_not_count
    refute Esp32Sdkconfig.dualkey?("# #{TARGET}#{CONSOLE}")
  end
end
