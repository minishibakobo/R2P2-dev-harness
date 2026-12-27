# 小数の粒: 重力、空気の抵抗、床で跳ねる (群れになる)
G = 0.25
class Ball
  attr_reader :x, :y
  def initialize(x, y, vx, vy)
    @x = x
    @y = y
    @vx = vx
    @vy = vy
  end

  def step
    @vy = (@vy + G) * 0.995
    @vx *= 0.995
    @x += @vx
    @y += @vy
    return if @y <= 200.0
    @y = 400.0 - @y
    @vy = -@vy * 0.9
  end
end
balls = Array.new(1000) { |i| Ball.new((i % 97) * 1.0, (i % 89) * 1.5, (i % 7) - 3.5, (i % 5) * -1.25) }
s = 0
while s < STEPS
  balls.each { |b| b.step }
  s += 1
end
t = 0.0
balls.each { |b| t += b.x + b.y }
puts t
