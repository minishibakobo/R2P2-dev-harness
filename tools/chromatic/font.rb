require "zlib"

module ChromaticFont
  ROOT = File.expand_path("../..", __dir__)
  BDF = File.join(ROOT, "vendor", "picoruby", "mrbgems", "picoruby-shinonome", "lib", "shinonome-0.9.11", "bdf", "shnm8x16a.bdf")
  HEX = File.join(ROOT, "fpga", "boards", "chromatic", "font8x16.hex")
  COLS = 20
  ROWS = 9
  CELL_W = 8
  CELL_H = 16
  WIDTH = COLS * CELL_W
  HEIGHT = ROWS * CELL_H
  FIRST = 0x20
  LAST = 0x7E
  FG = (31 << 10) | (30 << 5) | 26
  BG = (9 << 10) | (2 << 5) | 1

  module_function

  def parse_bdf(path = BDF)
    glyphs = {}
    code = nil
    rows = nil
    File.binread(path).each_line do |line|
      case line
      when /\AENCODING (\d+)/ then code = Regexp.last_match(1).to_i
      when /\ABITMAP/ then rows = []
      when /\AENDCHAR/
        raise "glyph #{code} has #{rows.size} rows, expected #{CELL_H}" unless rows.size == CELL_H
        glyphs[code] = rows
        rows = nil
      when /\A([0-9A-Fa-f]{2})\s*\z/ then rows << Regexp.last_match(1).hex if rows
      end
    end
    glyphs
  end

  def table(glyphs)
    (0..127).flat_map do |c|
      c.between?(FIRST, LAST) ? glyphs.fetch(c) : [0] * CELL_H
    end
  end

  def hex_text(glyphs = parse_bdf)
    table(glyphs).map { |b| format("%02x\n", b) }.join
  end

  def write_hex(path = HEX)
    File.write(path, hex_text)
    path
  end

  def read_hex(path = HEX)
    File.readlines(path, chomp: true).map { |l| l.to_i(16) }
  end

  def render(grid, font: read_hex, fg: FG, bg: BG)
    raise "grid must be #{ROWS} rows" unless grid.size == ROWS
    Array.new(HEIGHT) do |y|
      row = grid[y / CELL_H]
      raise "grid row #{y / CELL_H} must be #{COLS} codes" unless row.size == COLS
      Array.new(WIDTH) do |x|
        code = row[x / CELL_W]
        on = code.between?(FIRST, LAST) && font[code * CELL_H + y % CELL_H][7 - x % CELL_W] == 1
        on ? fg : bg
      end
    end
  end

  def rgb8(pixel)
    [pixel & 31, (pixel >> 5) & 31, (pixel >> 10) & 31].map { |v| (v << 3) | (v >> 2) }
  end

  def chunk(type, data)
    [data.bytesize].pack("N") + type + data + [Zlib.crc32(type + data)].pack("N")
  end

  def png(image)
    height = image.size
    width = image.first.size
    raw = image.map { |row| "\0".b + row.flat_map { |p| rgb8(p) }.pack("C*") }.join
    "\x89PNG\r\n\x1a\n".b +
      chunk("IHDR", [width, height, 8, 2, 0, 0, 0].pack("NNCCCCC")) +
      chunk("IDAT", Zlib::Deflate.deflate(raw)) +
      chunk("IEND", "")
  end

  def write_png(image, path)
    File.binwrite(path, png(image))
    path
  end
end

if $PROGRAM_NAME == __FILE__
  puts ChromaticFont.write_hex
end
