require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "open3"
require "zlib"
require_relative "font"
require_relative "verilator"

class ChromaticFontTest < Minitest::Test
  ROOT = ChromaticFont::ROOT
  VIDEO = File.join(ROOT, "fpga", "boards", "chromatic", "chromatic_rite_video.sv")
  VIDEO_TB = VIDEO.sub(/\.sv\z/, "_tb.sv")
  PANEL_TB = VIDEO.sub(/\.sv\z/, "_panel_tb.sv")
  PANEL_MASTER = File.join(ROOT, "vendor", "chromatic_fpga", "esp32t", "src", "rtl", "BSP", "ST7785_panel_master.v")
  OUT_OF_RANGE = [0x00, 0x1f, 0x7f, 0x80, 0xa0, 0xff].freeze

  def grid
    Array.new(ChromaticFont::ROWS) do |r|
      Array.new(ChromaticFont::COLS) do |c|
        i = r * ChromaticFont::COLS + c
        i >= 174 ? OUT_OF_RANGE.fetch(i - 174) : 0x20 + i % 95
      end
    end
  end

  def verilate(top, srcs, plusargs, dir)
    out, st = Open3.capture2e("verilator", "--binary", "--timing", "-Wall", "-Wno-lint", *ChromaticVerilator.flags, "-j", "0", "--Mdir", dir,
                              "--top-module", top, "-o", "tb", *srcs)
    raise "verilator could not build #{top}:\n#{out}" unless st.success?
    out, st = Open3.capture2e(File.join(dir, "tb"), *plusargs, chdir: ROOT)
    raise "#{top} failed:\n#{out}" unless st.success? && out.include?("PASS #{top}")
    out
  end

  def need_verilator
    skip "verilator is not installed" unless system("which verilator > /dev/null 2>&1")
  end

  def expand(pixel) = [pixel & 31, (pixel >> 5) & 31, (pixel >> 10) & 31]

  def test_hex_is_what_the_bdf_gives
    skip "#{ChromaticFont::BDF} is not there (rake picoruby setup)" unless File.file?(ChromaticFont::BDF)
    assert_equal ChromaticFont.hex_text, File.read(ChromaticFont::HEX)
  end

  def test_hex_has_128_codes_of_16_rows_and_only_printable_ones_are_drawn
    rows = ChromaticFont.read_hex
    assert_equal 128 * 16, rows.size
    (0..127).each do |code|
      glyph = rows[code * 16, 16]
      if code.between?(0x20, 0x7e) && code != 0x20
        refute_equal [0] * 16, glyph, "code #{code}"
      else
        assert_equal [0] * 16, glyph, "code #{code}"
      end
    end
    assert_equal [0x00, 0x10, 0x10, 0x28, 0x28, 0x28, 0x44, 0x44, 0x44, 0x7c, 0x82, 0x82, 0x82, 0x82, 0x00, 0x00], rows[0x41 * 16, 16]
  end

  def test_render_puts_the_msb_on_the_left_and_blanks_codes_out_of_range
    g = Array.new(9) { Array.new(20, 0x20) }
    g[0][0] = 0x41
    g[0][1] = 0xff
    image = ChromaticFont.render(g)
    assert_equal 144, image.size
    assert_equal [160], image.map(&:size).uniq
    assert_equal ChromaticFont::FG, image[3][2]
    assert_equal ChromaticFont::BG, image[3][3]
    assert_equal ChromaticFont::FG, image[3][4]
    assert_equal ChromaticFont::BG, image[9][0]
    assert_equal ChromaticFont::FG, image[9][1]
    assert_equal [ChromaticFont::BG], image.flat_map { |r| r[8, 8] }.uniq
  end

  def test_png_decodes_to_the_image
    image = ChromaticFont.render(grid)
    png = ChromaticFont.png(image)
    assert_equal "\x89PNG\r\n\x1a\n".b, png.byteslice(0, 8)
    chunks = {}
    pos = 8
    while pos < png.bytesize
      len, type = png.byteslice(pos, 8).unpack("Na4")
      data = png.byteslice(pos + 8, len)
      assert_equal Zlib.crc32(type + data), png.byteslice(pos + 8 + len, 4).unpack1("N")
      chunks[type] = data
      pos += 12 + len
    end
    assert_equal [160, 144, 8, 2], chunks["IHDR"].unpack("NNCC")
    raw = Zlib::Inflate.inflate(chunks["IDAT"])
    assert_equal 144 * (1 + 160 * 3), raw.bytesize
    row = raw.byteslice(1 + 160 * 3, 1 + 160 * 3).bytes
    assert_equal 0, row[0]
    assert_equal ChromaticFont.rgb8(image[1][0]), row[1, 3]
  end

  def test_video_stream_renders_the_reference_image_pixel_for_pixel
    need_verilator
    frame = File.join(ROOT, "tmp", "chromatic_rite_video_frame.hex")
    FileUtils.mkdir_p File.dirname(frame)
    FileUtils.rm_f frame
    Dir.mktmpdir do |d|
      out = verilate("chromatic_rite_video_tb", [VIDEO, VIDEO_TB], ["+frame=#{frame}"], d)
      assert_equal 3, out.scan(/^frame \d+: 144 lines, period 280896 hclk/).size
    end
    pixels = File.readlines(frame, chomp: true).map { |l| l.to_i(16) }
    assert_equal 144 * 160, pixels.size
    ref = ChromaticFont.render(grid)
    assert_equal ref.flatten, pixels
    png = ChromaticFont.write_png(ref, File.join(ROOT, "tmp", "chromatic_rite_video.png"))
    assert File.size(png) > 0
  end

  def test_panel_master_fills_its_line_buffer_and_scans_the_reference_image
    need_verilator
    skip "vendor/chromatic_fpga is not there (rake chromatic:setup)" unless File.file?(PANEL_MASTER)
    linebuf = File.join(ROOT, "tmp", "chromatic_rite_video_linebuf.hex")
    lcd = File.join(ROOT, "tmp", "chromatic_rite_video_lcd.hex")
    FileUtils.mkdir_p File.dirname(linebuf)
    Dir.mktmpdir do |d|
      verilate("chromatic_rite_video_panel_tb", [VIDEO, PANEL_MASTER, PANEL_TB], ["+linebuf=#{linebuf}", "+lcd=#{lcd}"], d)
    end
    ref = ChromaticFont.render(grid)
    lb = File.readlines(linebuf, chomp: true).map { |l| l.to_i(16) }
    assert_equal ref.flatten.map { |p| r, g, b = expand(p); (b << 13) | (g << 7) | (r << 1) }, lb
    rows = File.readlines(lcd, chomp: true).map { |l| l.split.then { |a, v| [a.to_i, v.to_i(16)] } }.group_by(&:first)
    assert_equal (0..143).to_a, rows.keys.sort
    ref.each_with_index do |line, y|
      samples = rows.fetch(y).map(&:last)
      assert_equal 720, samples.size
      assert_equal line.flat_map { |p| r, g, b = expand(p); [r << 1, g << 1, b << 1] }, samples[120, 480], "LCD row #{y}"
    end
  end
end
