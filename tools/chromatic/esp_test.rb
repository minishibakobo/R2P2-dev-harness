require "minitest/autorun"
require_relative "esp"

class ChromaticEspTest < Minitest::Test
  def test_read_flash_reads_whole_4mb
    a = ChromaticEsp.read_flash_argv("/dev/cu.x", "out.bin", tool: "esptool")
    assert_equal ["read_flash", "0", "0x400000", "out.bin"], a.last(4)
    %w[write_flash write-flash erase_flash erase-flash erase_region].each { |w| refute_includes a, w }
  end
end

class ChromaticEspInfoTest < Minitest::Test
  def test_flash_size
    assert_equal 4 * 1024 * 1024, ChromaticEsp.flash_size("Manufacturer: c8\nDevice: 4016\nDetected flash size: 4MB\n")
    assert_nil ChromaticEsp.flash_size("nothing")
  end

  def test_info_reads_only
    assert_equal "flash_id", ChromaticEsp.info_argv("/dev/x", tool: "esptool").last
  end
end
