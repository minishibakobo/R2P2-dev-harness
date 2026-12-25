# firmware: 画面の文字の表 (fpga/gems/picoruby-lcd の src/lcd.c)。20 桁 × 9 行、装置の番地に {x, y, 文字} を書く
class LCD
  # C: fpga/gems/picoruby-lcd/src/lcd.c mrb_s_put
  def self.put(x, y, c)
    x = __fpga_as_int(x) # mrb_get_args の "iii"
    y = __fpga_as_int(y)
    c = __fpga_as_int(c)
    return nil if x < 0 || x >= 20 || y < 0 || y >= 9 # LCD_COLS LCD_ROWS
    __fpga_st32(67109120, x + y * 256 + __fpga_and(c, 255) * 65536) # L:MMIO_LCD_PUT
    nil
  end
end
