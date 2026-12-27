require "minitest/autorun"
require_relative "sdkconfig"

class Esp32SdkconfigTest < Minitest::Test
  TARGET = %(CONFIG_IDF_TARGET="esp32s3"\n)
  CONSOLE = "CONFIG_ESP_CONSOLE_USB_SERIAL_JTAG=y\n"

  def test_needs_both_the_target_and_the_console
    assert_nil Esp32Sdkconfig.check!("CONFIG_IDF_TARGET_ARCH=\"xtensa\"\n#{TARGET}#{CONSOLE}")
    [TARGET, CONSOLE, %(CONFIG_IDF_TARGET="esp32"\n#{CONSOLE}), "# #{TARGET}#{CONSOLE}", ""].each do |text|
      assert_raises(RuntimeError) { Esp32Sdkconfig.check!(text) }
    end
  end
end
