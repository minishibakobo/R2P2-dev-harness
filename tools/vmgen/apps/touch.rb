# 当たり判定: 1 個の球が全部の的に触ったかを見る。球はコマごとに変わる外の変数 (群れになる)
class Target
  attr_reader :hits
  def initialize(x, y, r)
    @x = x
    @y = y
    @r = r
    @hits = 0
  end

  def touch(bx, by)
    dx = @x - bx
    dy = @y - by
    @hits += 1 if dx * dx + dy * dy < @r * @r
  end
end
targets = Array.new(1000) { |i| Target.new(i * 37 % 640, i * 53 % 480, 4 + i % 9) }
bx = 5
by = 9
s = 0
while s < STEPS
  bx = (bx + 7) % 640
  by = (by + 11) % 480
  targets.each { |t| t.touch(bx, by) }
  s += 1
end
n = 0
targets.each { |t| n += t.hits }
puts n
