# 粒の噴水 (mruby ソースコード)。画面は普通の配列で、320 × 240 マス。1 コマの終わりに LCD.put を 1 度呼ぶ (ブラウザ版はそこで画面に出す)
class Dot
  def initialize(x, y, vx, vy, up, color)
    @x = x
    @y = y
    @vx = vx
    @vy = vy
    @up = up # 吹き出す勢い
    @color = color
  end
  attr_reader :color

  def cell
    (@y >> 6) * 320 + (@x >> 6)
  end

  def step
    @vy += 3
    @x += @vx
    @y += @vy
    if @x < 0 || @x > 20479
      @vx = -@vx
      @x += @vx + @vx
    end
    if @y > 15359 # 落ちたら、真ん中からまた吹き出す
      @x = 10240
      @y = 15359
      @vy = -@up
    end
    if @y < 0
      @y = 0
      @vy = 0
    end
  end
end

screen = Array.new(76800, 0)
dots = []
r = 1
i = 0
while i < 12345678
  r = (r * 1103515245 + 12345) & 2147483647
  vx = ((r >> 12) % 97) - 48
  r = (r * 1103515245 + 12345) & 2147483647
  up = 120 + (r >> 12) % 161
  r = (r * 1103515245 + 12345) & 2147483647
  t = (r >> 12) % (up * 2 / 3) # もう何コマ飛んでいるか
  dots << Dot.new(10240 + vx * t, 15359 - up * t + 3 * t * (t + 1) / 2, vx, 3 * t - up, up, 1 + (up - 120) * 6 / 161)
  i += 1
end
while true
  dots.each { |d| screen[d.cell] = 0 }
  dots.each { |d| d.step }
  dots.each { |d| screen[d.cell] = d.color }
  LCD.put(0, 0, 1)
end
