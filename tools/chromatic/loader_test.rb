require "minitest/autorun"
require_relative "loader"

class ChromaticLoaderTest < Minitest::Test
  def test_detect_uses_gwu2x
    assert_equal %w[openFPGALoader --cable gwu2x --detect], ChromaticLoader.detect_argv
  end

  def test_sram_argv_is_sram_only
    argv = ChromaticLoader.sram_argv("build/chromatic/official/esp32t/impl/pnr/evt1_x2.fs")
    assert_equal %w[openFPGALoader --cable gwu2x --write-sram], argv[0, 4]
    refute_includes argv, "-f"
    refute_includes argv, "--write-flash"
  end

  def test_sram_argv_rejects_non_fs
    assert_raises(ChromaticLoader::Error) { ChromaticLoader.sram_argv("x.bin") }
  end

  def test_safe_refuses_flash_flags
    %w[-f --write-flash --external-flash --dump-flash --bulk-erase --unprotect-flash -o].each do |flag|
      assert_raises(ChromaticLoader::Error) { ChromaticLoader.safe!(["openFPGALoader", flag, "x.fs"]) }
    end
  end

  # openFPGALoader v1.2.0 の実際の出力 (2026-12-16、Linux で build して確かめた)
  def test_gwu2x_in_list_cables
    list = <<~OUT
      cable name               vid:pid
      anlogicCable             0x0547:1002
      gwu2x                    0x33aa:0120
    OUT
    assert ChromaticLoader.gwu2x?(list)
    refute ChromaticLoader.gwu2x?("digilent 0x0403 0x6010\ngwu2xx 1 2\n")
  end

  def test_idcode_from_detect
    out = <<~OUT
      Jtag frequency : requested 6.00MHz   -> real 6.00MHz
      index 0:
      	idcode 0x1281b
      	manufacturer Gowin
      	family GW5A
      	model  GW5A-25
      	irlength 8
    OUT
    assert_equal [0x1281b], ChromaticLoader.idcodes(out)
    assert ChromaticLoader.detect_ok?(out)
    refute ChromaticLoader.detect_ok?("index 0:\n\tidcode 0x0\n")
  end
end
