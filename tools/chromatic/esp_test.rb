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

class ChromaticEspFwversionTest < Minitest::Test
  class FakePort
    attr_reader :lines, :written

    def initialize(chunks)
      @chunks = chunks
      @lines = []
      @written = +""
    end

    def dtr=(v)
      @lines << [:dtr, v]
    end

    def rts=(v)
      @lines << [:rts, v]
    end

    def write(s) = @written << s
    def read(_n) = @chunks.shift
  end

  ANSWER = "fwversion\r\n{ \"mcu\": \"v0.13.8\", \"fpga\": \"18.14\", \"chromatic\": \"v4.6\" }\r\r\nmcu>  "

  def test_fwversion_reads_the_json_line
    assert_equal({ "mcu" => "v0.13.8", "fpga" => "18.14", "chromatic" => "v4.6" }, ChromaticEsp.fwversion(ANSWER))
    assert_nil ChromaticEsp.fwversion("mcu>  ")
  end

  def test_query_resets_waits_for_the_prompt_then_asks
    sp = FakePort.new(["boot log\r\n", "mcu>  ", ANSWER])
    v, raw = ChromaticEsp.query_fwversion(sp, pulse: 0)
    assert_equal "18.14", v["fpga"]
    assert_equal [[:dtr, 0], [:rts, 1], [:rts, 0]], sp.lines
    assert_equal "fwversion\r\n", sp.written
    assert_includes raw, "boot log"
  end

  def test_query_does_not_ask_without_the_prompt
    sp = FakePort.new(["boot log\r\n"])
    v, raw = ChromaticEsp.query_fwversion(sp, prompt_secs: 0.05, pulse: 0)
    assert_nil v
    assert_equal "", sp.written
    assert_equal "boot log\r\n", raw
  end
end
