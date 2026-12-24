# 値段を測る負荷 (rake fpga:v2:cost、fpga:v2:mem): each と block、文字列、sort_by で書いたゲームの形。敵 16、弾 8、当たり判定、得点
class Mover
  attr_reader :x, :y
  attr_accessor :hp
  def initialize(x, y, dx, dy)
    @x = x; @y = y; @dx = dx; @dy = dy; @hp = 3
  end
  def step(w, h)
    @x += @dx
    @y += @dy
    @dx = -@dx if @x < 0 || @x >= w
    @dy = -@dy if @y < 0 || @y >= h
    self
  end
  def hit?(o) = (@x - o.x).abs < 3 && (@y - o.y).abs < 3
end
enemies = (0...16).map { |i| Mover.new(i * 9 % 160, i * 7 % 144, i % 3 - 1, i % 2 + 1) }
shots = (0...8).map { |i| Mover.new(i * 20, 140, 0, -2) }
score = 0
log = {}
FRAMES.times do |f|
  enemies.each { |e| e.step(160, 144) }
  shots.each { |s| s.step(160, 144) }
  shots.each do |s|
    enemies.each do |e|
      if s.hit?(e)
        e.hp -= 1
        score += 10
      end
    end
  end
  log[f] = "SCORE #{score.to_s.rjust(6, "0")} F#{f}"
  enemies.sort_by { |e| e.y }.first.x
end
puts log[0]
